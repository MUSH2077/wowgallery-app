// Configuration field layouts adapted from Eyevinn/mp4ff at
// c32854b13def1229dbc1449b9b40d0341d8d022e (MIT).
// Copyright (c) 2019-2022 Edgeware AB, 2023- Eyevinn Technology AB.
// Copyright (c) 2015 Jean-François Bustarret.
// See docs/third_party/mp4ff_video_config.md for sources and restrictions.
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'video_save_iso_structure.dart';

/// Bounded configuration declarations only. NAL payload semantics, complete
/// media, encryption, native support and actual HDR output are separate checks.
class VideoSaveIsoVideoConfig {
  VideoSaveIsoVideoConfig._({
    required this.width,
    required this.height,
    required this.codecIdentity,
    required this.baseCodecIdentity,
    required this.sampleEntryType,
    required this.expectedNativeCodec,
    required this.configurationType,
    required this.configurationSha256,
    required Map<String, int> fields,
    required Map<String, String> hashes,
    Map<String, int>? color,
    Map<String, int>? masteringDisplay,
    Map<String, int>? contentLight,
    Map<String, int>? dolbyVision,
    this.dolbyCodecIdentity,
  }) : fields = Map.unmodifiable(fields),
       configurationHashes = Map.unmodifiable(hashes),
       colorFields = color == null ? null : Map.unmodifiable(color),
       masteringDisplayFields = masteringDisplay == null
           ? null
           : Map.unmodifiable(masteringDisplay),
       contentLightFields = contentLight == null
           ? null
           : Map.unmodifiable(contentLight),
       dolbyVisionFields = dolbyVision == null
           ? null
           : Map.unmodifiable(dolbyVision);
  final int width, height;
  final String codecIdentity, expectedNativeCodec;
  final String baseCodecIdentity, sampleEntryType;
  final String? dolbyCodecIdentity;
  final String configurationType, configurationSha256;
  final Map<String, int> fields;
  final Map<String, String> configurationHashes;
  final Map<String, int>? colorFields,
      masteringDisplayFields,
      contentLightFields,
      dolbyVisionFields;
  int? get nalLengthBytes => fields['nalLengthBytes'];
  int? get bitDepthLuma => fields['bitDepthLuma'];
  int? get bitDepthChroma => fields['bitDepthChroma'];
  bool get parameterPayloadsValidated => false;

