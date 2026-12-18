import 'dart:typed_data';
import 'dart:convert';

import 'package:archive/archive.dart' show getCrc32;
import 'package:image/image.dart' as image;

import 'editor_icc_profile.dart';
import 'editor_srgb_profile.dart';

part 'editor_iso_image.dart';

enum EditorImageProblem {
  invalid,
  format,
  animated,
  colorProfile,
  precision,
  inputBytes,
  inputPixels,
  resizeRequired,
  outputSize,
}

enum EditorOutputFormat {
  png('image/png', 'png'),
  jpeg('image/jpeg', 'jpg');

  const EditorOutputFormat(this.mimeType, this.extension);
  final String mimeType, extension;
}

class EditorImageException implements Exception {
  const EditorImageException(this.problem);
  final EditorImageProblem problem;

  @override
  String toString() => 'EditorImageException(${problem.name})';
}

/// Pixel-only host input. Source paths, credentials and metadata never reach
/// the third-party editor.
class EditorPreparedImage {
  const EditorPreparedImage(
    this.bytes,
    this.width,
    this.height, {
    this.format = EditorOutputFormat.png,
  });

  final Uint8List bytes;
  final int width, height;
  final EditorOutputFormat format;
}

class EditorImageInfo {
  const EditorImageInfo(
    this.width,
    this.height, {
    this.hasCanonicalSrgbProfile = false,
    this.isUltraHdrJpeg = false,
    this.usesPlatformCodec = false,
    this.cleanAperture,
  });
  final int width, height;
  final bool isUltraHdrJpeg;
  final bool usesPlatformCodec;
  final (int, int)? cleanAperture;

  bool matchesDecoderSize(int width, int height) {
    final first = (width, height), swapped = (height, width);
    // EXIF and HEIF rotation can swap axes. Some platform decoders also
    // return HEIF's declared visible aperture instead of the coded raster.
    return first == (this.width, this.height) ||
        swapped == (this.width, this.height) ||
        first == cleanAperture ||
        swapped == cleanAperture;
  }

  /// Exact validated host RGB profile identity, never inferred from a decoder's
  /// color-space enum. Other profiles retain the established conversion path.
  final bool hasCanonicalSrgbProfile;
  bool get needsResize =>
      width > EditorImagePolicy.maxWorkingEdge ||
      height > EditorImagePolicy.maxWorkingEdge ||
      width * height > EditorImagePolicy.maxWorkingPixels;

  bool get canRenderOriginal =>
      width <= EditorImagePolicy.maxWorkingEdge &&
      height <= EditorImagePolicy.maxWorkingEdge &&
      width * height <= EditorImagePolicy.maxRenderPixels;
}

abstract final class EditorImagePolicy {
  static const maxInputBytes = 32 * 1024 * 1024;
  static const maxOutputBytes = 48 * 1024 * 1024;
  static const maxSourcePixels = 24 * 1024 * 1024;
  static const maxWorkingPixels = 8 * 1024 * 1024;
  static const maxRenderPixels = 12000000;
  static const maxSourceEdge = 32768;
  static const maxWorkingEdge = 4096;

  static Never _reject(EditorImageProblem problem) =>
      throw EditorImageException(problem);

  /// Header and color-policy checks happen before allocating decoded pixels.
  /// Static SDR input may contain bounded, supported ICC profiles.
  static EditorImageInfo inspect(Uint8List encoded, {bool output = false}) {
    if (encoded.length > (output ? maxOutputBytes : maxInputBytes)) {
      _reject(
        output ? EditorImageProblem.outputSize : EditorImageProblem.inputBytes,
      );
    }
    late final EditorImageInfo info;
    if (encoded.length >= 8 &&
        _same(encoded, const [137, 80, 78, 71, 13, 10, 26, 10])) {
      info = _pngInfo(encoded);
    } else if (encoded.length >= 2 &&
        encoded[0] == 0xff &&
        encoded[1] == 0xd8) {
      info = _jpegInfo(encoded);
    } else if (encoded.length >= 12 &&
        _same(encoded, const [0x52, 0x49, 0x46, 0x46]) &&
        _same(Uint8List.sublistView(encoded, 8), const [
          0x57,
          0x45,
          0x42,
          0x50,
        ])) {
      info = _webpInfo(encoded);
    } else if (encoded.length >= 16 &&
        ByteData.sublistView(encoded).getUint32(4) == 0x66747970) {
      info = _IsoImageHeader(encoded).inspect();
    } else if (encoded.length >= 6 &&
        ascii.decode(encoded.sublist(0, 3), allowInvalid: true) == 'GIF') {
      _reject(EditorImageProblem.animated);
    } else {
      _reject(EditorImageProblem.format);
    }
    if (info.width <= 0 || info.height <= 0) {
      _reject(EditorImageProblem.invalid);
    }
    if (output && (info.isUltraHdrJpeg || info.usesPlatformCodec)) {
      _reject(EditorImageProblem.format);
    }
    if (output && !info.canRenderOriginal) {
      _reject(EditorImageProblem.outputSize);
    }
    if (info.width > maxSourceEdge ||
        info.height > maxSourceEdge ||
        info.width * info.height > maxSourcePixels) {
      _reject(EditorImageProblem.inputPixels);
    }
    return info;
  }

