part of 'editor_image_policy.dart';

typedef _ImageBox = ({String type, int start, int end});

/// A bounded admission check for a primary still image. The platform gets
/// the original container, including orientation and color properties, and
/// must still decode it successfully.
class _IsoImageHeader {
  _IsoImageHeader(this.bytes) : data = ByteData.sublistView(bytes);

  final Uint8List bytes;
  final ByteData data;
  int _boxesRead = 0;

  EditorImageInfo inspect() {
    final boxes = _boxes(0, bytes.length);
    final type = _one(boxes, 'ftyp');
    final brandBytes = type.end - type.start;
    if (brandBytes < 8 || brandBytes > 4096 || brandBytes % 4 != 0) {
      _invalid();
    }
    final brands = {
      _name(type.start),
      for (var i = type.start + 8; i < type.end; i += 4) _name(i),
    };
    if (brands.any({'avis', 'msf1', 'hevc', 'hevx'}.contains) ||
        boxes.any((box) => box.type == 'moov')) {
      EditorImagePolicy._reject(EditorImageProblem.animated);
    }
    if (!brands.any({'avif', 'mif1', 'heic', 'heix'}.contains)) {
      EditorImagePolicy._reject(EditorImageProblem.format);
    }
    final meta = _one(boxes, 'meta');
    final items = _boxes(meta.start + 4, meta.end);
    for (final info in items.where((box) => box.type == 'iinf')) {
      _require(info.start, 6, info.end);
      final countSize = bytes[info.start] == 0 ? 2 : 4;
      for (final entry in _boxes(info.start + 4 + countSize, info.end)) {
        if (entry.type != 'infe') continue;
        _require(entry.start, 4, entry.end);
        final version = bytes[entry.start];
        if (version < 2) continue;
        final at = entry.start + (version == 2 ? 8 : 10);
        _require(at, 4, entry.end);
        if (_name(at) == 'tmap') _precision();
      }
    }
    final primary = _one(items, 'pitm');
    _require(primary.start, 6, primary.end);
    final primaryId = switch (bytes[primary.start]) {
      0 => data.getUint16(primary.start + 4),
      1 => _uint32(primary.start + 4, primary.end),
      _ => _invalid(),
    };
    final propertyRoot = _one(items, 'iprp');
    final propertyBoxes = _boxes(propertyRoot.start, propertyRoot.end);
    final container = _one(propertyBoxes, 'ipco');
    final properties = _boxes(container.start, container.end);
    final primaryProperties = [
      for (final table in propertyBoxes.where((box) => box.type == 'ipma'))
        ..._primaryProperties(table, primaryId, properties),
    ];
    final size = _one(primaryProperties, 'ispe');
    _require(size.start, 12, size.end);
    final width = data.getUint32(size.start + 4);
    final height = data.getUint32(size.start + 8);
    _dimensions(width, height);
    final apertureBoxes = primaryProperties.where((box) => box.type == 'clap');
    (int, int)? cleanAperture;
    if (apertureBoxes.isNotEmpty) {
      if (apertureBoxes.length != 1) _invalid();
      final box = apertureBoxes.single;
      _require(box.start, 32, box.end);
      final visibleWidth = _apertureEdge(box.start, width);
      final visibleHeight = _apertureEdge(box.start + 8, height);
      if (visibleWidth != null && visibleHeight != null) {
        cleanAperture = (visibleWidth, visibleHeight);
      }
    }

    // A grid's coded tiles may describe their depth separately. In the SDR
    // path all associated or auxiliary pixel properties must be compatible.
    var sawCodec = false;
    for (final box in properties) {
      switch (box.type) {
        case 'ispe':
          _require(box.start, 12, box.end);
          _dimensions(
            data.getUint32(box.start + 4),
            data.getUint32(box.start + 8),
          );
        case 'av1C':
          _require(box.start, 4, box.end);
          if ((bytes[box.start + 2] & 0x60) != 0) _precision();
          sawCodec = true;
        case 'hvcC':
          _require(box.start, 23, box.end);
          if (((bytes[box.start + 17] | bytes[box.start + 18]) & 7) != 0) {
            _precision();
          }
          sawCodec = true;
        case 'pixi':
          _require(box.start, 5, box.end);
          final count = bytes[box.start + 4];
          _require(box.start + 5, count, box.end);
          for (var i = 0; i < count; i++) {
            if (bytes[box.start + 5 + i] != 8) _precision();
          }
        case 'colr':
          _checkColor(box);
        case 'auxC':
          _require(box.start, 5, box.end);
          final end = box.end - box.start > 260 ? box.start + 260 : box.end;
          final description = String.fromCharCodes(bytes, box.start + 4, end);
          if (description
              .split('\x00')
              .first
              .toLowerCase()
              .contains('hdrgainmap')) {
            _precision();
          }
        case 'mdcv' || 'clli' || 'tmap':
          _precision();
      }
    }
    if (!sawCodec) EditorImagePolicy._reject(EditorImageProblem.format);
    return EditorImageInfo(
      width,
      height,
      usesPlatformCodec: true,
      cleanAperture: cleanAperture,
    );
  }