  static Future<VideoSaveIsoVideoConfig> read(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox sampleEntry,
  ) async {
    reader.checkCurrent();
    if (_protected.contains(sampleEntry.type)) _fail('encrypted');
    final baseType = switch (sampleEntry.type) {
      'avc1' || 'dva1' => 'avc1',
      'avc3' || 'dvav' => 'avc3',
      'hvc1' || 'dvh1' => 'hvc1',
      'hev1' || 'dvhe' => 'hev1',
      'av01' || 'dav1' => 'av01',
      _ => _fail('codec_unsupported'),
    };
    final hevc = baseType == 'hvc1' || baseType == 'hev1';
    final av1 = baseType == 'av01';
    final configType = av1
        ? 'av1C'
        : hevc
        ? 'hvcC'
        : 'avcC';
    final fixed = await reader.fields(sampleEntry, offset: 0, count: 78);
    final data = ByteData.sublistView(fixed);
    if (fixed.sublist(0, 6).any((b) => b != 0) ||
        data.getUint16(6) == 0 ||
        data.getUint16(24) == 0 ||
        data.getUint16(26) == 0 ||
        data.getUint16(40) != 1 ||
        fixed[42] > 31 ||
        data.getUint16(74) != 24 ||
        data.getUint16(76) != 65535) {
      _fail('codec_structure');
    }
    final children = await reader.childrenOf(sampleEntry, offset: 78);
    final byType = <String, VideoSaveIsoBox>{};
    for (final child in children) {
      reader.checkCurrent();
      if (_protected.contains(child.type)) _fail('encrypted');
      if (!{
        configType,
        'pasp',
        'btrt',
        'colr',
        'mdcv',
        'clli',
        'dvcC',
        'dvvC',
        'dvwC',
      }.contains(child.type)) {
        _fail('codec_unsupported');
      }
      if (byType.containsKey(child.type)) _fail('codec_structure');
      byType[child.type] = child;
    }
    final config = byType[configType];
    if (config == null) _fail('codec_structure');
    final bytes = await _body(reader, config);
    final parsed = av1
        ? _av1(bytes, baseType, reader.checkCurrent)
        : hevc
        ? _hevc(bytes, baseType, reader.checkCurrent)
        : _avc(bytes, baseType, reader.checkCurrent);
    final digest = sha256.convert(bytes).toString();
    final hashes = {configType: digest};
    Map<String, int>? color, dolbyVision;
    var masteringDisplay = _takeMetadata(parsed.$2, 'mdcv.');
    var contentLight = _takeMetadata(parsed.$2, 'clli.');
    for (final child in children.where((b) => b.type != configType)) {
      final bytes = await _body(reader, child);
      if ({'dvcC', 'dvvC', 'dvwC'}.contains(child.type)) {
        if (dolbyVision != null) _fail('codec_structure');
        dolbyVision = _dolby(bytes, child.type, baseType);
      } else if (child.type == 'colr') {
        color = _color(bytes);
      } else if (child.type == 'mdcv') {
        final declared = _masteringDisplay(bytes);
        if (masteringDisplay != null &&
            !_sameMastering(masteringDisplay, declared)) {
          _fail('codec_structure');
        }
        masteringDisplay = declared;
      } else if (child.type == 'clli') {
        final declared = _contentLight(bytes);
        if (contentLight != null &&
            (contentLight['maxContentLightLevel'] !=
                    declared['maxContentLightLevel'] ||
                contentLight['maxFrameAverageLightLevel'] !=
                    declared['maxFrameAverageLightLevel'])) {
          _fail('codec_structure');
        }
        contentLight = declared;
      } else if (child.type == 'pasp') {
        if (bytes.length != 8 ||
            ByteData.sublistView(bytes).getUint32(0) == 0 ||
            ByteData.sublistView(bytes).getUint32(4) == 0) {
          _fail('codec_structure');
        }
      } else if (bytes.length != 12) {
        _fail('codec_structure');
      }
      hashes[child.type] = sha256.convert(bytes).toString();
    }
    if (dolbyVision != null) {
      _validateDolbyBase(dolbyVision, parsed.$2, baseType, color);
    }
    await reader.verifyLength();
    reader.checkCurrent();
    final isDolbyEntry = sampleEntry.type != baseType;
    if (isDolbyEntry && dolbyVision == null) _fail('codec_structure');
    final dolbyPrefix = switch (baseType) {
      'avc1' => 'dva1',
      'avc3' => 'dvav',
      'hvc1' => 'dvh1',
      'hev1' => 'dvhe',
      _ => 'dav1',
    };
    final dolbyIdentity = dolbyVision == null
        ? null
        : '$dolbyPrefix.${dolbyVision['profile'].toString().padLeft(2, '0')}.${dolbyVision['level'].toString().padLeft(2, '0')}';
    return VideoSaveIsoVideoConfig._(
      width: data.getUint16(24),
      height: data.getUint16(26),
      codecIdentity: isDolbyEntry ? dolbyIdentity! : parsed.$1,
      baseCodecIdentity: parsed.$1,
      sampleEntryType: sampleEntry.type,
      expectedNativeCodec: av1
          ? 'av1'
          : hevc
          ? 'hevc'
          : 'h264',
      configurationType: configType,
      configurationSha256: digest,
      fields: parsed.$2,
      hashes: hashes,
      color: color,
      masteringDisplay: masteringDisplay,
      contentLight: contentLight,
      dolbyVision: dolbyVision,
      dolbyCodecIdentity: dolbyIdentity,
    );
  }
}

