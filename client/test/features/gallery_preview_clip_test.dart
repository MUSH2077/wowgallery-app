import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/gallery_preview_origin.dart';
import 'package:wowgallery/shared/widgets/gallery_panels.dart';

import 'gallery_preview_origin_test.dart' show makeImage;

class _RegionClipper extends CustomClipper<Rect> {
  const _RegionClipper(this.region);
  final Rect region;
  @override
  Rect getClip(Size size) => region;
  @override
  bool shouldReclip(_RegionClipper oldClipper) => oldClipper.region != region;
}

void main() {
  testWidgets('capture excludes image pixels hidden above a scroll viewport', (
    tester,
  ) async {
    final image = makeImage();
    final controller = ScrollController(initialScrollOffset: 40);
    addTearDown(controller.dispose);
    addTearDown(image.dispose);
    final viewport = GlobalKey();
    GalleryPreviewOrigin? Function()? capture;
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 40, top: 80),
            child: SizedBox(
              key: viewport,
              width: 120,
              height: 100,
              child: ListView(
                controller: controller,
                padding: EdgeInsets.zero,
                children: [
                  GalleryPreviewAnchor(
                    media: SizedBox(
                      height: 100,
                      child: RawImage(
                        image: image,
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.high,
                      ),
                    ),
                    builder: (media, read) {
                      capture = read;
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: media,
                      );
                    },
                  ),
                  const SizedBox(height: 200),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final raw = tester.getRect(find.byType(RawImage));
    expect(
      raw.top,
      greaterThan(0),
      reason: 'Screen bounds alone cannot detect this clip',
    );
    final origin = capture!()!;
    addTearDown(origin.dispose);
    expect(origin.bounds, raw.intersect(tester.getRect(find.byKey(viewport))));
    expect(origin.crop, const Rect.fromLTRB(0, 10, 24, 22));
    expect(origin.image!.isCloneOf(image), isTrue);
    expect(origin.filterQuality, FilterQuality.high);
    expect(
      tester.widget<ClipRRect>(find.byType(ClipRRect)).borderRadius,
      BorderRadius.circular(12),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final clipping in [Clip.hardEdge, Clip.none]) {
    for (final scale in [1.0, 1.25]) {
      testWidgets(
        'capture respects translated ClipRect behavior $clipping scale=$scale',
        (tester) async {
          final image = makeImage();
          addTearDown(image.dispose);
          final clippingKey = GlobalKey();
          GalleryPreviewOrigin? Function()? capture;
          const region = Rect.fromLTRB(20, 30, 110, 120);
          await tester.pumpWidget(
            MaterialApp(
              home: Center(
                child: Transform.translate(
                  offset: const Offset(30, 20),
                  child: Transform.scale(
                    scale: scale,
                    child: ClipRect(
                      key: clippingKey,
                      clipper: const _RegionClipper(region),
                      clipBehavior: clipping,
                      child: GalleryPreviewAnchor(
                        media: SizedBox(
                          width: 160,
                          height: 160,
                          child: RawImage(image: image, fit: BoxFit.cover),
                        ),
                        builder: (media, read) {
                          capture = read;
                          return media;
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          final origin = capture!()!;
          addTearDown(origin.dispose);
          final raw = tester.getRect(find.byType(RawImage));
          if (clipping == Clip.none) {
            expect(origin.bounds, raw);
            expect(origin.crop, const Rect.fromLTRB(0, 0, 24, 24));
          } else {
            final box = tester.renderObject<RenderBox>(find.byKey(clippingKey));
            final expected = Rect.fromPoints(
              box.localToGlobal(region.topLeft),
              box.localToGlobal(region.bottomRight),
            );
            expect(origin.bounds, expected);
            expect(origin.crop, const Rect.fromLTRB(3, 4.5, 16.5, 18));
          }
          expect(origin.image!.isCloneOf(image), isTrue);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets('fully clipped image cannot be retained for the flight', (
    tester,
  ) async {
    final image = makeImage();
    addTearDown(image.dispose);
    GalleryPreviewOrigin? Function()? capture;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: ClipRect(
            clipper: const _RegionClipper(Rect.fromLTWH(200, 200, 20, 20)),
            child: GalleryPreviewAnchor(
              media: SizedBox(
                width: 100,
                height: 100,
                child: RawImage(image: image, fit: BoxFit.cover),
              ),
              builder: (media, read) {
                capture = read;
                return media;
              },
            ),
          ),
        ),
      ),
    );
    final origin = capture!();
    addTearDown(() => origin?.dispose());
    expect(origin, isNull);
    expect(image.debugDisposed, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capture preserves uniform rounded corners from ClipRRect', (
    tester,
  ) async {
    final image = makeImage();
    addTearDown(image.dispose);
    GalleryPreviewOrigin? Function()? capture;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: GalleryPreviewAnchor(
              media: SizedBox(
                width: 120,
                height: 100,
                child: RawImage(image: image, fit: BoxFit.cover),
              ),
              builder: (media, read) {
                capture = read;
                return media;
              },
            ),
          ),
        ),
      ),
    );
    final origin = capture!()!;
    addTearDown(origin.dispose);
    expect(origin.borderRadius, BorderRadius.circular(12));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'scroll-clipped card zeroes top corners while keeping bottom corners',
    (tester) async {
      final image = makeImage();
      final controller = ScrollController(initialScrollOffset: 40);
      addTearDown(controller.dispose);
      addTearDown(image.dispose);
      GalleryPreviewOrigin? Function()? capture;
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 120,
              height: 100,
              child: ListView(
                controller: controller,
                padding: EdgeInsets.zero,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: GalleryPreviewAnchor(
                      media: SizedBox(
                        height: 100,
                        child: RawImage(image: image, fit: BoxFit.cover),
                      ),
                      builder: (media, read) {
                        capture = read;
                        return media;
                      },
                    ),
                  ),
                  const SizedBox(height: 200),
                ],
              ),
            ),
          ),
        ),
      );
      final origin = capture!()!;
      addTearDown(origin.dispose);
      expect(origin.borderRadius.topLeft, Radius.zero);
      expect(origin.borderRadius.topRight, Radius.zero);
      expect(origin.borderRadius.bottomLeft, const Radius.circular(12));
      expect(origin.borderRadius.bottomRight, const Radius.circular(12));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final hasFooter in [false, true]) {
    testWidgets(
      'GalleryPanel capture handles corner rounding (hasFooter=$hasFooter)',
      (tester) async {
        final image = makeImage();
        addTearDown(image.dispose);
        GalleryPreviewOrigin? Function()? capture;
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 160,
                child: GalleryPanel(
                  radius: 24,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GalleryPreviewAnchor(
                        media: SizedBox(
                          width: 160,
                          height: 120,
                          child: RawImage(image: image, fit: BoxFit.cover),
                        ),
                        builder: (media, read) {
                          capture = read;
                          return media;
                        },
                      ),
                      if (hasFooter) const SizedBox(height: 40),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        final origin = capture!()!;
        addTearDown(origin.dispose);
        expect(origin.borderRadius.topLeft, const Radius.circular(24));
        expect(origin.borderRadius.topRight, const Radius.circular(24));
        if (hasFooter) {
          expect(origin.borderRadius.bottomLeft, Radius.zero);
          expect(origin.borderRadius.bottomRight, Radius.zero);
        } else {
          expect(origin.borderRadius.bottomLeft, const Radius.circular(24));
          expect(origin.borderRadius.bottomRight, const Radius.circular(24));
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'GalleryPreviewFlight interpolates start and end BorderRadius without sharp flash',
    (tester) async {
      final image = makeImage();
      addTearDown(image.dispose);
      final controller = AnimationController(
        vsync: const TestVSync(),
        duration: const Duration(milliseconds: 300),
      );
      addTearDown(controller.dispose);

      const startRadius = BorderRadius.only(
        topLeft: Radius.circular(24),
        topRight: Radius.circular(24),
      );
      final origin = GalleryPreviewOrigin(
        const Rect.fromLTWH(0, 0, 100, 100),
        image.clone(),
        1,
        borderRadius: startRadius,
      );
      addTearDown(origin.dispose);
      final destination = GalleryPreviewOrigin(
        const Rect.fromLTWH(0, 0, 200, 200),
        image.clone(),
        1,
        borderRadius: BorderRadius.circular(14),
      );
      addTearDown(destination.dispose);

      final forward = GalleryPreviewFlight.toTarget(
        controller,
        origin,
        GalleryPreviewTarget(),
        () => Offset.zero,
      );
      final returning = GalleryPreviewFlight.betweenFrames(
        controller,
        origin,
        destination,
        () => Offset.zero,
      );

      expect(forward.startBorderRadius, startRadius);
      expect(forward.startRadius, 24);
      expect(returning.startBorderRadius, startRadius);
      expect(returning.endBorderRadius, BorderRadius.circular(14));

      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              SizedBox(
                width: 200,
                height: 200,
                child: CustomPaint(painter: forward),
              ),
              SizedBox(
                width: 200,
                height: 200,
                child: CustomPaint(painter: returning),
              ),
            ],
          ),
        ),
      );
      expect(forward.lastPaintedBorderRadius, startRadius);
      expect(returning.lastPaintedBorderRadius, startRadius);

      controller.value = 0.5;
      await tester.pump();
      expect(
        forward.lastPaintedBorderRadius!.topLeft.x,
        inExclusiveRange(0, 24),
      );
      expect(
        returning.lastPaintedBorderRadius!.topLeft.x,
        inExclusiveRange(14, 24),
      );
      expect(
        returning.lastPaintedBorderRadius!.bottomLeft.x,
        inExclusiveRange(0, 14),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
