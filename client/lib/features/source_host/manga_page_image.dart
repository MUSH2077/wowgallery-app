import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../plugins/manga_performance_trace.dart';

/// A presentation-only page layout. The original cache file is never rewritten.
/// Include the layout in the framework cache key so a plain cover cannot reuse
/// a processed chapter page, or vice versa.
class MangaPageImage extends ImageProvider<MangaPageImage> {
  const MangaPageImage(this.file, this.bands, {this.targetWidth});
  final File file;
  final int bands;
  final int? targetWidth;

  @override
  Future<MangaPageImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    MangaPageImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(key._load());

  Future<ImageInfo> _load() async {
    final watch = MangaPerformanceTrace.enabled ? (Stopwatch()..start()) : null;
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
        final useWidth =
            targetWidth != null &&
                targetWidth! > 0 &&
                targetWidth! < descriptor.width &&
                (descriptor.height * targetWidth!) ~/ descriptor.width >= bands
            ? targetWidth
            : null;
        final codec = await descriptor.instantiateCodec(targetWidth: useWidth);
        try {
          final frame = await codec.getNextFrame();
          try {
            final arranged = await arrangePageBands(frame.image, bands);
            if (watch != null) {
              MangaPerformanceTrace.record(
                'manga_first_page_decoded',
                count: bands,
                extraMs: watch.elapsedMilliseconds,
              );
            }
            return ImageInfo(image: arranged);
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
      bands == other.bands &&
      targetWidth == other.targetWidth;
  @override
  int get hashCode => Object.hash(file.path, bands, targetWidth);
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
