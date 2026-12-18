import 'dart:math';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'media_archive.dart';

/// Frame order comes from the animation manifest, never ZIP entry order.
Iterable<Uint8List> readAnimationFrames(
  List<int> bytes,
  List<String> names, {
  int maxBytes = 160 * 1024 * 1024,
}) sync* {
  if (names.isEmpty || names.length > 2000) {
    throw const FormatException('动图超过播放或导出限制');
  }
  final archive = MediaArchive(
    bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
    maxTotalBytes: maxBytes,
  );
  var total = 0, totalPixels = 0;
  for (final name in names) {
    final content = archive.read(
      name,
      maxBytes: min(32 * 1024 * 1024, maxBytes - total),
    );
    totalPixels += animationFramePixels(content);
    if (totalPixels > 256000000) {
      throw const FormatException('动图像素超过限制，请导出 ZIP');
    }
    total += content.length;
    yield content;
  }
}

int animationFramePixels(Uint8List content) {
  final dimensions = img.findDecoderForData(content)?.startDecode(content);
  if (dimensions == null || dimensions.width < 1 || dimensions.height < 1) {
    throw const FormatException('无法识别动图帧');
  }
  final pixels = dimensions.width * dimensions.height;
  if (pixels > 16000000) {
    throw const FormatException('动图像素超过限制，请导出 ZIP');
  }
  return pixels;
}
