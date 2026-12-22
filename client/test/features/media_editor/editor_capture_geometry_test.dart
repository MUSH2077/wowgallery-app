import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/media_editor/editor_capture_geometry.dart';

class _CaptureBoundary extends SingleChildRenderObjectWidget {
  const _CaptureBoundary({super.key, super.child});

  @override
  _CaptureRender createRenderObject(BuildContext context) => _CaptureRender();
}

class _CaptureRender extends RenderRepaintBoundary {
  Future<ui.Image> captureRect(Rect bounds, double pixelRatio) {
    assert(!debugNeedsPaint);
    return (layer! as OffsetLayer).toImage(bounds, pixelRatio: pixelRatio);
  }
}

void main() {
  test('crop scale follows source selection in portrait and landscape', () {
    for (final viewport in [
      const Size(426.6666666666667, 800),
      const Size(800, 420),
    ]) {
      for (final target in [
        const Size(800, 800),
        const Size(800, 1200),
        const Size(1200, 800),
      ]) {
        final aspect = target.aspectRatio;
        final fitted = viewport.aspectRatio > aspect
            ? Size(viewport.height * aspect, viewport.height)
            : Size(viewport.width, viewport.width / aspect);
        final ratio = editorCropCapturePixelRatio(
          sourceCrop: target,
          viewport: viewport,
          displayAspectRatio: aspect,
        )!;
        expect(
          ((fitted.width * ratio).ceil(), (fitted.height * ratio).ceil()),
          (target.width.toInt(), target.height.toInt()),
        );
      }
    }
    expect(
      editorCropCapturePixelRatio(
        sourceCrop: const Size(800, 1200),
        viewport: const Size(400, 800),
        displayAspectRatio: 1,
      ),
      isNull,
    );
    for (final invalid in [0.0, -1.0, double.infinity, double.nan]) {
      expect(
        editorCropCapturePixelRatio(
          sourceCrop: Size(invalid, 800),
          viewport: const Size(400, 800),
          displayAspectRatio: 1,
        ),
        isNull,
      );
      expect(
        editorCropCapturePixelRatio(
          sourceCrop: const Size(800, 800),
          viewport: Size(400, invalid),
          displayAspectRatio: 1,
        ),
        isNull,
      );
      expect(
        editorCropCapturePixelRatio(
          sourceCrop: const Size(800, 800),
          viewport: const Size(400, 800),
          displayAspectRatio: invalid,
        ),
        isNull,
      );
    }
  });

  test(
    'source scale stays at full resolution within sub-pixel layout precision',
    () {
      for (final dimensions in [
        (1, 1),
        (4, 3),
        (1200, 800),
        (4096, 2048),
        (257, 113),
      ]) {
        for (final decoded in [
          120.333333333333,
          426.6666666666667,
          639.9999999999999,
          1024.0000000000002,
        ]) {
          final original = dimensions.$1.toDouble();
          final ratio = editorCapturePixelRatio(original, decoded)!;
          final decodedHeight = dimensions.$2 * decoded / original;
          expect((decoded * ratio).ceil(), dimensions.$1);
          expect((decodedHeight * ratio).ceil(), dimensions.$2);
          expect(ratio, lessThanOrEqualTo(original / decoded));
          expect((original - decoded * ratio).abs(), lessThan(0.000001));
        }
      }
      for (final invalid in [0.0, -1.0, double.nan, double.infinity]) {
        expect(editorCapturePixelRatio(invalid, 400), isNull);
        expect(editorCapturePixelRatio(400, invalid), isNull);
      }
    },
  );

  testWidgets('fractional fitted geometry preserves exact source raster extent', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2.25;
    tester.view.physicalSize = const Size(960, 2142);
    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: _CaptureBoundary(
            key: key,
            child: const SizedBox(
              width: 426.6666666666667,
              height: 748,
              child: ColoredBox(color: Color.fromARGB(255, 30, 90, 210)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final boundary = key.currentContext!.findRenderObject()! as _CaptureRender;
    // This legal fitted width differs from 640 by one representable double.
    // The real renderer ceils the source-scaled extent to 1201 without a guard.
    final ratio = editorCapturePixelRatio(1200, 639.9999999999999)!;
    final bounds = Rect.fromLTWH(0, 54, 426.6666666666666, 640);
    ui.Image? captured;
    await tester.runAsync(() async {
      captured = await boundary.captureRect(bounds, ratio);
    });
    try {
      expect((captured!.width, captured!.height), (800, 1200));
      final rgba = await tester.runAsync(
        () => captured!.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
      );
      expect(rgba, isNotNull);
      for (final point in [
        (0, 0),
        (799, 0),
        (0, 1199),
        (799, 1199),
        (400, 600),
      ]) {
        final offset = (point.$2 * captured!.width + point.$1) * 4;
        expect(
          [
            for (var channel = 0; channel < 4; channel++)
              rgba!.getUint8(offset + channel),
          ],
          [30, 90, 210, 255],
        );
      }
    } finally {
      captured?.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
    'meaningful fractional crop coverage retains its covering pixels',
    (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: _CaptureBoundary(
              key: key,
              child: const SizedBox(
                width: 10,
                height: 10,
                child: ColoredBox(color: Colors.red),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final boundary =
          key.currentContext!.findRenderObject()! as _CaptureRender;
      ui.Image? captured;
      await tester.runAsync(() async {
        captured = await boundary.captureRect(
          Rect.fromLTWH(.25, .25, 1.25, 2.25),
          editorCapturePixelRatio(1, 1)!,
        );
      });
      try {
        expect((captured!.width, captured!.height), (2, 3));
      } finally {
        captured?.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}
