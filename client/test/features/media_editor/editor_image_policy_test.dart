import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:wowgallery/features/media_editor/editor_image_policy.dart';
import 'package:wowgallery/features/media_editor/editor_image_codec.dart';
import 'package:wowgallery/features/media_editor/editor_srgb_profile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'preparing a PNG retains alpha, dimensions and transparent margins',
    () async {
      final source = image.Image(width: 4, height: 3, numChannels: 4);
      source.setPixelRgba(1, 1, 240, 30, 10, 128);
      source.setPixelRgba(2, 1, 10, 240, 30, 255);
      final encoded = Uint8List.fromList(image.encodePng(source));
      final before = Uint8List.fromList(encoded);

      final prepared = await EditorImageCodec.prepare(encoded);
      final pixels = image.decodePng(prepared.bytes)!;

      expect((prepared.width, prepared.height), (4, 3));
      expect((pixels.width, pixels.height), (4, 3));
      expect(pixels.getPixel(0, 0).a, 0);
      expect(pixels.getPixel(3, 2).a, 0);
      final center = pixels.getPixel(1, 1);
      // Native RGBA8 decoding premultiplies then unpremultiplies translucent
      // channels. One quantization step is permitted; premultiplied output is not.
      expect(center.r, closeTo(240, 1));
      expect([center.g, center.b, center.a], [30, 10, 128]);
      final opaque = pixels.getPixel(2, 1);
      expect([opaque.r, opaque.g, opaque.b, opaque.a], [10, 240, 30, 255]);
      expect(encoded, before);
    },
  );

  test(
    'EXIF direction becomes pixels and private metadata is discarded',
    () async {
      final source = image.Image(width: 40, height: 20, numChannels: 3);
      image.fill(source, color: image.ColorRgb8(240, 20, 10));
      image.fillRect(
        source,
        x1: 20,
        y1: 0,
        x2: 39,
        y2: 19,
        color: image.ColorRgb8(10, 20, 240),
      );
      source.exif.imageIfd.orientation = 6;
      source.exif.gpsIfd.gpsLatitudeRef = 'N';
      final input = Uint8List.fromList(image.encodeJpg(source, quality: 100));

      final prepared = await EditorImageCodec.prepare(input);
      final pixels = image.decodePng(prepared.bytes)!;

      expect((pixels.width, pixels.height), (20, 40));
      expect(pixels.getPixel(10, 5).r, greaterThan(200));
      expect(pixels.getPixel(10, 35).b, greaterThan(200));
      expect(pixels.exif.isEmpty, isTrue);
      expect(pixels.iccProfile?.decompressed(), EditorSrgbProfile.bytes);
      expect(String.fromCharCodes(prepared.bytes), isNot(contains('eXIf')));
    },
  );

  test('malformed ICC images are refused before conversion', () async {
    final plain = image.encodeJpg(image.Image(width: 4, height: 3));
    final profile = ascii.encode('ICC_PROFILE\x00\x01\x01unsupported-profile');
    final length = profile.length + 2;
    final input = Uint8List.fromList([
      0xff,
      0xd8,
      0xff,
      0xe2,
      length >> 8,
      length & 255,
      ...profile,
      ...plain.skip(2),
    ]);
    await expectLater(
      EditorImageCodec.prepare(input),
      throwsA(
        isA<EditorImageException>().having(
          (error) => error.problem,
          'reason',
          EditorImageProblem.colorProfile,
        ),
      ),
    );
  });

  test('JPEG output explicitly flattens transparency on white', () async {
    final source = image.Image(width: 32, height: 32, numChannels: 4);
    for (var y = 4; y <= 27; y++) {
      for (var x = 4; x <= 27; x++) {
        source.setPixelRgba(x, y, 255, 0, 0, 128);
      }
    }
    final rendered = Uint8List.fromList(image.encodePng(source));

    final result = await EditorImageCodec.finish(
      rendered,
      EditorOutputFormat.jpeg,
    );
    final pixels = image.decodeJpg(result.bytes)!;

    expect(result.format.mimeType, 'image/jpeg');
    expect(result.format.extension, 'jpg');
    expect((pixels.width, pixels.height), (32, 32));
    final center = pixels.getPixel(16, 16);
    expect(center.r, greaterThan(245));
    expect(center.g, inInclusiveRange(120, 135));
    expect(center.b, inInclusiveRange(120, 135));
    final corner = pixels.getPixel(0, 0);
    expect([corner.r, corner.g, corner.b], everyElement(greaterThan(245)));
    expect(pixels.exif.isEmpty, isTrue);
    // image 4.10.1's reader retains the standard ICC APP2 sequence/count bytes.
    expect(
      pixels.iccProfile?.decompressed().sublist(2),
      EditorSrgbProfile.bytes,
    );
  });

  test('pixel limits are checked on the header before decoding', () {
    final bytes = Uint8List.fromList(
      image.encodePng(image.Image(width: 2, height: 2)),
    );
    final header = ByteData.sublistView(bytes);
    header.setUint32(16, 100000);
    header.setUint32(20, 100000);
    expect(
      () => EditorImagePolicy.inspect(bytes),
      throwsA(
        isA<EditorImageException>().having(
          (e) => e.problem,
          'reason',
          EditorImageProblem.inputPixels,
        ),
      ),
    );
  });

  test(
    'a large header requests explicit resizing without allocating pixels',
    () async {
      final bytes = Uint8List.fromList(
        image.encodePng(image.Image(width: 2, height: 2)),
      );
      ByteData.sublistView(bytes)
        ..setUint32(16, 4096)
        ..setUint32(20, 3072);
      expect(EditorImagePolicy.inspect(bytes).needsResize, isTrue);
      await expectLater(
        EditorImageCodec.prepare(bytes),
        throwsA(
          isA<EditorImageException>().having(
            (e) => e.problem,
            'reason',
            EditorImageProblem.resizeRequired,
          ),
        ),
      );
      await expectLater(
        EditorImageCodec.finish(bytes, EditorOutputFormat.png),
        throwsA(
          isA<EditorImageException>().having(
            (e) => e.problem,
            'reason',
            EditorImageProblem.outputSize,
          ),
        ),
      );
    },
  );

  test('animation, HDR precision and incomplete PNG are not reinterpreted', () {
    final bytes = Uint8List.fromList(
      image.encodePng(image.Image(width: 2, height: 2)),
    );
    expect(
      () =>
          EditorImagePolicy.inspect(Uint8List.fromList(ascii.encode('GIF89a'))),
      throwsA(
        isA<EditorImageException>().having(
          (e) => e.problem,
          'reason',
          EditorImageProblem.animated,
        ),
      ),
    );
    final hdr = Uint8List.fromList(bytes)..[24] = 16;
    expect(
      () => EditorImagePolicy.inspect(hdr),
      throwsA(
        isA<EditorImageException>().having(
          (e) => e.problem,
          'reason',
          EditorImageProblem.precision,
        ),
      ),
    );
    expect(
      () => EditorImagePolicy.inspect(
        Uint8List.sublistView(bytes, 0, bytes.length - 5),
      ),
      throwsA(
        isA<EditorImageException>().having(
          (e) => e.problem,
          'reason',
          EditorImageProblem.invalid,
        ),
      ),
    );
  });

  test(
    'indexed PNG expands palette colors and transparency to RGBA8',
    () async {
      final palette = image.PaletteUint8(4, 4)
        ..setRgba(0, 0, 0, 0, 0)
        ..setRgba(1, 255, 0, 0, 255)
        ..setRgba(2, 0, 255, 0, 128)
        ..setRgba(3, 0, 0, 255, 255);
      final source = image.Image(
        width: 4,
        height: 1,
        palette: palette,
        format: image.Format.uint2,
        numChannels: 4,
        withPalette: true,
      );
      for (var x = 0; x < 4; x++) {
        source.setPixelIndex(x, 0, x);
      }
      final result = await EditorImageCodec.prepare(
        Uint8List.fromList(image.encodePng(source)),
      );
      final pixels = image.decodePng(result.bytes)!;
      expect(pixels.hasPalette, isFalse);
      expect(pixels.getPixel(0, 0).a, 0);
      expect(pixels.getPixel(1, 0).r, 255);
      expect(pixels.getPixel(1, 0).a, 255);
      expect(pixels.getPixel(2, 0).g, 255);
      expect(pixels.getPixel(2, 0).a, 128);
      expect(pixels.getPixel(3, 0).b, 255);
    },
  );

  for (final depth in [1, 2, 4]) {
    test('$depth-bit grayscale PNG expands packed samples to RGBA8', () async {
      final max = (1 << depth) - 1;
      final source = image.Image(
        width: max + 1,
        height: 1,
        numChannels: 1,
        format: switch (depth) {
          1 => image.Format.uint1,
          2 => image.Format.uint2,
          _ => image.Format.uint4,
        },
      );
      for (var x = 0; x <= max; x++) {
        source.setPixelR(x, 0, x);
      }
      final result = await EditorImageCodec.prepare(
        Uint8List.fromList(image.encodePng(source)),
      );
      final pixels = image.decodePng(result.bytes)!;
      expect(
        (pixels.width, pixels.height, pixels.numChannels),
        (max + 1, 1, 4),
      );
      for (var x = 0; x <= max; x++) {
        final pixel = pixels.getPixel(x, 0);
        final expected = (x * 255 / max).round();
        expect(
          [pixel.r, pixel.g, pixel.b, pixel.a],
          [expected, expected, expected, 255],
        );
      }
    });
  }

  const orientations = <int, List<int>>{
    1: [0, 1, 2, 3],
    2: [1, 0, 3, 2],
    3: [3, 2, 1, 0],
    4: [2, 3, 0, 1],
    5: [0, 2, 1, 3],
    6: [2, 0, 3, 1],
    7: [3, 1, 2, 0],
    8: [1, 3, 0, 2],
  };
  for (final entry in orientations.entries) {
    test(
      'EXIF ${entry.key} bakes rotation/mirror into the expected corners',
      () async {
        const colors = [
          [240, 10, 10],
          [10, 240, 10],
          [10, 10, 240],
          [240, 240, 10],
        ];
        final source = image.Image(width: 80, height: 40, numChannels: 3);
        for (var y = 0; y < 40; y++) {
          for (var x = 0; x < 80; x++) {
            final color = colors[(y < 20 ? 0 : 2) + (x < 40 ? 0 : 1)];
            source.setPixelRgb(x, y, color[0], color[1], color[2]);
          }
        }
        source.exif.imageIfd.orientation = entry.key;
        source.exif.gpsIfd.gpsLatitudeRef = 'N';
        final result = await EditorImageCodec.prepare(
          Uint8List.fromList(image.encodeJpg(source, quality: 100)),
        );
        final pixels = image.decodePng(result.bytes)!;
        expect((
          pixels.width,
          pixels.height,
        ), entry.key >= 5 ? (40, 80) : (80, 40));
        final positions = [(1, 1), (3, 1), (1, 3), (3, 3)];
        for (var i = 0; i < 4; i++) {
          final corner = pixels.getPixel(
            pixels.width * positions[i].$1 ~/ 4,
            pixels.height * positions[i].$2 ~/ 4,
          );
          final color = colors[entry.value[i]];
          expect(corner.r, closeTo(color[0], 4));
          expect(corner.g, closeTo(color[1], 4));
          expect(corner.b, closeTo(color[2], 4));
        }
        expect(pixels.exif.isEmpty, isTrue);
      },
    );
  }
}
