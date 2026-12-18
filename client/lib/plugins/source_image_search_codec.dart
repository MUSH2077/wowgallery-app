import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Host input ceilings. These are not a peak-memory or service-quota promise.
abstract final class ImageSearchPreparationLimits {
  static const encodedBytes = 32 * 1024 * 1024;
  static const pixels = 16 * 1024 * 1024;
  static const edge = 8192;
  static const jpegCoefficientBytes = 64 * 1024 * 1024;
}

class ImageSearchPreparationException implements Exception {
  const ImageSearchPreparationException(this.code);
  final String code;
}

class ImageSearchEncodedImage {
  const ImageSearchEncodedImage(
    this.bytes,
    this.mimeType,
    this.width,
    this.height,
  );
  final Uint8List bytes;
  final String mimeType;
  final int width, height;
}

Never _badImage() => throw const ImageSearchPreparationException('unsupported');
Never _largeImage() => throw const ImageSearchPreparationException('space');

void _dimensions(int width, int height) {
  if (width < 1 || height < 1) _badImage();
  if (width > ImageSearchPreparationLimits.edge ||
      height > ImageSearchPreparationLimits.edge ||
      width * height > ImageSearchPreparationLimits.pixels) {
    _largeImage();
  }
}

/// CPU-only entry point, run in a disposable isolate by the session owner.
/// Metadata is removed before decoding and fresh pixels are encoded afterwards.
ImageSearchEncodedImage prepareImageSearchBytes(
  Uint8List input,
  SourceImageSearchDescription limits,
) {
  if (input.length > ImageSearchPreparationLimits.encodedBytes) _largeImage();
  try {
    final prepared = _preflight(input);
    final decoder = switch (prepared.format) {
      img.ImageFormat.jpg => img.JpegDecoder(),
      img.ImageFormat.png => img.PngDecoder(),
      img.ImageFormat.webp => img.WebPDecoder(),
      img.ImageFormat.gif => img.GifDecoder(),
      img.ImageFormat.bmp => img.BmpDecoder(),
      _ => _badImage(),
    };
    final info = decoder.startDecode(prepared.bytes);
    if (info == null) _badImage();
    _dimensions(info.width, info.height);
    // image 4.10.1 reports zero frames for ordinary static WebP files.
    if (info.numFrames != 1 &&
        !(prepared.format == img.ImageFormat.webp && info.numFrames == 0)) {
      _badImage();
    }
    var image = decoder.decodeFrame(0);
    if (image == null || image.numFrames != 1) _badImage();
    _dimensions(image.width, image.height);
    if (prepared.orientation != 1) {
      image.exif.imageIfd.orientation = prepared.orientation;
      image = img.bakeOrientation(image);
    }
    final scale = math.min(
      1.0,
      math.min(limits.maxWidth / image.width, limits.maxHeight / image.height),
    );
    if (scale < 1) {
      image = img.copyResize(
        image,
        width: math.max(1, (image.width * scale).floor()),
        height: math.max(1, (image.height * scale).floor()),
        interpolation: img.Interpolation.average,
      );
    }
    // Conversion helpers preserve EXIF/ICC/text. Copy normalized pixel channels
    // into a new container instead, including for 16-bit and palette inputs.
    var clean = img.Image(
      width: image.width,
      height: image.height,
      numChannels: 4,
    );
    for (final pixel in image) {
      clean.setPixelRgba(
        pixel.x,
        pixel.y,
        (pixel.rNormalized * 255).round(),
        (pixel.gNormalized * 255).round(),
        (pixel.bNormalized * 255).round(),
        (pixel.aNormalized * 255).round(),
      );
    }
    for (var pass = 0; pass < 12; pass++) {
      var smallest = 1 << 62;
      if (limits.acceptedMimeTypes.contains('image/png')) {
        final png = img.encodePng(clean, singleFrame: true);
        if (png.length <= limits.maxBytes) {
          return ImageSearchEncodedImage(
            png,
            'image/png',
            clean.width,
            clean.height,
          );
        }
        smallest = png.length;
      }
      if (limits.acceptedMimeTypes.contains('image/jpeg')) {
        final opaque = img.Image(width: clean.width, height: clean.height);
        for (final pixel in clean) {
          final alpha = pixel.aNormalized;
          opaque.setPixelRgb(
            pixel.x,
            pixel.y,
            (pixel.r * alpha + 255 * (1 - alpha)).round(),
            (pixel.g * alpha + 255 * (1 - alpha)).round(),
            (pixel.b * alpha + 255 * (1 - alpha)).round(),
          );
        }
        for (final quality in const [92, 82]) {
          final jpg = img.encodeJpg(opaque, quality: quality);
          if (jpg.length <= limits.maxBytes) {
            return ImageSearchEncodedImage(
              jpg,
              'image/jpeg',
              clean.width,
              clean.height,
            );
          }
          smallest = math.min(smallest, jpg.length);
        }
      }
      if (clean.width == 1 && clean.height == 1) break;
      final ratio = math.min(.75, .9 * math.sqrt(limits.maxBytes / smallest));
      clean = img.copyResize(
        clean,
        width: math.max(1, (clean.width * ratio).floor()),
        height: math.max(1, (clean.height * ratio).floor()),
        interpolation: img.Interpolation.average,
      );
    }
    _largeImage();
  } on ImageSearchPreparationException {
    rethrow;
  } catch (_) {
    // Codec-specific RangeError/ImageException must not escape to the UI.
    _badImage();
  }
}