void _validateDolbyBase(
  Map<String, int> dolby,
  Map<String, int> fields,
  String baseType,
  Map<String, int>? color,
) {
  final profile = dolby['profile']!, requiredDepth = profile == 9 ? 8 : 10;
  if (fields['bitDepthLuma'] != requiredDepth ||
      fields['bitDepthChroma'] != requiredDepth) {
    _fail('codec_structure');
  }
  if (baseType == 'av01') {
    if (fields['profile'] != 0 ||
        fields['monochrome'] != 0 ||
        fields['subsamplingX'] != 1 ||
        fields['subsamplingY'] != 1) {
      _fail('codec_structure');
    }
  } else {
    if (fields['chromaFormat'] != 1) _fail('codec_structure');
    if (baseType.startsWith('avc')) {
      if (fields['profile'] != 100) _fail('codec_unsupported');
    } else if (fields['profileSpace'] != 0 || fields['profile'] != 2) {
      _fail('codec_unsupported');
    }
  }
  if (color != null) {
    final compatibility = dolby['compatibilityId']!;
    final expectedPrimaries = compatibility == 2 ? 1 : 9;
    final expectedMatrix = compatibility == 2
        ? 1
        : compatibility == 0
        ? 15
        : 9;
    final expectedRange = compatibility == 0 ? 1 : 0;
    final transfers = compatibility == 2
        ? {1}
        : compatibility == 4
        ? {1, 6, 14, 15, 18}
        : {16};
    for (final field in ['primaries', 'matrix', 'transfer']) {
      final value = color[field];
      // Value 2 is the explicitly unspecified declaration, not a successful
      // HDR/color verification. The caller still needs independent evidence.
      if (value == null || value == 2) continue;
      if (field == 'primaries' && value != expectedPrimaries ||
          field == 'matrix' && value != expectedMatrix ||
          field == 'transfer' && !transfers.contains(value)) {
        _fail('codec_structure');
      }
    }
    if (color['fullRange'] != null && color['fullRange'] != expectedRange) {
      _fail('codec_structure');
    }
  }
}

Map<String, int> _dolby(Uint8List bytes, String boxType, String baseType) {
  if (bytes.length != 24) _fail('codec_structure');
  if (bytes[0] != 1 || bytes[1] != 0) _fail('codec_unsupported');
  final profile = bytes[2] >> 1,
      level = ((bytes[2] & 1) << 5) | (bytes[3] >> 3);
  final rpu = (bytes[3] >> 2) & 1,
      enhancement = (bytes[3] >> 1) & 1,
      base = bytes[3] & 1,
      compatibility = bytes[4] >> 4;
  if (bytes[4] & 15 != 0 || bytes.sublist(5).any((n) => n != 0)) {
    _fail('codec_unsupported');
  }
  const compatibilityByProfile = {
    5: {0},
    7: {6},
    8: {1, 4},
    9: {2},
    10: {0, 1, 4},
  };
  if (compatibilityByProfile[profile]?.contains(compatibility) != true ||
      level < 1 ||
      level > 13) {
    _fail('codec_unsupported');
  }
  final expectedBox = profile <= 7
      ? 'dvcC'
      : profile <= 9
      ? 'dvvC'
      : 'dvwC';
  final family = baseType == 'av01'
      ? 10
      : baseType.startsWith('avc')
      ? 9
      : 0;
  if (boxType != expectedBox ||
      family == 0 && !{5, 7, 8}.contains(profile) ||
      family != 0 && profile != family ||
      rpu != 1 ||
      base != 1 ||
      (enhancement == 1) != (profile == 7)) {
    _fail('codec_structure');
  }
  return {
    'versionMajor': bytes[0],
    'versionMinor': bytes[1],
    'profile': profile,
    'level': level,
    'rpuPresent': rpu,
    'enhancementLayerPresent': enhancement,
    'baseLayerPresent': base,
    'compatibilityId': compatibility,
  };
}

