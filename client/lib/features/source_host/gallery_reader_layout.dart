import 'dart:math' as math;
import 'package:flutter/painting.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Asset order and numbering never depend on UI language or reading direction.
bool staticImageWork(SourceWork work) =>
    work.assets.isNotEmpty &&
    jsonMap(work.data['animation']).isEmpty &&
    work.mediaItems.every((item) => item.kind == SourceMediaKind.image);

/// Manga reading layout, progress, and page-turn controls apply strictly to
/// works explicitly declared as `manga`, never to illustrations or multi-image
/// artwork sets.
bool isMangaWork(SourceWork work) =>
    staticImageWork(work) && work.type == 'manga';

double readerImageScale(Size image, Size viewport, String fit) {
  final width = viewport.width / image.width;
  final height = viewport.height / image.height;
  return switch (fit) {
    'width' => width,
    'height' => height,
    _ => math.min(width, height),
  };
}