typedef _CheckedImage = ({
  Uint8List bytes,
  img.ImageFormat format,
  int orientation,
});

_CheckedImage _preflight(Uint8List input) {
  if (input.length < 12) _badImage();
  if (input[0] == 255 && input[1] == 216) return _jpeg(input);
  if (input.take(8).join(',') == '137,80,78,71,13,10,26,10') return _png(input);
  if (ascii.decode(input.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
      ascii.decode(input.sublist(8, 12), allowInvalid: true) == 'WEBP') {
    return _webp(input);
  }
  final prefix = ascii.decode(input.sublist(0, 6), allowInvalid: true);
  if (prefix == 'GIF87a' || prefix == 'GIF89a') return _gif(input);
  if (input[0] == 66 && input[1] == 77) return _bmp(input);
  _badImage();
}

_CheckedImage _png(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final output = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(bytes, 0, 8));
  final pixels = BytesBuilder(copy: false);
  var offset = 8, count = 0, expected = 0, orientation = 1;
  var header = false, ended = false;
  while (offset + 12 <= bytes.length) {
    if (++count > 4096) _badImage();
    final size = data.getUint32(offset);
    final end = offset + size + 12;
    if (end > bytes.length) _badImage();
    final type = ascii.decode(bytes.sublist(offset + 4, offset + 8));
    if (!header && type != 'IHDR') _badImage();
    if (const {'acTL', 'fcTL', 'fdAT'}.contains(type)) _badImage();
    if (type == 'IHDR') {
      if (header || size != 13) _badImage();
      header = true;
      final w = data.getUint32(offset + 8), h = data.getUint32(offset + 12);
      _dimensions(w, h);
      final bits = bytes[offset + 16], color = bytes[offset + 17];
      final channels = switch (color) {
        0 => 1,
        2 => 3,
        3 => 1,
        4 => 2,
        6 => 4,
        _ => 0,
      };
      if (channels == 0 ||
          !const [1, 2, 4, 8, 16].contains(bits) ||
          (color != 0 && color != 3 && bits < 8) ||
          (color == 3 && bits == 16) ||
          bytes[offset + 18] != 0 ||
          bytes[offset + 19] != 0 ||
          bytes[offset + 20] > 1) {
        _badImage();
      }
      int passSize(int x, int y, int dx, int dy) {
        if (w <= x || h <= y) return 0;
        final pw = (w - x + dx - 1) ~/ dx, ph = (h - y + dy - 1) ~/ dy;
        return (((pw * channels * bits + 7) ~/ 8) + 1) * ph;
      }

      expected = bytes[offset + 20] == 0
          ? passSize(0, 0, 1, 1)
          : passSize(0, 0, 8, 8) +
                passSize(4, 0, 8, 8) +
                passSize(0, 4, 4, 8) +
                passSize(2, 0, 4, 4) +
                passSize(0, 2, 2, 4) +
                passSize(1, 0, 2, 2) +
                passSize(0, 1, 1, 2);
    }
    if (type == 'PLTE' && (size == 0 || size > 768 || size % 3 != 0)) {
      _badImage();
    }
    if (type == 'tRNS' && size > 256) _badImage();
    if (type == 'IDAT') {
      pixels.add(Uint8List.sublistView(bytes, offset + 8, end - 4));
    }
    if (type == 'eXIf') {
      orientation =
          _exifOrientation(Uint8List.sublistView(bytes, offset + 8, end - 4)) ??
          orientation;
    }
    if (const {'IHDR', 'PLTE', 'tRNS', 'IDAT', 'IEND'}.contains(type)) {
      output.add(Uint8List.sublistView(bytes, offset, end));
    } else if ((bytes[offset + 4] & 32) == 0) {
      _badImage(); // Unknown critical chunk.
    }
    offset = end;
    if (type == 'IEND') {
      if (size != 0 || offset != bytes.length) _badImage();
      ended = true;
      break;
    }
    // All ancillary metadata, including compressed ICC/text, is discarded as
    // encoded bytes. The library never parses or decompresses those chunks.
  }
  if (!ended || pixels.isEmpty) _badImage();
  final sink = _InflatedPixelCount(expected);
  final inflater = ZLibDecoder().startChunkedConversion(sink);
  inflater.add(pixels.takeBytes());
  inflater.close();
  if (sink.count != expected) _badImage();
  return (
    bytes: output.takeBytes(),
    format: img.ImageFormat.png,
    orientation: orientation,
  );
}