Map<String, int> _color(Uint8List bytes) {
  if (bytes.length < 4) _fail('codec_structure');
  final type = String.fromCharCodes(bytes.sublist(0, 4));
  if (type != 'nclx' && type != 'nclc') _fail('codec_unsupported');
  if (bytes.length != (type == 'nclx' ? 11 : 10)) _fail('codec_structure');
  final d = ByteData.sublistView(bytes),
      primaries = d.getUint16(4),
      transfer = d.getUint16(6),
      matrix = d.getUint16(8);
  if (!{1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 22}.contains(primaries) ||
      !{
        1,
        2,
        4,
        5,
        6,
        7,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        16,
        17,
        18,
      }.contains(transfer) ||
      !{0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15}.contains(matrix)) {
    _fail('codec_unsupported');
  }
  if (type == 'nclx' && bytes[10] & 127 != 0) _fail('codec_structure');
  return {
    'primaries': primaries,
    'transfer': transfer,
    'matrix': matrix,
    if (type == 'nclx') 'fullRange': bytes[10] >> 7,
  };
}

Map<String, int>? _takeMetadata(Map<String, int> fields, String prefix) {
  final keys = fields.keys.where((k) => k.startsWith(prefix)).toList();
  if (keys.isEmpty) return null;
  return {
    for (final key in keys) key.substring(prefix.length): fields.remove(key)!,
  };
}

bool _sameMastering(Map<String, int> a, Map<String, int> b) {
  for (final key in [
    'primary0X',
    'primary0Y',
    'primary1X',
    'primary1Y',
    'primary2X',
    'primary2Y',
    'whiteX',
    'whiteY',
  ]) {
    if (a[key]! * b['chromaticityDenominator']! !=
        b[key]! * a['chromaticityDenominator']!) {
      return false;
    }
  }
  for (final key in ['maxLuminance', 'minLuminance']) {
    if (a[key]! * b['${key}Denominator']! !=
        b[key]! * a['${key}Denominator']!) {
      return false;
    }
  }
  return true;
}

Map<String, int> _masteringDisplay(Uint8List bytes, {bool av1 = false}) {
  if (bytes.length != 24) _fail('codec_structure');
  final d = ByteData.sublistView(bytes), fields = <String, int>{};
  final chromaDen = av1 ? 65536 : 50000,
      maxDen = av1 ? 256 : 10000,
      minDen = av1 ? 16384 : 10000;
  for (var i = 0; i < 3; i++) {
    final x = d.getUint16(i * 4), y = d.getUint16(i * 4 + 2);
    if (x > chromaDen || y > chromaDen || x + y > chromaDen) {
      _fail('codec_structure');
    }
    final rgb = av1 ? i : [1, 2, 0][i];
    fields['primary${rgb}X'] = x;
    fields['primary${rgb}Y'] = y;
  }
  final x = d.getUint16(12),
      y = d.getUint16(14),
      max = d.getUint32(16),
      min = d.getUint32(20);
  if (x > chromaDen ||
      y > chromaDen ||
      x + y > chromaDen ||
      min * maxDen > max * minDen) {
    _fail('codec_structure');
  }
  return fields..addAll({
    'whiteX': x,
    'whiteY': y,
    'maxLuminance': max,
    'minLuminance': min,
    'chromaticityDenominator': chromaDen,
    'maxLuminanceDenominator': maxDen,
    'minLuminanceDenominator': minDen,
  });
}

Map<String, int> _contentLight(Uint8List bytes) {
  if (bytes.length != 4) _fail('codec_structure');
  final d = ByteData.sublistView(bytes),
      max = d.getUint16(0),
      avg = d.getUint16(2);
  if (max != 0 && avg > max) _fail('codec_structure');
  return {'maxContentLightLevel': max, 'maxFrameAverageLightLevel': avg};
}

