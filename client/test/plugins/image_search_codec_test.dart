import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_image_search_codec.dart';

SourceImageSearchDescription limits({
  List<String> mimes = const ['image/png'],
  int bytes = 1024 * 1024,
  int width = 1024,
  int height = 1024,
}) => SourceImageSearchDescription.fromJson({
  'acceptedMimeTypes': mimes,
  'maxBytes': bytes,
  'maxWidth': width,
  'maxHeight': height,
  'uploadTargets': [
    {'origin': 'https://synthetic.example', 'path': '/upload'},
  ],
});

Uint8List chunk(String type, List<int> data) {
  final body = [...ascii.encode(type), ...data];
  var crc = 0xffffffff;
  for (final byte in body) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc >>> 1) ^ ((crc & 1) == 1 ? 0xedb88320 : 0);
    }
  }
  final result = Uint8List(data.length + 12);
  final view = ByteData.sublistView(result);
  view.setUint32(0, data.length);
  result.setRange(4, 4 + body.length, body);
  view.setUint32(result.length - 4, crc ^ 0xffffffff);
  return result;
}

Uint8List beforeIdat(Uint8List png, Uint8List extra) =>
    Uint8List.fromList([...png.take(33), ...extra, ...png.skip(33)]);

img.Image quadrants() {
  final image = img.Image(width: 24, height: 16, numChannels: 4);
  for (final pixel in image) {
    final color = switch ((pixel.x >= 12, pixel.y >= 8)) {
      (false, false) => (240, 10, 10),
      (true, false) => (10, 240, 10),
      (false, true) => (10, 10, 240),
      (true, true) => (240, 240, 10),
    };
    pixel.setRgba(color.$1, color.$2, color.$3, 255);
  }
  return image;
}

String colorAt(img.Image image, double x, double y) {
  final p = image.getPixel(
    (image.width * x).floor(),
    (image.height * y).floor(),
  );
  if (p.r > 150 && p.g > 150) return 'Y';
  if (p.r > p.g && p.r > p.b) return 'R';
  if (p.g > p.b) return 'G';
  return 'B';
}

Uint8List orientationTiff(int orientation) {
  final data = ByteData(26)
    ..setUint16(0, 0x4949)
    ..setUint16(2, 42, Endian.little)
    ..setUint32(4, 8, Endian.little)
    ..setUint16(8, 1, Endian.little)
    ..setUint16(10, 0x0112, Endian.little)
    ..setUint16(12, 3, Endian.little)
    ..setUint32(14, 1, Endian.little)
    ..setUint16(18, orientation, Endian.little);
  return data.buffer.asUint8List();
}

Uint8List webpChunk(String type, List<int> data) {
  final result = Uint8List(8 + data.length + (data.length & 1));
  result.setRange(0, 4, ascii.encode(type));
  ByteData.sublistView(result).setUint32(4, data.length, Endian.little);
  result.setRange(8, 8 + data.length, data);
  return result;
}

Matcher failure(String code) =>
    isA<ImageSearchPreparationException>().having((e) => e.code, 'code', code);