class _InflatedPixelCount implements Sink<List<int>> {
  _InflatedPixelCount(this.maximum);
  final int maximum;
  int count = 0;
  @override
  void add(List<int> data) {
    count += data.length;
    if (count > maximum) _largeImage();
  }

  @override
  void close() {}
}

_CheckedImage _jpeg(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final output = BytesBuilder(copy: false)..add([255, 216]);
  var offset = 2, copied = 2, orientation = 1, markers = 0;
  var frame = false, ended = false, entropy = false;
  while (offset < bytes.length) {
    if (entropy && bytes[offset] != 255) {
      offset++;
      continue;
    }
    final start = offset;
    if (bytes[offset++] != 255) _badImage();
    while (offset < bytes.length && bytes[offset] == 255) {
      offset++;
    }
    if (offset >= bytes.length) _badImage();
    final marker = bytes[offset++];
    if (entropy && (marker == 0 || (marker >= 0xd0 && marker <= 0xd7))) {
      continue;
    }
    if (++markers > 8192) _badImage();
    if (marker == 0xd9) {
      ended = true;
      break;
    }
    if (marker == 0xd8 ||
        marker == 0 ||
        marker == 0xdc ||
        offset + 2 > bytes.length) {
      _badImage();
    }
    final length = data.getUint16(offset);
    final end = offset + length;
    if (length < 2 || end > bytes.length) _badImage();
    if (marker >= 0xc0 &&
        marker <= 0xcf &&
        !const {0xc4, 0xc8, 0xcc}.contains(marker)) {
      if (!const {0xc0, 0xc1, 0xc2}.contains(marker) || frame || length < 8) {
        _badImage();
      }
      frame = true;
      final h = data.getUint16(offset + 3), w = data.getUint16(offset + 5);
      _dimensions(w, h);
      final components = bytes[offset + 7];
      if (bytes[offset + 2] != 8 ||
          !const {1, 3}.contains(components) ||
          length != 8 + components * 3) {
        _badImage();
      }
      var maxH = 1, maxV = 1, blocks = 0;
      for (var i = 0; i < components; i++) {
        final sampling = bytes[offset + 9 + i * 3];
        final hs = sampling >> 4, vs = sampling & 15;
        if (hs < 1 || hs > 2 || vs < 1 || vs > 2) _badImage();
        maxH = math.max(maxH, hs);
        maxV = math.max(maxV, vs);
        blocks += hs * vs;
      }
      if (blocks > 6) _badImage();
      final coefficients =
          ((w + 8 * maxH - 1) ~/ (8 * maxH)) *
          ((h + 8 * maxV - 1) ~/ (8 * maxV)) *
          blocks *
          64 *
          4;
      if (coefficients > ImageSearchPreparationLimits.jpegCoefficientBytes) {
        _largeImage();
      }
    }
    if (marker == 0xe1) {
      orientation =
          _exifOrientation(Uint8List.sublistView(bytes, offset + 2, end)) ??
          orientation;
    }
    if ((marker >= 0xe0 &&
            marker <= 0xef &&
            marker != 0xe0 &&
            marker != 0xee) ||
        marker == 0xfe) {
      output.add(Uint8List.sublistView(bytes, copied, start));
      copied = end;
    } else if ((marker == 0xe0 || marker == 0xee) && length > 256) {
      _badImage();
    }
    if (marker == 0xda && !frame) _badImage();
    entropy = marker == 0xda;
    offset = end;
  }
  if (!frame || !ended) _badImage();
  output.add(Uint8List.sublistView(bytes, copied, offset));
  return (
    bytes: output.takeBytes(),
    format: img.ImageFormat.jpg,
    orientation: orientation,
  );
}

