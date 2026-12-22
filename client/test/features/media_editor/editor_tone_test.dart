import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:wowgallery/features/media_editor/editor_tone.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'the strongest tonal adjustments preserve the order of a gray ramp',
    () async {
      final source = image.Image(width: 256, height: 1);
      for (var level = 0; level < 256; level++) {
        source.setPixelRgb(level, 0, level, level, level);
      }
      final pixels = Uint8List.fromList(image.encodePng(source));
      for (final tone in const [
        (highlights: -1.0, shadows: 1.0),
        (highlights: 1.0, shadows: -1.0),
      ]) {
        final result = image.decodePng(
          await EditorToneRenderer.apply(pixels, tone),
        )!;
        for (var level = 1; level < 256; level++) {
          expect(
            result.getPixel(level, 0).r,
            greaterThanOrEqualTo(result.getPixel(level - 1, 0).r),
          );
        }
        expect(result.getPixel(0, 0).r, 0);
        expect(result.getPixel(255, 0).r, 255);
      }
    },
  );

  test(
    'tone highlights and shadows target different regions and retain alpha',
    () async {
      final source = image.Image(width: 4, height: 1, numChannels: 4)
        ..setPixelRgba(0, 0, 30, 30, 30, 255)
        ..setPixelRgba(1, 0, 128, 128, 128, 255)
        ..setPixelRgba(2, 0, 220, 220, 220, 255)
        ..setPixelRgba(3, 0, 40, 40, 40, 0);
      final png = Uint8List.fromList(image.encodePng(source));
      final highlights = image.decodePng(
        await EditorToneRenderer.apply(png, (highlights: -1, shadows: 0)),
      )!;
      final shadows = image.decodePng(
        await EditorToneRenderer.apply(png, (highlights: 0, shadows: 1)),
      )!;
      expect(highlights.getPixel(0, 0).r, 30);
      expect(highlights.getPixel(1, 0).r, 128);
      expect(highlights.getPixel(2, 0).r, lessThan(220));
      expect(shadows.getPixel(0, 0).r, greaterThan(30));
      expect(shadows.getPixel(1, 0).r, 128);
      expect(shadows.getPixel(2, 0).r, 220);
      expect(highlights.getPixel(3, 0).a, 0);
      expect(shadows.getPixel(3, 0).a, 0);
    },
  );
}
