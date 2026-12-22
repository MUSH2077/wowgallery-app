import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/gallery_preview_origin.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';
import 'gallery_card_preview_test.dart'
    show CardRegistry, cardApp, pictureWork, closeCard, openCard;
import 'source_host_test.dart' show fixture;

ui.Image makeImage() {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.purple, BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(24, 24);
  picture.dispose();
  return image;
}

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'media route uses the held image with reduced motion: $reduced',
      (tester) async {
        final image = makeImage();
        addTearDown(image.dispose);
        const button = Key('open-media-route');
        const destination = Key('media-route-destination');
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(800, 600),
                disableAnimations: reduced,
              ),
              child: Scaffold(
                body: GalleryPreviewAnchor(
                  media: SizedBox(
                    width: 280,
                    height: 230,
                    child: RawImage(image: image, fit: BoxFit.contain),
                  ),
                  builder: (media, capture) => Builder(
                    builder: (context) => Column(
                      children: [
                        media,
                        TextButton(
                          key: button,
                          onPressed: () => GalleryMediaHandoff.open(
                            context,
                            origin: capture(),
                            builder: (handoff) => Scaffold(
                              body: Align(
                                alignment: Alignment.bottomRight,
                                child: SizedBox(
                                  key: destination,
                                  width: 110,
                                  height: 90,
                                  child: Builder(
                                    builder: (context) =>
                                        handoff?.frame(context) ??
                                        RawImage(image: image),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          child: const Text('Open'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(button));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        Iterable<GalleryPreviewFlight> flights() => tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((paint) => paint.foregroundPainter)
            .whereType<GalleryPreviewFlight>();
        if (reduced) {
          expect(flights(), isEmpty);
        } else {
          final flight = flights().single;
          expect(flight.lastPaintedBounds, isNotNull);
          expect(flight.lastPaintedBounds!.width, inExclusiveRange(90, 230));
        }
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.byKey(destination))).pop();
        await tester.pump();
        if (!reduced) expect(flights().single.lastPaintedBounds, isNotNull);
        await tester.pumpAndSettle();
        expect(find.byKey(button), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'a delayed long press cannot carry old account pixels into a new session',
    (tester) async {
      final image = makeImage();
      final registry = CardRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      addTearDown(image.dispose);
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      await cardApp(
        tester,
        registry,
        pictureWork(count: 1),
        cover: SizedBox(height: 120, child: RawImage(image: image)),
      );
      final oldIntent = tester
          .widget<GalleryCardView>(find.byType(GalleryCardView))
          .onLongPress!;
      await registry.invalidateAccount('sample.one');
      oldIntent();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('card-preview')), findsNothing);
      expect(registry.reads, isEmpty);
    },
  );
  testWidgets(
    'capture shares displayed pixels without another media read or raster snapshot',
    (tester) async {
      final image = makeImage();
      GalleryPreviewOrigin? Function()? capture;
      await tester.pumpWidget(
        MaterialApp(
          home: GalleryPreviewAnchor(
            media: SizedBox(
              width: 120,
              height: 100,
              child: RawImage(image: image, fit: BoxFit.cover),
            ),
            builder: (media, read) {
              capture = read;
              return Center(child: media);
            },
          ),
        ),
      );
      final origin = capture!()!;
      expect(origin.image!.isCloneOf(image), isTrue);
      expect(identical(origin.image, image), isFalse);
      expect(origin.bounds, tester.getRect(find.byType(RawImage)));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(
        origin.image!.width,
        24,
        reason: 'Closing/removing the card must not dispose the route handle',
      );
      origin.dispose();
      expect(image.debugDisposed, isFalse);
      image.dispose();
    },
  );

  testWidgets(
    'account invalidation removes retained card pixels before loading completes',
    (tester) async {
      final image = makeImage();
      final registry = CardRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      addTearDown(image.dispose);
      await cardApp(
        tester,
        registry,
        pictureWork(count: 1),
        cover: SizedBox(height: 120, child: RawImage(image: image)),
      );
      await openCard(tester);
      final cover = tester
          .widget<RawImage>(find.byKey(const Key('card-preview-cover')))
          .image!;
      await registry.invalidateAccount('sample.one');
      await tester.pump();
      expect(find.byKey(const Key('card-preview-cover')), findsNothing);
      expect(registry.tokens.every((token) => token.isCancelled), isTrue);
      await closeCard(tester);
      expect(cover.debugDisposed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