  static bool _same(List<int> value, List<int> prefix) {
    if (value.length < prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (value[i] != prefix[i]) return false;
    }
    return true;
  }

  static bool _canonicalSrgb(Uint8List profile) {
    final canonical = EditorSrgbProfile.bytes;
    return profile.length == canonical.length && _same(profile, canonical);
  }

  static EditorImageInfo _webpInfo(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    if (data.getUint32(4, Endian.little) + 8 != bytes.length) {
      _reject(EditorImageProblem.invalid);
    }
    int u24(int i) => bytes[i] | (bytes[i + 1] << 8) | (bytes[i + 2] << 16);
    (int, int)? canvas, frame;
    Uint8List? profile;
    var offset = 12, chunks = 0;
    while (offset + 8 <= bytes.length) {
      if (++chunks > 4096) _reject(EditorImageProblem.invalid);
      final type = data.getUint32(offset);
      final size = data.getUint32(offset + 4, Endian.little);
      final start = offset + 8, end = start + size + (size & 1);
      if (end > bytes.length) _reject(EditorImageProblem.invalid);
      switch (type) {
        case 0x56503858: // VP8X
          if (chunks != 1 || size != 10) _reject(EditorImageProblem.invalid);
          if ((bytes[start] & 2) != 0) _reject(EditorImageProblem.animated);
          canvas = (u24(start + 4) + 1, u24(start + 7) + 1);
        case 0x414e494d || 0x414e4d46: // ANIM and ANMF
          _reject(EditorImageProblem.animated);
        case 0x56503820: // VP8
          if (frame != null || size < 10 || u24(start + 3) != 0x2a019d) {
            _reject(EditorImageProblem.invalid);
          }
          frame = (
            data.getUint16(start + 6, Endian.little) & 0x3fff,
            data.getUint16(start + 8, Endian.little) & 0x3fff,
          );
        case 0x5650384c: // VP8L
          if (frame != null || size < 5 || bytes[start] != 0x2f) {
            _reject(EditorImageProblem.invalid);
          }
          final bits = data.getUint32(start + 1, Endian.little);
          frame = ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
        case 0x49434350: // ICCP
          if (profile != null || size > EditorIccProfile.maxBytes) {
            _reject(EditorImageProblem.colorProfile);
          }
          profile = Uint8List.sublistView(bytes, start, start + size);
          _validateProfile(profile, {'RGB '});
      }
      offset = end;
    }
    if (offset != bytes.length ||
        frame == null ||
        (canvas != null && canvas != frame)) {
      _reject(EditorImageProblem.invalid);
    }
    return EditorImageInfo(
      frame.$1,
      frame.$2,
      hasCanonicalSrgbProfile: profile != null && _canonicalSrgb(profile),
    );
  }

