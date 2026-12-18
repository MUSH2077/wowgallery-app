import 'package:flutter/foundation.dart';
import 'dart:ui' show Size;

/// Scale the SDK's centered, aspect-fitted screenshot rectangle to the selected
/// source pixels, rather than scaling it to the original uncropped width.
double? editorCropCapturePixelRatio({
  required Size sourceCrop,
  required Size viewport,
  required double displayAspectRatio,
}) {
  if ([
    sourceCrop.width,
    sourceCrop.height,
    viewport.width,
    viewport.height,
    displayAspectRatio,
  ].any((value) => !value.isFinite || value <= 0)) {
    return null;
  }
  final fitted = viewport.aspectRatio > displayAspectRatio
      ? Size(viewport.height * displayAspectRatio, viewport.height)
      : Size(viewport.width, viewport.width / displayAspectRatio);
  final x = sourceCrop.width / fitted.width;
  final y = sourceCrop.height / fitted.height;
  // A stale/inconsistent transform must not stretch pixels along one axis.
  if (!x.isFinite || !y.isFinite || (x - y).abs() > x * 1e-8) return null;
  return editorCapturePixelRatio(sourceCrop.width, fitted.width);
}

/// Source-pixel scale for a fitted decoded image. Invalid layout stays blocked.
double? editorCapturePixelRatio(double originalWidth, double decodedWidth) {
  if (originalWidth <= 0 || decodedWidth <= 0) return null;
  final ratio = originalWidth / decodedWidth;
  if (!ratio.isFinite || ratio <= 0) return null;
  // OffsetLayer ceils its floating capture extent. Fitted-size division and a
  // centered Rect round-trip can put an integral source edge just outside it.
  // Bias inward only within Flutter's layout precision before rasterization:
  // below 0.000001 source pixels even at the 4096 px working limit. This does
  // not resize/crop an already rendered bitmap; meaningful fractional coverage
  // still retains its covering pixels.
  final captureRatio = ratio * (1 - precisionErrorTolerance);
  return captureRatio > 0 ? captureRatio : null;
}