const _protected = {
  'encv',
  'enca',
  'sinf',
  'schm',
  'schi',
  'tenc',
  'senc',
  'pssh',
  'saiz',
  'saio',
  'ipro',
  'drmi',
  'drms',
};
Never _fail(String code) => throw VideoSaveIsoException(code);
Future<Uint8List> _body(
  VideoSaveIsoBoxReader reader,
  VideoSaveIsoBox box,
) async {
  final size = box.headerOffset + box.boxSize - box.dataOffset;
  if (size < 1 || size > 65536) _fail('limit');
  return reader.fields(box, offset: 0, count: size);
}

(String, Map<String, int>) _avc(
  Uint8List bytes,
  String type,
  void Function() check,
) {
  final c = _Cursor(bytes, check);
  if (c.u8() != 1) _fail('codec_unsupported');
  final profile = c.u8(), compatibility = c.u8(), level = c.u8();
  const baseProfiles = {66, 77, 88};
  const extendedProfiles = {100, 110, 122, 144};
  if (!baseProfiles.contains(profile) && !extendedProfiles.contains(profile)) {
    _fail('codec_unsupported');
  }
  final length = c.u8(), spsByte = c.u8();
  if (length & 0xfc != 0xfc || length & 3 == 2 || spsByte & 0xe0 != 0xe0) {
    _fail('codec_structure');
  }
  final sps = spsByte & 31;
  if (sps == 0) _fail('codec_unsupported');
  void nal(int expectedType) {
    final n = c.u16();
    if (n < (expectedType == 7 ? 4 : 1)) _fail('codec_structure');
    final start = c.position;
    c.skip(n);
    if (bytes[start] & 0x80 != 0 || bytes[start] & 31 != expectedType) {
      _fail('codec_structure');
    }
    if (expectedType == 7 &&
        (bytes[start + 1] != profile ||
            bytes[start + 2] != compatibility ||
            bytes[start + 3] != level)) {
      _fail('codec_structure');
    }
  }

  for (var i = 0; i < sps; i++) {
    nal(7);
  }
  final pps = c.u8();
  if (pps == 0) _fail('codec_unsupported');
  for (var i = 0; i < pps; i++) {
    nal(8);
  }
  final fields = <String, int>{
    'profile': profile,
    'compatibility': compatibility,
    'level': level,
    'nalLengthBytes': (length & 3) + 1,
    'spsCount': sps,
    'ppsCount': pps,
  };
  if (extendedProfiles.contains(profile)) {
    final chroma = c.u8(),
        luma = c.u8(),
        chromaDepth = c.u8(),
        extensions = c.u8();
    if (chroma & 0xfc != 0xfc ||
        luma & 0xf8 != 0xf8 ||
        chromaDepth & 0xf8 != 0xf8) {
      _fail('codec_structure');
    }
    for (var i = 0; i < extensions; i++) {
      nal(13);
    }
    fields.addAll({
      'chromaFormat': chroma & 3,
      'bitDepthLuma': 8 + (luma & 7),
      'bitDepthChroma': 8 + (chromaDepth & 7),
      'spsExtensionCount': extensions,
    });
  }
  c.end();
  return (
    '$type.${[profile, compatibility, level].map((n) => n.toRadixString(16).padLeft(2, '0')).join()}',
    fields,
  );
}

class _Cursor {
  _Cursor(this.bytes, this.check);
  final Uint8List bytes;
  final void Function() check;
  int position = 0;
  int u8() {
    check();
    if (position >= bytes.length) _fail('codec_structure');
    return bytes[position++];
  }

  int u16() => u8() * 256 + u8();
  int u32() => u16() * 65536 + u16();
  int leb128() {
    var value = 0;
    for (var i = 0; i < 8; i++) {
      final next = u8();
      value += (next & 127) * (1 << (7 * i));
      if (value > 65536) _fail('codec_structure');
      if (next & 128 == 0) return value;
    }
    _fail('codec_structure');
  }

  void skip(int n) {
    check();
    if (n < 0 || n > bytes.length - position) _fail('codec_structure');
    position += n;
  }

