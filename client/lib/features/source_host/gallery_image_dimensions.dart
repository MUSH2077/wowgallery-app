import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';

/// Reads actual display dimensions without decoding a full-size cache entry.
Future<Size> galleryImageSize(File file) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    return Size(descriptor.width.toDouble(), descriptor.height.toDouble());
  } finally {
    descriptor?.dispose();
    buffer.dispose();
  }
}
