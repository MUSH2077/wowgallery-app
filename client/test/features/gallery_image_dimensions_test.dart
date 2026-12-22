import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wowgallery/features/source_host/gallery_image_dimensions.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('gallery-size-');
    binding.imageCache.clear();
    binding.imageCache.clearLiveImages();
  });
  tearDown(() async {
    binding.imageCache.clear();
    binding.imageCache.clearLiveImages();
    await directory.delete(recursive: true);
  });

  Future<Size> decodedSize(List<int> bytes) async {
    final codec = await ui.instantiateImageCodec(Uint8List.fromList(bytes));
    try {
      final frame = await codec.getNextFrame();
      try {
        return Size(
          frame.image.width.toDouble(),
          frame.image.height.toDouble(),
        );
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  test('dimension probing leaves the decoded image cache untouched', () async {
    final file = File('${directory.path}/large.png');
    await file.writeAsBytes(
      img.encodePng(img.Image(width: 2048, height: 1024)),
    );
    for (var n = 0; n < 3; n++) {
      expect(await galleryImageSize(file), const Size(2048, 1024));
    }
    expect(binding.imageCache.currentSizeBytes, 0);
    expect(binding.imageCache.liveImageCount, 0);
    expect(binding.imageCache.containsKey(FileImage(file)), false);
  });

  test(
    'PNG and GIF dimensions agree with displayed image dimensions',
    () async {
      final image = img.Image(width: 4, height: 2);
      for (final bytes in [img.encodePng(image), img.encodeGif(image)]) {
        final file = File('${directory.path}/image');
        await file.writeAsBytes(bytes);
        expect(await galleryImageSize(file), await decodedSize(bytes));
        expect(binding.imageCache.currentSizeBytes, 0);
      }
    },
  );

  test('JPEG EXIF rotations preserve the displayed aspect ratio', () async {
    for (var orientation = 1; orientation <= 8; orientation++) {
      final image = img.Image(width: 4, height: 2);
      image.exif.imageIfd.orientation = orientation;
      final bytes = img.encodeJpg(image);
      final file = File('${directory.path}/rotate-$orientation.jpg');
      await file.writeAsBytes(bytes);
      final size = await galleryImageSize(file);
      expect(size, await decodedSize(bytes), reason: 'EXIF $orientation');
      expect(size, orientation < 5 ? const Size(4, 2) : const Size(2, 4));
      expect(binding.imageCache.currentSizeBytes, 0);
    }
  });

  test(
    'invalid image headers fail without retaining decoded cache entries',
    () async {
      final file = File('${directory.path}/bad.png');
      await file.writeAsBytes([1, 2, 3, 4]);
      await expectLater(galleryImageSize(file), throwsA(isA<Object>()));
      expect(binding.imageCache.currentSizeBytes, 0);
      expect(binding.imageCache.liveImageCount, 0);
    },
  );
}
