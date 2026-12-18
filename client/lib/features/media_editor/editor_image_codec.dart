import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'editor_image_policy.dart';

/// Host-controlled decoding. A smaller raster is produced only after the
/// caller supplies the user's explicit longest-edge choice.
abstract final class EditorImageCodec {
  static Future<EditorPreparedImage> prepare(
    Uint8List bytes, {
    int? longestEdge,
    bool allowUltraHdrSdr = false,
  }) async {
    final info = EditorImagePolicy.inspect(bytes);
    if (longestEdge == null && info.needsResize) {
      throw const EditorImageException(EditorImageProblem.resizeRequired);
    }
    if (longestEdge != null && (longestEdge < 1 || longestEdge > 2560)) {
      throw ArgumentError.value(longestEdge, 'longestEdge');
    }
    return _decode(
      _editingInput(bytes, info, allowUltraHdrSdr),
      info,
      longestEdge,
      EditorOutputFormat.png,
      maxPixels: EditorImagePolicy.maxWorkingPixels,
    );
  }

  /// Produces a sanitized source at native resolution for export only.
  static Future<EditorPreparedImage> prepareExportSource(
    Uint8List bytes, {
    bool allowUltraHdrSdr = false,
  }) {
    final info = EditorImagePolicy.inspect(bytes);
    if (!info.canRenderOriginal) {
      throw const EditorImageException(EditorImageProblem.outputSize);
    }
    return _decode(
      _editingInput(bytes, info, allowUltraHdrSdr),
      info,
      null,
      EditorOutputFormat.png,
    );
  }

  static Uint8List _editingInput(
    Uint8List bytes,
    EditorImageInfo info,
    bool allowUltraHdrSdr,
  ) {
    if (!info.isUltraHdrJpeg) return bytes;
    if (!allowUltraHdrSdr) {
      throw const EditorImageException(EditorImageProblem.precision);
    }
    return EditorImagePolicy.ultraHdrSdrBase(bytes);
  }

  static Future<EditorPreparedImage> finish(
    Uint8List bytes,
    EditorOutputFormat format,
  ) async => _decode(
    bytes,
    EditorImagePolicy.inspect(bytes, output: true),
    null,
    format,
  );

  static Future<EditorPreparedImage> _decode(
    Uint8List bytes,
    EditorImageInfo info,
    int? longestEdge,
    EditorOutputFormat format, {
    int maxPixels = EditorImagePolicy.maxRenderPixels,
  }) async {
    // Native codecs can downsample while decoding, rather than building several
    // full-size Dart pixel arrays. They also retain premultiplied-alpha filtering.
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? pixels;
    ui.Image? normalized;
    ui.Picture? picture;
    var readingNativeFrame = true;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (!info.matchesDecoderSize(descriptor.width, descriptor.height)) {
        throw const EditorImageException(EditorImageProblem.invalid);
      }
      final ratio = longestEdge == null
          ? 1.0
          : math.min(
              1.0,
              longestEdge / math.max(descriptor.width, descriptor.height),
            );
      final width = math.max(1, (descriptor.width * ratio).round());
      final height = math.max(1, (descriptor.height * ratio).round());
      codec = await descriptor.instantiateCodec(
        targetWidth: width,
        targetHeight: height,
      );
      if (codec.frameCount != 1) {
        throw const EditorImageException(EditorImageProblem.animated);
      }
      pixels = (await codec.getNextFrame()).image;
      readingNativeFrame = false;
      if (pixels.width > EditorImagePolicy.maxWorkingEdge ||
          pixels.height > EditorImagePolicy.maxWorkingEdge ||
          pixels.width * pixels.height > maxPixels) {
        throw const EditorImageException(EditorImageProblem.outputSize);
      }
      // Only an exact, validated host sRGB profile plus a native sRGB raster
      // proves that another color-conversion snapshot is unnecessary. The
      // extra Impeller snapshot changed opaque pixels in real-device evidence.
      // colorSpace alone cannot classify arbitrary ICC profiles on all engines.
      final ui.Image readback;
      if (info.hasCanonicalSrgbProfile &&
          pixels.colorSpace == ui.ColorSpace.sRGB) {
        readback = pixels;
      } else {
        // Retain the established conversion for other admitted profiles. Raw
        // swizzling alone does not convert Skia's source ICC space to sRGB.
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawImage(pixels, ui.Offset.zero, ui.Paint());
        picture = recorder.endRecording();
        normalized = await picture.toImage(pixels.width, pixels.height);
        pixels.dispose();
        pixels = null;
        picture.dispose();
        picture = null;
        readback = normalized;
      }
      final widthOut = readback.width, heightOut = readback.height;
      final rgba = await readback.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (rgba == null) {
        throw const EditorImageException(EditorImageProblem.invalid);
      }
      final request = (
        Uint8List.sublistView(rgba),
        widthOut,
        heightOut,
        format,
      );
      return await compute(
        (value) => EditorImagePolicy.encodeRgba(
          value.$1,
          value.$2,
          value.$3,
          format: value.$4,
        ),
        request,
      );
    } on EditorImageException {
      rethrow;
    } catch (_) {
      throw EditorImageException(
        readingNativeFrame && info.usesPlatformCodec
            ? EditorImageProblem.format
            : EditorImageProblem.invalid,
      );
    } finally {
      normalized?.dispose();
      picture?.dispose();
      pixels?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