  void end() {
    check();
    if (position != bytes.length) _fail('codec_unsupported');
  }
}

(String, Map<String, int>) _av1(
  Uint8List bytes,
  String type,
  void Function() check,
) {
  final c = _Cursor(bytes, check);
  if (c.u8() != 0x81) _fail('codec_unsupported');
  final profileLevel = c.u8(), format = c.u8(), delay = c.u8();
  final profile = profileLevel >> 5,
      level = profileLevel & 31,
      tier = format >> 7;
  final high = (format >> 6) & 1,
      twelve = (format >> 5) & 1,
      mono = (format >> 4) & 1;
  final x = (format >> 3) & 1, y = (format >> 2) & 1, position = format & 3;
  final depth = twelve == 1
      ? 12
      : high == 1
      ? 10
      : 8;
  if (profile > 2 || (level > 23 && level != 31)) _fail('codec_unsupported');
  if (delay & 0xe0 != 0 ||
      delay & 0x10 == 0 && delay & 15 != 0 ||
      tier == 1 && level <= 7 ||
      twelve == 1 && (profile != 2 || high != 1) ||
      position == 3 ||
      (x != 1 || y != 1) && position != 0 ||
      mono == 1 && (profile == 1 || x != 1 || y != 1 || position != 0) ||
      mono == 0 && profile == 0 && (x != 1 || y != 1) ||
      profile == 1 && (x != 0 || y != 0) ||
      mono == 0 && profile == 2 && depth != 12 && (x != 1 || y != 0) ||
      x == 0 && y == 1) {
    _fail('codec_structure');
  }
  var obus = 0;
  final metadata = <String, int>{}, metadataTypes = <int>{};
  while (c.position < bytes.length) {
    if (++obus > 256) _fail('limit');
    final header = c.u8(), kind = (header >> 3) & 15;
    if (header & 0x81 != 0 || header & 2 == 0) _fail('codec_structure');
    if (header & 4 != 0) {
      final extension = c.u8();
      if (extension != 0) _fail('codec_unsupported');
    }
    final length = c.leb128(), start = c.position;
    c.skip(length);
    if (kind == 1) {
      if (obus != 1) _fail('codec_structure');
      if (length == 0 || bytes[start] >> 5 != profile) _fail('codec_structure');
    } else if (kind == 5 && obus > 1) {
      final m = _Cursor(
        Uint8List.sublistView(bytes, start, start + length),
        check,
      );
      final metadataType = m.leb128();
      if (!{1, 2}.contains(metadataType)) _fail('codec_unsupported');
      if (!metadataTypes.add(metadataType)) _fail('codec_structure');
      final payloadSize = metadataType == 1 ? 4 : 24, bodyStart = m.position;
      m.skip(payloadSize);
      if (m.u8() != 128) _fail('codec_structure');
      while (m.position < m.bytes.length) {
        if (m.u8() != 0) _fail('codec_structure');
      }
      final body = Uint8List.sublistView(
        m.bytes,
        bodyStart,
        bodyStart + payloadSize,
      );
      final values = metadataType == 1
          ? _contentLight(body)
          : _masteringDisplay(body, av1: true);
      final prefix = metadataType == 1 ? 'clli.' : 'mdcv.';
      metadata.addAll({
        for (final field in values.entries) '$prefix${field.key}': field.value,
      });
    } else {
      _fail('codec_unsupported');
    }
  }
  if (obus == 0) _fail('codec_unsupported');
  c.end();
  return (
    '$type.$profile.${level.toString().padLeft(2, '0')}${tier == 0 ? 'M' : 'H'}.${depth.toString().padLeft(2, '0')}',
    {
      'profile': profile,
      'level': level,
      'tier': tier,
      'bitDepthLuma': depth,
      'bitDepthChroma': depth,
      'monochrome': mono,
      'subsamplingX': x,
      'subsamplingY': y,
      'chromaSamplePosition': position,
      'initialPresentationDelayPresent': (delay >> 4) & 1,
      if (delay & 0x10 != 0) 'initialPresentationDelayMinusOne': delay & 15,
      'obuCount': obus,
      ...metadata,
    },
  );
}