void main() {
  test('JPEG XMP after EXIF does not reset the resolved orientation', () {
    final image = quadrants()..exif.imageIfd.orientation = 6;
    final jpeg = img.encodeJpg(image);
    final payload = ascii.encode(
      'http://ns.adobe.com/xap/1.0/\u0000synthetic-private-xmp',
    );
    final segment = ByteData(4)
      ..setUint16(0, 0xffe1)
      ..setUint16(2, payload.length + 2);
    var start = 2;
    while (jpeg[start + 1] != 0xda) {
      start += 2 + ByteData.sublistView(jpeg).getUint16(start + 2);
    }
    final input = Uint8List.fromList([
      ...jpeg.take(start),
      ...segment.buffer.asUint8List(),
      ...payload,
      ...jpeg.skip(start),
    ]);
    final result = prepareImageSearchBytes(input, limits());
    expect((result.width, result.height), (16, 24));
    expect(colorAt(img.decodePng(result.bytes)!, .25, .25), 'B');
    expect(
      latin1.decode(result.bytes),
      isNot(contains('synthetic-private-xmp')),
    );
  });

  for (var orientation = 1; orientation <= 8; orientation++) {
    test(
      'JPEG orientation $orientation becomes clean correctly oriented PNG',
      () {
        final source = quadrants();
        source.exif.imageIfd.orientation = orientation;
        source.exif.imageIfd[0x010e] = img.IfdValueAscii(
          'synthetic-private-location',
        );
        source.exif.gpsIfd.setGpsLocation(latitude: 12.34, longitude: 56.78);
        final encoded = prepareImageSearchBytes(
          img.encodeJpg(source),
          limits(),
        );
        final result = img.decodePng(encoded.bytes)!;
        expect(encoded.mimeType, 'image/png');
        expect((
          encoded.width,
          encoded.height,
        ), orientation <= 4 ? (24, 16) : (16, 24));
        expect(
          [
            colorAt(result, .25, .25),
            colorAt(result, .75, .25),
            colorAt(result, .25, .75),
            colorAt(result, .75, .75),
          ].join(),
          const [
            'RGBY',
            'GRYB',
            'YBGR',
            'BYRG',
            'RBGY',
            'BRYG',
            'YGBR',
            'GYRB',
          ][orientation - 1],
        );
        expect(result.exif.isEmpty, isTrue);
        expect(result.textData, anyOf(isNull, isEmpty));
        expect(result.iccProfile, isNull);
        expect(
          latin1.decode(encoded.bytes),
          isNot(contains('synthetic-private')),
        );
      },
    );
  }

  test(
    'PNG text and compressed ancillary expansion never reach the decoder',
    () {
      final source = quadrants()
        ..textData = {'secret': 'synthetic-private-text'};
      final png = img.encodePng(source);
      final expanded = List<int>.filled(2 * 1024 * 1024, 65);
      final input = beforeIdat(
        png,
        chunk('zTXt', [115, 0, 0, ...zlib.encode(expanded)]),
      );
      final result = prepareImageSearchBytes(input, limits());
      expect(img.decodePng(result.bytes)!.textData, anyOf(isNull, isEmpty));
      expect(result.bytes.length, lessThan(1024));
      expect(latin1.decode(result.bytes), isNot(contains('synthetic-private')));
    },
  );

  test(
    'PNG pixel expansion beyond declared scanlines is rejected before decode',
    () {
      final png = img.encodePng(img.Image(width: 1, height: 1));
      final input = Uint8List.fromList([
        ...png.take(33),
        ...chunk('IDAT', zlib.encode(List<int>.filled(2 * 1024 * 1024, 0))),
        ...chunk('IEND', []),
      ]);
      expect(
        () => prepareImageSearchBytes(input, limits()),
        throwsA(failure('space')),
      );
    },
  );

  test('single-frame APNG animation marker is rejected', () {
    final png = img.encodePng(quadrants());
    final control = ByteData(8)..setUint32(0, 1);
    final input = beforeIdat(png, chunk('acTL', control.buffer.asUint8List()));
    expect(
      () => prepareImageSearchBytes(input, limits()),
      throwsA(failure('unsupported')),
    );
  });

  test('PNG eXIf orientation is applied without copying the TIFF metadata', () {
    final png = beforeIdat(
      img.encodePng(quadrants()),
      chunk('eXIf', orientationTiff(6)),
    );
    final result = prepareImageSearchBytes(png, limits());
    expect((result.width, result.height), (16, 24));
    final decoded = img.decodePng(result.bytes)!;
    expect(colorAt(decoded, .25, .25), 'B');
    expect(decoded.exif.isEmpty, isTrue);
  });

  test('static WebP zero frame count is accepted', () {
    final input = base64Decode(
      'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA',
    );
    expect(img.WebPDecoder().startDecode(input)!.numFrames, 0);
    final result = prepareImageSearchBytes(input, limits());
    expect((result.width, result.height), (1, 1));
    expect(img.decodePng(result.bytes), isNotNull);
  });

  test('WebP animation flags reject even one frame; metadata is removed', () {
    final original = base64Decode(
      'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA',
    );
    Uint8List extended(int flags) {
      final header = Uint8List(10)..[0] = flags;
      final body = [
        ...ascii.encode('WEBP'),
        ...webpChunk('VP8X', header),
        ...original.skip(12),
        ...webpChunk('EXIF', orientationTiff(6)),
        ...webpChunk('XMP ', ascii.encode('synthetic-private-xmp')),
      ];
      final riff = ByteData(8)
        ..setUint32(0, 0x52494646)
        ..setUint32(4, body.length, Endian.little);
      return Uint8List.fromList([...riff.buffer.asUint8List(), ...body]);
    }

    expect(
      () => prepareImageSearchBytes(extended(2), limits()),
      throwsA(failure('unsupported')),
    );
    final image = prepareImageSearchBytes(extended(0x0c), limits());
    expect(img.decodePng(image.bytes)!.exif.isEmpty, isTrue);
    expect(
      latin1.decode(image.bytes),
      isNot(contains('synthetic-private-xmp')),
    );
  });

  test(
    'static GIF and uncompressed BMP decode through the same metadata-free output',
    () {
      final gif = base64Decode(
        'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
      );
      expect(prepareImageSearchBytes(gif, limits()).mimeType, 'image/png');
      final bmp = prepareImageSearchBytes(img.encodeBmp(quadrants()), limits());
      expect((bmp.width, bmp.height), (24, 16));
      expect(img.decodePng(bmp.bytes)!.exif.isEmpty, isTrue);
    },
  );

  test('multi-frame GIF is rejected without selecting a frame', () {
    final image = quadrants()..addFrame(quadrants());
    expect(
      () => prepareImageSearchBytes(img.encodeGif(image), limits()),
      throwsA(failure('unsupported')),
    );
  });

  test('dimensions fit service limits without upscaling', () {
    final input = img.encodePng(img.Image(width: 84, height: 42));
    final small = prepareImageSearchBytes(input, limits(width: 20, height: 20));
    expect((small.width, small.height), (20, 10));
    final large = prepareImageSearchBytes(input, limits());
    expect((large.width, large.height), (84, 42));
  });

  test(
    'PNG preserves alpha and JPEG-only output uses an explicit white background',
    () {
      final image = img.Image(width: 8, height: 8, numChannels: 4);
      final input = img.encodePng(image);
      final png = prepareImageSearchBytes(input, limits());
      expect(img.decodePng(png.bytes)!.getPixel(0, 0).a, 0);
      final jpg = prepareImageSearchBytes(input, limits(mimes: ['image/jpeg']));
      expect(jpg.mimeType, 'image/jpeg');
      expect(jpg.bytes.take(2), [255, 216]);
      final p = img.decodeJpg(jpg.bytes)!.getPixel(3, 3);
      expect([p.r, p.g, p.b], everyElement(greaterThan(245)));
    },
  );

  test('actual encoded bytes satisfy the service cap or fail explicitly', () {
    final image = img.Image(width: 96, height: 64);
    var state = 17;
    for (final pixel in image) {
      state = (state * 1103515245 + 12345) & 0x7fffffff;
      pixel.setRgb(state & 255, (state >> 8) & 255, (state >> 16) & 255);
    }
    final input = img.encodePng(image);
    final result = prepareImageSearchBytes(input, limits(bytes: 1024));
    expect(result.bytes.length, lessThanOrEqualTo(1024));
    expect(result.width, lessThan(96));
    expect(
      () => prepareImageSearchBytes(input, limits(bytes: 1)),
      throwsA(failure('space')),
    );
  });

  test(
    'huge JPEG frame and excessive sampling are blocked before library header parsing',
    () {
      final jpeg = img.encodeJpg(quadrants());
      final sof = jpeg.indexOf(0xc0, 2);
      expect(jpeg[sof - 1], 0xff);
      final huge = Uint8List.fromList(jpeg);
      ByteData.sublistView(huge)
        ..setUint16(sof + 4, 8192)
        ..setUint16(sof + 6, 8192);
      expect(
        () => prepareImageSearchBytes(huge, limits()),
        throwsA(failure('space')),
      );
      final sampled = Uint8List.fromList(jpeg)..[sof + 10] = 0xff;
      expect(
        () => prepareImageSearchBytes(sampled, limits()),
        throwsA(failure('unsupported')),
      );
    },
  );

  test(
    'short and malformed images produce controlled unsupported failures',
    () {
      for (final input in [
        <int>[],
        [255],
        [255, 216, 255],
        [137, 80, 78, 71],
        List<int>.filled(16, 0),
      ]) {
        expect(
          () => prepareImageSearchBytes(Uint8List.fromList(input), limits()),
          throwsA(failure('unsupported')),
        );
      }
    },
  );
}
