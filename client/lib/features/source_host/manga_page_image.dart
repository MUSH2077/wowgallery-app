import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// A presentation-only page layout. The original cache file is never rewritten.
/// Include the layout in the framework cache key so a plain cover cannot reuse
/// a processed chapter page, or vice versa.
class MangaPageImage extends ImageProvider<MangaPageImage> {
  const MangaPageImage(this.file, this.bands);
  final File file;
  final int bands;

  @override
  Future<MangaPageImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    MangaPageImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(key._load());

  Future<ImageInfo> _load() async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width * descriptor.height > 24000000 ||
            descriptor.width > 16384 ||
            descriptor.height > 16384) {
          throw const FormatException(
            'Page dimensions exceed the reader limit',
          );
        }
        final codec = await descriptor.instantiateCodec();
        try {
          final frame = await codec.getNextFrame();
          try {
            return ImageInfo(image: await arrangePageBands(frame.image, bands));
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is MangaPageImage &&
      file.path == other.file.path &&
      bands == other.bands;
  @override
  int get hashCode => Object.hash(file.path, bands);
}

/// The first displayed band includes any rows left over from integer division.
/// Paint at intrinsic resolution so that zoom and continuous fit share pixels.
@visibleForTesting
Future<ui.Image> arrangePageBands(ui.Image source, int count) async {
  if (count < 2 || count > 20 || count > source.height) {
    throw const FormatException('Invalid page layout');
  }
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final step = source.height ~/ count;
  final paint = ui.Paint()
    ..filterQuality = ui.FilterQuality.none
    ..isAntiAlias = false;
  int y = 0;
  for (var i = 0; i < count; i++) {
    final h = step + (i == 0 ? source.height % count : 0);
    final origin = ui.Rect.fromLTWH(
      0,
      (source.height - y - h).toDouble(),
      source.width.toDouble(),
      h.toDouble(),
    );
    canvas.drawImageRect(
      source,
      origin,
      ui.Rect.fromLTWH(0, y.toDouble(), origin.width, origin.height),
      paint,
    );
    y += h;
  }
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(source.width, source.height);
  } finally {
    picture.dispose();
  }
}