  static EditorImageInfo _pngInfo(Uint8List bytes) {
    var offset = 8;
    var chunks = 0;
    EditorImageInfo? info;
    Uint8List? profile;
    int? colorType;
    var nonSrgb = false, hasSrgb = false, hasPixels = false;
    while (offset + 12 <= bytes.length) {
      if (++chunks > 4096) _reject(EditorImageProblem.invalid);
      final size = ByteData.sublistView(bytes, offset, offset + 4).getUint32(0);
      final end = offset + 12 + size;
      if (end > bytes.length) _reject(EditorImageProblem.invalid);
      final type = ascii.decode(
        bytes.sublist(offset + 4, offset + 8),
        allowInvalid: true,
      );
      final data = ByteData.sublistView(bytes, offset + 8, end - 4);
      if (info == null && type != 'IHDR') _reject(EditorImageProblem.invalid);
      if (type == 'IHDR') {
        if (info != null || size != 13) _reject(EditorImageProblem.invalid);
        info = EditorImageInfo(data.getUint32(0), data.getUint32(4));
        if (data.getUint8(8) > 8) _reject(EditorImageProblem.precision);
        colorType = data.getUint8(9);
      } else if (type == 'acTL') {
        _reject(EditorImageProblem.animated);
      } else if (type == 'iCCP') {
        if (profile != null ||
            hasPixels ||
            hasSrgb ||
            size > EditorIccProfile.maxBytes) {
          _reject(EditorImageProblem.colorProfile);
        }
        final payload = Uint8List.sublistView(bytes, offset + 8, end - 4);
        final separator = payload.indexOf(0);
        if (separator < 1 ||
            separator > 79 ||
            separator + 2 >= size ||
            payload[separator + 1] != 0 ||
            getCrc32(Uint8List.sublistView(bytes, offset + 4, end - 4)) !=
                ByteData.sublistView(bytes, end - 4, end).getUint32(0)) {
          _reject(EditorImageProblem.colorProfile);
        }
        try {
          profile = EditorIccProfile.inflate(
            Uint8List.sublistView(payload, separator + 2),
          );
        } on FormatException {
          _reject(EditorImageProblem.colorProfile);
        }
      } else if (type == 'IDAT') {
        hasPixels = true;
      } else if (type == 'sRGB') {
        if (profile != null || size != 1 || data.getUint8(0) > 3) {
          _reject(EditorImageProblem.colorProfile);
        }
        hasSrgb = true;
      } else if (type == 'cICP' || type == 'mDCv' || type == 'cLLi') {
        _reject(EditorImageProblem.colorProfile);
      } else if (type == 'gAMA') {
        if (size != 4 || data.getUint32(0) != 45455) {
          nonSrgb = true;
        }
      } else if (type == 'cHRM') {
        const srgb = [31270, 32900, 64000, 33000, 30000, 60000, 15000, 6000];
        if (size != 32 ||
            List.generate(
              8,
              (i) => data.getUint32(i * 4),
            ).indexed.any((value) => value.$2 != srgb[value.$1])) {
          nonSrgb = true;
        }
      } else if (type == 'IEND') {
        if (size != 0 || info == null) _reject(EditorImageProblem.invalid);
        if (profile != null) {
          _validateProfile(profile, {
            if (colorType == 0 || colorType == 4) 'GRAY' else 'RGB ',
          });
        } else if (nonSrgb) {
          _reject(EditorImageProblem.colorProfile);
        }
        return EditorImageInfo(
          info.width,
          info.height,
          hasCanonicalSrgbProfile: profile != null && _canonicalSrgb(profile),
        );
      }
      offset = end;
    }
    _reject(EditorImageProblem.invalid);
  }