int? _exifOrientation(Uint8List bytes) {
  if (bytes.length < 8) return null;
  final startOffset = latin1.decode(bytes.sublist(0, 6)) == 'Exif\u0000\u0000'
      ? 6
      : 0;
  if (bytes.length - startOffset < 8) _badImage();
  final data = ByteData.sublistView(bytes, startOffset);
  if (!const {0x4949, 0x4d4d}.contains(data.getUint16(0))) return null;
  final endian = data.getUint16(0) == 0x4949 ? Endian.little : Endian.big;
  if (!const {0x4949, 0x4d4d}.contains(data.getUint16(0)) ||
      data.getUint16(2, endian) != 42) {
    _badImage();
  }
  final start = data.getUint32(4, endian);
  if (start + 2 > data.lengthInBytes) _badImage();
  final count = data.getUint16(start, endian);
  if (count > 128 || start + 2 + count * 12 > data.lengthInBytes) _badImage();
  for (var i = 0; i < count; i++) {
    final p = start + 2 + i * 12;
    if (data.getUint16(p, endian) == 0x0112 &&
        data.getUint16(p + 2, endian) == 3 &&
        data.getUint32(p + 4, endian) == 1) {
      final value = data.getUint16(p + 8, endian);
      return value >= 1 && value <= 8 ? value : null;
    }
  }
  return null;
}

_CheckedImage _webp(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  if (data.getUint32(4, Endian.little) + 8 != bytes.length) _badImage();
  final body = BytesBuilder(copy: false)..add(ascii.encode('WEBP'));
  var offset = 12, frames = 0, count = 0, orientation = 1;
  (int, int)? canvas, frame;
  while (offset + 8 <= bytes.length) {
    if (++count > 4096) _badImage();
    final type = ascii.decode(bytes.sublist(offset, offset + 4));
    final size = data.getUint32(offset + 4, Endian.little), p = offset + 8;
    final end = p + size + (size & 1);
    if (end > bytes.length) _badImage();
    if (const {'ANIM', 'ANMF'}.contains(type)) _badImage();
    if (type == 'VP8X') {
      if (size != 10 || canvas != null || (bytes[p] & 2) != 0) _badImage();
      int u24(int i) => bytes[i] | bytes[i + 1] << 8 | bytes[i + 2] << 16;
      canvas = (u24(p + 4) + 1, u24(p + 7) + 1);
      _dimensions(canvas.$1, canvas.$2);
      final clean = Uint8List.fromList(bytes.sublist(offset, end));
      clean[8] &= ~0x2c; // Drop ICC/EXIF/XMP presence flags with their chunks.
      body.add(clean);
    } else if (type == 'VP8 ' || type == 'VP8L') {
      if (++frames != 1) _badImage();
      if (type == 'VP8 ') {
        if (size < 10 ||
            bytes[p + 3] != 0x9d ||
            bytes[p + 4] != 1 ||
            bytes[p + 5] != 0x2a) {
          _badImage();
        }
        frame = (
          data.getUint16(p + 6, Endian.little) & 0x3fff,
          data.getUint16(p + 8, Endian.little) & 0x3fff,
        );
      } else {
        if (size < 5 || bytes[p] != 0x2f) _badImage();
        final bits = data.getUint32(p + 1, Endian.little);
        frame = ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
      }
      _dimensions(frame.$1, frame.$2);
      body.add(Uint8List.sublistView(bytes, offset, end));
    } else if (type == 'ALPH') {
      body.add(Uint8List.sublistView(bytes, offset, end));
    } else if (type == 'EXIF') {
      orientation =
          _exifOrientation(Uint8List.sublistView(bytes, p, p + size)) ??
          orientation;
    }
    offset = end;
  }
  if (offset != bytes.length ||
      frame == null ||
      (canvas != null && canvas != frame)) {
    _badImage();
  }
  final content = body.takeBytes();
  final header = ByteData(8)
    ..setUint32(0, 0x52494646)
    ..setUint32(4, content.length, Endian.little);
  return (
    bytes: Uint8List.fromList([...header.buffer.asUint8List(), ...content]),
    format: img.ImageFormat.webp,
    orientation: orientation,
  );
}

