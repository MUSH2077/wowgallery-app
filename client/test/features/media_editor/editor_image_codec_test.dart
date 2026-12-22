import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:wowgallery/features/media_editor/editor_image_codec.dart';
import 'package:wowgallery/features/media_editor/editor_image_policy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('still AVIF header describes its primary image and bit depth', () {
    final input = _stillAvif();
    final info = EditorImagePolicy.inspect(input);
    expect((info.width, info.height), (24, 16));
    final cropped = EditorImagePolicy.inspect(_stillAvif(cleanAperture: true));
    expect(cropped.matchesDecoderSize(23, 15), isTrue);
    expect(cropped.matchesDecoderSize(15, 23), isTrue);
    expect(cropped.matchesDecoderSize(22, 15), isFalse);
    expect(
      () => EditorImagePolicy.inspect(_stillAvif(highBitDepth: true)),
      throwsA(
        isA<EditorImageException>().having(
          (error) => error.problem,
          'problem',
          EditorImageProblem.precision,
        ),
      ),
    );
  });

  test('static lossless WebP opens with its canvas and transparency', () async {
    final result = await EditorImageCodec.prepare(
      base64Decode(
        'UklGRiQAAABXRUJQVlA4TBgAAAAvBMAAEA8wKMM9RvMf8CCQtMXb/oj+Bwc=',
      ),
    );
    expect((result.width, result.height), (5, 4));
    final pixels = image.decodePng(result.bytes)!;
    final mark = pixels.getPixel(2, 1);
    expect((mark.r, mark.g, mark.b, mark.a), (220, 40, 70, 255));
    expect(pixels.getPixel(0, 0).a, 0);
  });

  test('animated WebP is not flattened to its first frame', () async {
    final bytes = base64Decode(
      'UklGRooAAABXRUJQVlA4WAoAAAASAAAABAAAAwAAQU5JTQYAAAAAAAAAAABBTk1G'
      'LAAAAAEAAAAAAAAAAAEAAGQAAAJWUDhMEwAAAC8AQAAQDzAowz1G8x/wmICI/ocA'
      'QU5NRioAAAAAAAAAAAAEAAADAABkAAAAVlA4TBEAAAAvBMAAAAdQnlJUuv+BiOh/AAA=',
    );
    await expectLater(
      EditorImageCodec.prepare(bytes),
      throwsA(
        isA<EditorImageException>().having(
          (error) => error.problem,
          'problem',
          EditorImageProblem.animated,
        ),
      ),
    );
  });

  test('Ultra HDR JPEG is identified before decoding the SDR base', () async {
    final base = image.encodeJpg(image.Image(width: 8, height: 4));
    final auxiliary = image.encodeJpg(image.Image(width: 2, height: 1));
    final xmp = ascii.encode(
      'http://ns.adobe.com/xap/1.0/\x00'
      '<rdf:Description xmlns:hdrgm="http://ns.adobe.com/hdr-gain-map/1.0/" '
      'hdrgm:Version="1.0"/>',
    );
    final size = xmp.length + 2;
    final bytes = Uint8List.fromList([
      0xff,
      0xd8,
      0xff,
      0xe1,
      size >> 8,
      size & 0xff,
      ...xmp,
      ...base.skip(2),
      ...auxiliary,
    ]);
    expect(EditorImagePolicy.inspect(bytes).isUltraHdrJpeg, isTrue);
    await expectLater(
      EditorImageCodec.prepare(bytes),
      throwsA(
        isA<EditorImageException>().having(
          (error) => error.problem,
          'problem',
          EditorImageProblem.precision,
        ),
      ),
    );
    expect(EditorImagePolicy.ultraHdrSdrBase(bytes), base);
    final input = await EditorImageCodec.prepare(bytes, allowUltraHdrSdr: true);
    expect((input.width, input.height), (8, 4));
    expect(EditorImagePolicy.inspect(input.bytes).isUltraHdrJpeg, isFalse);
  });

  test('explicit smaller input uses native pixels without upscaling', () async {
    final source = image.Image(width: 8, height: 4, numChannels: 4);
    for (final pixel in source) {
      pixel.setRgba(240, 30, 10, 128);
    }
    final result = await EditorImageCodec.prepare(
      Uint8List.fromList(image.encodePng(source)),
      longestEdge: 4,
    );
    expect((result.width, result.height), (4, 2));
    final pixels = image.decodePng(result.bytes)!;
    final center = pixels.getPixel(2, 1);
    expect(center.r, inInclusiveRange(238, 242));
    expect(center.g, inInclusiveRange(28, 32));
    expect(center.b, inInclusiveRange(8, 12));
    expect(center.a, 128);

    final originalSize = await EditorImageCodec.prepare(
      Uint8List.fromList(image.encodePng(source)),
      longestEdge: 2048,
    );
    expect((originalSize.width, originalSize.height), (8, 4));
  });
}

Uint8List _stillAvif({bool highBitDepth = false, bool cleanAperture = false}) {
  List<int> box(String type, List<int> data) => [
    0,
    0,
    0,
    data.length + 8,
    ...ascii.encode(type),
    ...data,
  ];
  final properties = box('ipco', [
    ...box('ispe', [0, 0, 0, 0, 0, 0, 0, 24, 0, 0, 0, 16]),
    ...box('av1C', [0x81, 0, if (highBitDepth) 0x4c else 0x0c, 0]),
    if (cleanAperture)
      ...box('clap', [
        0,
        0,
        0,
        23,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        15,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
      ]),
  ]);
  return Uint8List.fromList([
    ...box('ftyp', [
      ...ascii.encode('avif'),
      0,
      0,
      0,
      0,
      ...ascii.encode('mif1'),
    ]),
    ...box('meta', [
      0,
      0,
      0,
      0,
      ...box('pitm', [0, 0, 0, 0, 0, 1]),
      ...box('iprp', [
        ...properties,
        ...box('ipma', [
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
          1,
          cleanAperture ? 3 : 2,
          1,
          2,
          if (cleanAperture) 3,
        ]),
      ]),
    ]),
  ]);
}
