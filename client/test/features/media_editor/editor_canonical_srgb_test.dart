import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:wowgallery/features/media_editor/editor_image_policy.dart';
import 'package:wowgallery/features/media_editor/editor_image_codec.dart';
import 'package:wowgallery/features/media_editor/editor_srgb_profile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final format in EditorOutputFormat.values) {
    test('recognizes validated canonical ${format.name} output', () {
      final output = EditorImagePolicy.encodeRgba(
        Uint8List.fromList([0, 96, 254, 255]),
        1,
        1,
        format: format,
      );
      expect(
        EditorImagePolicy.inspect(output.bytes).hasCanonicalSrgbProfile,
        isTrue,
      );
    });
  }

  test('untagged PNG still uses the established normalization path', () {
    final pixels = image.Image(width: 1, height: 1, numChannels: 4);
    expect(
      EditorImagePolicy.inspect(
        Uint8List.fromList(image.encodePng(pixels)),
      ).hasCanonicalSrgbProfile,
      isFalse,
    );
  });

  test('a different valid RGB ICC profile is not trusted as canonical', () {
    final profile = EditorSrgbProfile.bytes;
    profile[48] ^= 1; // Manufacturer identity, not its RGB transfer function.
    final pixels = image.Image(width: 1, height: 1, numChannels: 4)
      ..iccProfile = image.IccProfile(
        'different-rgb-profile',
        image.IccProfileCompression.none,
        profile,
      );
    expect(
      EditorImagePolicy.inspect(
        Uint8List.fromList(image.encodePng(pixels)),
      ).hasCanonicalSrgbProfile,
      isFalse,
    );
  });

  for (final name in ['scRGB-v2.png', 'scRGB-v2.jpg']) {
    test('$name retains its necessary native color conversion', () {
      expect(
        EditorImagePolicy.inspect(
          File('test/fixtures/icc/$name').readAsBytesSync(),
        ).hasCanonicalSrgbProfile,
        isFalse,
      );
    });
  }

  test(
    'canonical JPEG still applies EXIF orientation and strips GPS',
    () async {
      final source = image.Image(width: 40, height: 20, numChannels: 4);
      image.fill(source, color: image.ColorRgba8(240, 20, 10, 255));
      image.fillRect(
        source,
        x1: 20,
        y1: 0,
        x2: 39,
        y2: 19,
        color: image.ColorRgba8(10, 20, 240, 255),
      );
      source.exif.imageIfd.orientation = 6;
      source.exif.gpsIfd.gpsLatitudeRef = 'N';
      final withExif = image.encodeJpg(source, quality: 95);
      List<int>? exif;
      for (var offset = 2; offset + 4 <= withExif.length;) {
        final marker = withExif[offset + 1];
        if (marker == 0xda || marker == 0xd9) break;
        final size = (withExif[offset + 2] << 8) | withExif[offset + 3];
        if (marker == 0xe1) {
          exif = withExif.sublist(offset, offset + size + 2);
          break;
        }
        offset += size + 2;
      }
      expect(exif, isNotNull);
      final canonical = EditorImagePolicy.encodeRgba(
        source.getBytes(order: image.ChannelOrder.rgba),
        40,
        20,
        format: EditorOutputFormat.jpeg,
      ).bytes;
      final app0End = 4 + ((canonical[4] << 8) | canonical[5]);
      final input = Uint8List.fromList([
        ...canonical.sublist(0, app0End),
        ...exif!,
        ...canonical.sublist(app0End),
      ]);
      expect(EditorImagePolicy.inspect(input).hasCanonicalSrgbProfile, isTrue);
      final output = await EditorImageCodec.prepare(input);
      final pixels = image.decodePng(output.bytes)!;
      expect((output.width, output.height), (20, 40));
      expect(pixels.getPixel(10, 5).r, greaterThan(200));
      expect(pixels.getPixel(10, 35).b, greaterThan(200));
      expect(pixels.exif.isEmpty, isTrue);
      expect(pixels.iccProfile!.decompressed(), EditorSrgbProfile.bytes);
    },
  );
}