  static EditorImageInfo _jpegInfo(Uint8List bytes) {
    var offset = 2;
    var segments = 0;
    EditorImageInfo? info;
    int? components, partCount;
    var profileBytes = 0;
    var isUltraHdr = false;
    final profileParts = <int, Uint8List>{};
    while (offset < bytes.length) {
      if (++segments > 4096) _reject(EditorImageProblem.invalid);
      if (bytes[offset++] != 0xff) _reject(EditorImageProblem.invalid);
      while (offset < bytes.length && bytes[offset] == 0xff) {
        offset++;
      }
      if (offset >= bytes.length) _reject(EditorImageProblem.invalid);
      final marker = bytes[offset++];
      if (marker == 0xda || marker == 0xd9) {
        if (info == null) _reject(EditorImageProblem.invalid);
        var canonicalSrgb = false;
        if (profileParts.isNotEmpty) {
          if (profileParts.length != partCount) {
            _reject(EditorImageProblem.colorProfile);
          }
          final profile = BytesBuilder(copy: false);
          for (var i = 1; i <= partCount!; i++) {
            final part = profileParts[i];
            if (part == null) _reject(EditorImageProblem.colorProfile);
            profile.add(part);
          }
          final embeddedProfile = profile.takeBytes();
          _validateProfile(embeddedProfile, {
            if (components == 4) 'CMYK' else 'RGB ',
            if (components == 1) 'GRAY',
          });
          canonicalSrgb = components == 3 && _canonicalSrgb(embeddedProfile);
        } else if (components == 4) {
          _reject(EditorImageProblem.colorProfile);
        }
        return EditorImageInfo(
          info.width,
          info.height,
          hasCanonicalSrgbProfile: canonicalSrgb,
          isUltraHdrJpeg: isUltraHdr,
        );
      }
      if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7)) continue;
      if (offset + 2 > bytes.length) _reject(EditorImageProblem.invalid);
      final size = (bytes[offset] << 8) | bytes[offset + 1];
      final end = offset + size;
      if (size < 2 || end > bytes.length) _reject(EditorImageProblem.invalid);
      final payload = Uint8List.sublistView(bytes, offset + 2, end);
      if (!isUltraHdr && _isGainMapSignal(marker, payload)) isUltraHdr = true;
      if (marker == 0xe2 && _same(payload, ascii.encode('ICC_PROFILE\x00'))) {
        if (payload.length < 15) _reject(EditorImageProblem.colorProfile);
        final number = payload[12], count = payload[13];
        if (count == 0 ||
            number == 0 ||
            number > count ||
            (partCount != null && partCount != count) ||
            profileParts.containsKey(number)) {
          _reject(EditorImageProblem.colorProfile);
        }
        partCount = count;
        final part = Uint8List.sublistView(payload, 14);
        profileBytes += part.length;
        if (profileBytes > EditorIccProfile.maxBytes) {
          _reject(EditorImageProblem.colorProfile);
        }
        profileParts[number] = part;
      }
      const frames = {
        0xc0,
        0xc1,
        0xc2,
        0xc3,
        0xc5,
        0xc6,
        0xc7,
        0xc9,
        0xca,
        0xcb,
        0xcd,
        0xce,
        0xcf,
      };
      if (frames.contains(marker)) {
        if (info != null) _reject(EditorImageProblem.invalid);
        if (payload.length < 6) _reject(EditorImageProblem.invalid);
        if (payload[0] != 8) _reject(EditorImageProblem.precision);
        components = payload[5];
        if (components != 1 && components != 3 && components != 4) {
          _reject(EditorImageProblem.colorProfile);
        }
        info = EditorImageInfo(
          (payload[3] << 8) | payload[4],
          (payload[1] << 8) | payload[2],
        );
      }
      offset = end;
    }
    _reject(EditorImageProblem.invalid);
  }

  static final _xmp = ascii.encode('http://ns.adobe.com/xap/1.0/\x00');
  static final _isoGainMap = ascii.encode('urn:iso:std:iso:ts:21496:-1\x00');
  static final _mpf = ascii.encode('MPF\x00');
  static final _gainMapVersion = RegExp(r'''\bVersion\s*=\s*["']1\.0["']''');

  static bool _isGainMapSignal(int marker, Uint8List payload) {
    if (marker == 0xe2) {
      return payload.length >= _isoGainMap.length + 4 &&
          _same(payload, _isoGainMap);
    }
    if (marker != 0xe1 || !_same(payload, _xmp)) return false;
    final xml = utf8.decode(payload, allowMalformed: true);
    return xml.contains('http://ns.adobe.com/hdr-gain-map/1.0/') &&
        _gainMapVersion.hasMatch(xml);
  }

  /// Retains only the primary JPEG and removes gain-map directory metadata.
  /// EXIF orientation and the bounded source ICC still reach native decoding.
  static Uint8List ultraHdrSdrBase(Uint8List bytes) {
    final result = BytesBuilder(copy: false);
    var offset = 2, keptFrom = 0, markers = 0;
    var inScan = false, sawScan = false;
    while (offset < bytes.length) {
      if (inScan) {
        offset = bytes.indexOf(0xff, offset);
        if (offset < 0) break;
      }
      final start = offset;
      if (bytes[offset++] != 0xff) _reject(EditorImageProblem.invalid);
      while (offset < bytes.length && bytes[offset] == 0xff) {
        offset++;
      }
      if (offset >= bytes.length) break;
      final marker = bytes[offset++];
      if (inScan && (marker == 0 || (marker >= 0xd0 && marker <= 0xd7))) {
        continue;
      }
      if (++markers > 8192) _reject(EditorImageProblem.invalid);
      if (marker == 0xd9 && sawScan) {
        result.add(Uint8List.sublistView(bytes, keptFrom, offset));
        return result.takeBytes();
      }
      if (marker == 0x01) continue;
      if (marker == 0 || marker == 0xd8 || offset + 2 > bytes.length) break;
      final size = (bytes[offset] << 8) | bytes[offset + 1];
      final end = offset + size;
      if (size < 2 || end > bytes.length) break;
      if (marker == 0xe1 || marker == 0xe2) {
        final payload = Uint8List.sublistView(bytes, offset + 2, end);
        if (marker == 0xe1 && _same(payload, _xmp) ||
            marker == 0xe2 &&
                (_same(payload, _mpf) || _same(payload, _isoGainMap))) {
          result.add(Uint8List.sublistView(bytes, keptFrom, start));
          keptFrom = end;
        }
      }
      offset = end;
      inScan = marker == 0xda;
      sawScan |= inScan;
    }
    _reject(EditorImageProblem.invalid);
  }

  static void _validateProfile(Uint8List profile, Set<String> spaces) {
    try {
      EditorIccProfile.validate(profile, spaces);
    } on FormatException {
      _reject(EditorImageProblem.colorProfile);
    }
  }

  /// Encode only a size-checked native RGBA8 plane. Compressed source bytes are
  /// never fed to the Dart image decoder: its IDAT/text inflation is unbounded.
  /// A fresh container excludes source metadata and identifies converted sRGB.
  static EditorPreparedImage encodeRgba(
    Uint8List rgba,
    int width,
    int height, {
    EditorOutputFormat format = EditorOutputFormat.png,
  }) {
    if (width <= 0 ||
        height <= 0 ||
        width > maxWorkingEdge ||
        height > maxWorkingEdge ||
        width * height > maxRenderPixels) {
      _reject(EditorImageProblem.outputSize);
    }
    if (rgba.length != width * height * 4) _reject(EditorImageProblem.invalid);
    var pixels = image.Image.fromBytes(
      width: width,
      height: height,
      bytes: rgba.buffer,
      bytesOffset: rgba.offsetInBytes,
      numChannels: 4,
      order: image.ChannelOrder.rgba,
    );
    if (format == EditorOutputFormat.jpeg) {
      final opaque = image.Image(
        width: pixels.width,
        height: pixels.height,
        numChannels: 3,
      );
      image.fill(opaque, color: image.ColorRgb8(255, 255, 255));
      image.compositeImage(opaque, pixels);
      pixels = opaque;
    }
    late final Uint8List bytes;
    if (format == EditorOutputFormat.png) {
      pixels.iccProfile = image.IccProfile(
        'sRGB',
        image.IccProfileCompression.none,
        EditorSrgbProfile.bytes,
      );
      bytes = Uint8List.fromList(image.encodePng(pixels));
    } else {
      // image 4.10.1's ICC writer omits JPEG ICC sequence/count bytes. Write
      // this one small canonical APP2 segment per ICC.1 embedding instead.
      final jpeg = image.encodeJpg(pixels, quality: 95);
      final profile = EditorSrgbProfile.bytes;
      final size = 16 + profile.length;
      // JFIF requires APP0 immediately after SOI. Preserve the encoder's header
      // and insert ICC after it, before the remaining image segments.
      if (jpeg.length < 6 || jpeg[2] != 0xff || jpeg[3] != 0xe0) {
        _reject(EditorImageProblem.invalid);
      }
      final afterJfif = 4 + ((jpeg[4] << 8) | jpeg[5]);
      if (afterJfif > jpeg.length) _reject(EditorImageProblem.invalid);
      bytes = Uint8List.fromList([
        ...jpeg.take(afterJfif),
        0xff,
        0xe2,
        size >> 8,
        size & 255,
        ...ascii.encode('ICC_PROFILE\x00'),
        1,
        1,
        ...profile,
        ...jpeg.skip(afterJfif),
      ]);
    }
    if (bytes.length > maxOutputBytes) _reject(EditorImageProblem.outputSize);
    return EditorPreparedImage(
      bytes,
      pixels.width,
      pixels.height,
      format: format,
    );
  }
}