_CheckedImage _gif(Uint8List bytes) {
  if (bytes.length < 13) _badImage();
  final data = ByteData.sublistView(bytes);
  final w = data.getUint16(6, Endian.little),
      h = data.getUint16(8, Endian.little);
  _dimensions(w, h);
  var offset =
      13 + ((bytes[10] & 128) == 0 ? 0 : 3 * (1 << ((bytes[10] & 7) + 1)));
  var frames = 0, ended = false;
  void blocks() {
    while (offset < bytes.length) {
      final size = bytes[offset++];
      if (size == 0) return;
      offset += size;
    }
    _badImage();
  }

  while (offset < bytes.length) {
    final marker = bytes[offset++];
    if (marker == 0x3b) {
      ended = true;
      break;
    }
    if (marker == 0x21) {
      if (offset >= bytes.length) _badImage();
      if (bytes[offset++] == 0xff) {
        _badImage(); // Application/loop animation marker.
      }
      blocks();
    } else if (marker == 0x2c) {
      if (++frames != 1 || offset + 9 > bytes.length) _badImage();
      final x = data.getUint16(offset, Endian.little),
          y = data.getUint16(offset + 2, Endian.little);
      final fw = data.getUint16(offset + 4, Endian.little),
          fh = data.getUint16(offset + 6, Endian.little);
      _dimensions(fw, fh);
      if (x + fw > w || y + fh > h) _badImage();
      final flags = bytes[offset + 8];
      offset += 9 + ((flags & 128) == 0 ? 0 : 3 * (1 << ((flags & 7) + 1)));
      if (offset >= bytes.length || bytes[offset] < 2 || bytes[offset++] > 8) {
        _badImage();
      }
      blocks();
    } else {
      _badImage();
    }
  }
  if (!ended || frames != 1) _badImage();
  return (bytes: bytes, format: img.ImageFormat.gif, orientation: 1);
}

_CheckedImage _bmp(Uint8List bytes) {
  if (bytes.length < 54) _badImage();
  final data = ByteData.sublistView(bytes);
  final header = data.getUint32(14, Endian.little);
  if (!const {40, 56, 108, 124}.contains(header) ||
      14 + header > bytes.length) {
    _badImage();
  }
  final w = data.getInt32(18, Endian.little),
      h = data.getInt32(22, Endian.little).abs();
  _dimensions(w, h);
  final bits = data.getUint16(28, Endian.little),
      colors = data.getUint32(46, Endian.little);
  if (data.getUint16(26, Endian.little) != 1 ||
      !const {1, 4, 8, 16, 24, 32}.contains(bits) ||
      !const {0, 3}.contains(data.getUint32(30, Endian.little)) ||
      colors > (bits <= 8 ? 1 << bits : 0) ||
      data.getUint32(10, Endian.little) + ((w * bits + 31) ~/ 32) * 4 * h >
          bytes.length) {
    _badImage();
  }
  return (bytes: bytes, format: img.ImageFormat.bmp, orientation: 1);
}
