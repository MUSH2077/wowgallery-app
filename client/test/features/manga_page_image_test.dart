import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/manga_page_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('display geometry is part of the cache key', () {
    expect(MangaPageImage(File('page'), 2), MangaPageImage(File('page'), 2));
    expect(
      MangaPageImage(File('page'), 2),
      isNot(MangaPageImage(File('page'), 4)),
    );
    expect(
      MangaPageImage(File('page'), 4, targetWidth: 400),
      isNot(MangaPageImage(File('page'), 4, targetWidth: 800)),
    );
  });
  for (final n in [2, 4, 6, 8, 10, 16, 20]) {
    test(
      'reader reorders $n bands without gaps, preserving remainder rows',
      () async {
        final height = 3 * n + 1;
        final recorder = ui.PictureRecorder();
        final c = ui.Canvas(recorder);
        for (int y = 0; y < height; y++) {
          c.drawRect(
            ui.Rect.fromLTWH(0, y.toDouble(), 4, 1),
            ui.Paint()..color = ui.Color.fromARGB(255, y, 42, 100),
          );
        }
        final picture = recorder.endRecording();
        final src = await picture.toImage(4, height);
        picture.dispose();
        try {
          final result = await arrangePageBands(src, n);
          try {
            final bytes = await result.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            final actual = [
              for (var y = 0; y < height; y++) bytes!.getUint8(y * 4 * 4),
            ];
            final expected = [
              for (var block = n - 1; block >= 0; block--)
                for (var j = 0; j < (block == n - 1 ? 4 : 3); j++)
                  block * 3 + j,
            ];
            expect(actual, expected);
          } finally {
            result.dispose();
          }
          await expectLater(arrangePageBands(src, 1), throwsFormatException);
          await expectLater(arrangePageBands(src, 21), throwsFormatException);
        } finally {
          src.dispose();
        }
      },
    );
  }
}