(String, Map<String, int>) _hevc(
  Uint8List bytes,
  String type,
  void Function() check,
) {
  final c = _Cursor(bytes, check);
  if (c.u8() != 1) _fail('codec_unsupported');
  final profileByte = c.u8(), compatibility = c.u32();
  final constraints = List<int>.generate(6, (_) => c.u8());
  final level = c.u8(),
      spatial = c.u16(),
      parallelism = c.u8(),
      chroma = c.u8();
  final luma = c.u8(),
      chromaDepth = c.u8(),
      frameRate = c.u16(),
      temporal = c.u8();
  if (spatial & 0xf000 != 0xf000 ||
      parallelism & 0xfc != 0xfc ||
      chroma & 0xfc != 0xfc ||
      luma & 0xf8 != 0xf8 ||
      chromaDepth & 0xf8 != 0xf8 ||
      temporal & 3 == 2) {
    _fail('codec_structure');
  }
  final profile = profileByte & 31;
  if (profile == 0 || profile > 11) _fail('codec_unsupported');
  final arrays = c.u8(), seen = <int>{};
  var nalCount = 0;
  if (arrays == 0 || arrays > 5) _fail('codec_unsupported');
  for (var i = 0; i < arrays; i++) {
    final header = c.u8(), kind = header & 63, count = c.u16();
    if (header & 0x40 != 0 ||
        !{32, 33, 34, 39, 40}.contains(kind) ||
        !seen.add(kind) ||
        count == 0) {
      _fail('codec_structure');
    }
    if (type == 'hvc1' && kind <= 34 && header & 0x80 == 0) {
      _fail('codec_unsupported');
    }
    nalCount += count;
    if (nalCount > 1024) _fail('limit');
    for (var n = 0; n < count; n++) {
      final length = c.u16(), start = c.position;
      if (length < 3) _fail('codec_structure');
      c.skip(length);
      if (bytes[start] & 0x80 != 0 ||
          (bytes[start] >> 1) & 63 != kind ||
          bytes[start] & 1 != 0 ||
          bytes[start + 1] >> 3 != 0 ||
          bytes[start + 1] & 7 == 0) {
        _fail('codec_structure');
      }
    }
  }
  if (!seen.containsAll({32, 33, 34})) _fail('codec_unsupported');
  c.end();
  var reversed = 0;
  for (var i = 0; i < 32; i++) {
    reversed = reversed * 2 + ((compatibility >> i) & 1);
  }
  while (constraints.length > 1 && constraints.last == 0) {
    constraints.removeLast();
  }
  final space = ['', 'A', 'B', 'C'][profileByte >> 6];
  final tier = profileByte & 32 == 0 ? 'L' : 'H';
  final suffix = constraints
      .map((n) => '.${n.toRadixString(16).toUpperCase()}')
      .join();
  return (
    '$type.$space$profile.${reversed.toRadixString(16).toUpperCase()}.$tier$level$suffix',
    {
      'profile': profile,
      'profileSpace': profileByte >> 6,
      'tier': (profileByte >> 5) & 1,
      'compatibility': compatibility,
      'level': level,
      'chromaFormat': chroma & 3,
      'bitDepthLuma': 8 + (luma & 7),
      'bitDepthChroma': 8 + (chromaDepth & 7),
      'minSpatialSegmentation': spatial & 4095,
      'parallelism': parallelism & 3,
      'averageFrameRate': frameRate,
      'constantFrameRate': temporal >> 6,
      'temporalLayers': (temporal >> 3) & 7,
      'temporalIdNested': (temporal >> 2) & 1,
      'nalLengthBytes': (temporal & 3) + 1,
      'nalCount': nalCount,
    },
  );
}