  int? _apertureEdge(int start, int coded) {
    final numerator = data.getUint32(start);
    final denominator = data.getUint32(start + 4);
    if (denominator == 0 || numerator == 0 || numerator > coded * denominator) {
      _invalid();
    }
    return numerator % denominator == 0 ? numerator ~/ denominator : null;
  }

  List<_ImageBox> _primaryProperties(
    _ImageBox table,
    int primaryId,
    List<_ImageBox> properties,
  ) {
    _require(table.start, 8, table.end);
    final header = data.getUint32(table.start);
    final version = header >> 24;
    if (version > 1 || (header & 0xfffffe) != 0) _invalid();
    final entryCount = data.getUint32(table.start + 4);
    if (entryCount > 4096) _invalid();
    final idSize = version == 0 ? 2 : 4;
    final indexSize = (header & 1) == 0 ? 1 : 2;
    final selected = <_ImageBox>[];
    var offset = table.start + 8;
    for (var i = 0; i < entryCount; i++) {
      _require(offset, idSize + 1, table.end);
      final id = idSize == 2 ? data.getUint16(offset) : data.getUint32(offset);
      offset += idSize;
      final count = bytes[offset++];
      _require(offset, count * indexSize, table.end);
      if (id == primaryId) {
        for (var j = 0; j < count; j++) {
          final at = offset + j * indexSize;
          final index = indexSize == 1
              ? bytes[at] & 0x7f
              : data.getUint16(at) & 0x7fff;
          if (index > properties.length) _invalid();
          if (index != 0) selected.add(properties[index - 1]);
        }
      }
      offset += count * indexSize;
    }
    if (offset != table.end) _invalid();
    return selected;
  }

  void _checkColor(_ImageBox box) {
    _require(box.start, 4, box.end);
    final type = _name(box.start);
    if (type == 'nclx') {
      _require(box.start, 11, box.end);
      final transfer = data.getUint16(box.start + 6);
      if (!const {1, 2, 4, 5, 6, 7, 13, 14, 15}.contains(transfer)) {
        _precision();
      }
      return;
    }
    if (type == 'prof' || type == 'rICC') {
      if (box.end - box.start - 4 > EditorIccProfile.maxBytes) {
        EditorImagePolicy._reject(EditorImageProblem.colorProfile);
      }
      EditorImagePolicy._validateProfile(
        Uint8List.sublistView(bytes, box.start + 4, box.end),
        {'RGB ', 'GRAY'},
      );
      return;
    }
    EditorImagePolicy._reject(EditorImageProblem.colorProfile);
  }

  List<_ImageBox> _boxes(int start, int end) {
    final result = <_ImageBox>[];
    for (var offset = start; offset < end;) {
      if (++_boxesRead > 4096) _invalid();
      _require(offset, 8, end);
      final shortSize = data.getUint32(offset);
      final type = _name(offset + 4);
      final header = shortSize == 1 ? 16 : 8;
      _require(offset, header, end);
      final size = switch (shortSize) {
        0 => end - offset,
        1 => data.getUint64(offset + 8),
        _ => shortSize,
      };
      if (size < header || size > end - offset) _invalid();
      result.add((type: type, start: offset + header, end: offset + size));
      offset += size;
    }
    return result;
  }

  _ImageBox _one(List<_ImageBox> boxes, String type) {
    final matches = boxes.where((box) => box.type == type);
    if (matches.length != 1) _invalid();
    return matches.single;
  }

  String _name(int at) => String.fromCharCodes(bytes, at, at + 4);

  int _uint32(int offset, int end) {
    _require(offset, 4, end);
    return data.getUint32(offset);
  }

  void _require(int offset, int count, int end) {
    if (offset + count > end) _invalid();
  }

  void _dimensions(int width, int height) {
    if (width <= 0 || height <= 0) _invalid();
    if (width > EditorImagePolicy.maxSourceEdge ||
        height > EditorImagePolicy.maxSourceEdge ||
        width * height > EditorImagePolicy.maxSourcePixels) {
      EditorImagePolicy._reject(EditorImageProblem.inputPixels);
    }
  }

  Never _invalid() => EditorImagePolicy._reject(EditorImageProblem.invalid);
  Never _precision() => EditorImagePolicy._reject(EditorImageProblem.precision);
}
