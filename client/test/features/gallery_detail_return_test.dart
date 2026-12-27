import 'package:wowgallery/core/design_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:wowgallery/features/source_host/gallery_preview_origin.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'gallery_card_preview_test.dart' show pictureWork;
import 'gallery_detail_continuity_test.dart'
    show enterDetails, ContinuityRegistry;
import 'gallery_detail_preview_test.dart' show waitForDecodedImage;
import 'source_host_test.dart' show fixture;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:image/image.dart' as img;
import 'gallery_preview_settings_test.dart' show app;
import 'package:go_router/go_router.dart';

// Decode the fixture through FileImage without mapping a Windows test file.
class _VisibleFixtureFile implements File {
  _VisibleFixtureFile(this._bytes)
    : path = 'memory://detail-return-visible/${_nextId++}.png';

  static int _nextId = 0;
  final Uint8List _bytes;

  @override
  final String path;

  @override
  Future<int> length() async => _bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => _bytes;

  @override
  Stream<List<int>> openRead([int? start, int? end]) =>
      Stream.value(_bytes.sublist(start ?? 0, end));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<(ContinuityRegistry, GoRouter)> enterReturnDetails(
  WidgetTester tester, {
  bool fromCard = true,
  bool viaPreview = false,
  bool post = false,
  bool horizontal = false,
  bool disableAnimations = false,
  bool holdDescription = false,
  SourceWork? work,
  ContinuityRegistry? suppliedRegistry,
}) async {
  if (suppliedRegistry == null) {
    final file = _VisibleFixtureFile(
      img.encodePng(img.Image(width: 40, height: 80)),
    );
    suppliedRegistry = ContinuityRegistry(
      (await fixture()).store,
      imageFile: file,
    );
    await tester.pumpWidget(app(suppliedRegistry, const Scaffold()));
    await tester.runAsync(
      () =>
          precacheImage(FileImage(file), tester.element(find.byType(Scaffold))),
    );
    await tester.runAsync(
      () => precacheImage(
        ResizeImage.resizeIfNeeded(600, null, FileImage(file)),
        tester.element(find.byType(Scaffold)),
      ),
    );
  }
  return enterDetails(
    tester,
    fromCard: fromCard,
    viaPreview: viaPreview,
    post: post,
    horizontal: horizontal,
    disableAnimations: disableAnimations,
    holdDescription: holdDescription,
    work: work,
    suppliedRegistry: suppliedRegistry,
  );
}

SourceWork _videoCover() => SourceWork.fromJson('sample.one', {
  ...pictureWork(count: 1).data,
  'type': 'video',
  'mediaComplete': false,
  'assets': [
    {
      'id': 'list-cover',
      'mediaKind': 'video',
      'thumbnailUrl': 'https://example.com/cover.png',
    },
  ],
});

void main() {
  testWidgets('video list cover stays neutral until detail confirms support', (
    tester,
  ) async {
    final video = _videoCover();
    final (registry, router) = await enterReturnDetails(
      tester,
      fromCard: true,
      work: video,
    );
    final detail = find.byType(SourceWorkDetail);
    final unsupported = find.descendant(
      of: detail,
      matching: find.byType(GalleryUnsupportedMedia),
    );
    expect(unsupported, findsNothing);
    await tester.pump(WowDesignTokens.sharedElementMotion);
    expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
    expect(registry.details.single.isCompleted, isFalse);

    registry.details.single.complete(
      SourceWork.fromJson(video.instanceId, {
        ...video.data,
        'mediaComplete': true,
        'assets': [
          {...video.assets.single, 'id': 'confirmed-part'},
        ],
      }),
    );
    await tester.pump();
    await tester.pump();
    expect(unsupported, findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'video poster flies back to the card after the part ID resolves',
    (tester) async {
      final video = _videoCover();
      final (registry, router) = await enterReturnDetails(
        tester,
        fromCard: true,
        work: video,
      );
      final visual = tester
          .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
          .transition!;
      expect(visual.target.globalBounds, isNotNull);
      expect(
        tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((paint) => paint.painter)
            .whereType<GalleryPreviewFlight>(),
        hasLength(1),
      );

      registry.details.single.complete(
        SourceWork.fromJson(video.instanceId, {
          ...video.data,
          'mediaComplete': true,
          'assets': [
            {
              ...video.assets.single,
              'id': 'confirmed-part',
              'formatCatalog': true,
            },
          ],
        }),
      );
      await tester.pump();
      await tester.pump(WowDesignTokens.sharedElementMotion);
      expect(visual.target.globalBounds, isNotNull);
      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(visual.returning?.image, isNotNull);
      final destination = visual.destination!.bounds;
      await tester.pumpAndSettle();
      expect(
        destination,
        tester.getRect(
          find.descendant(
            of: find.byType(SourceArtwork),
            matching: find.byType(RawImage),
          ),
        ),
      );
      expect(visual.returning?.image, isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'reduced motion reveals held detail pixels while fresh reads wait',
    (tester) async {
      final (registry, router) = await enterReturnDetails(
        tester,
        disableAnimations: true,
        holdDescription: true,
      );
      expect(registry.details.single.isCompleted, isFalse);
      expect(registry.descriptionGate.isCompleted, isFalse);
      expect(
        registry.highResolution.every((read) => !read.isCompleted),
        isTrue,
      );
      final pixels = find.byKey(const Key('detail-held-pixels'));
      expect(pixels, findsOneWidget);
      expect(
        find.ancestor(
          of: pixels,
          matching: find.byWidgetPredicate(
            (widget) => widget is Opacity && widget.opacity == 0,
          ),
        ),
        findsNothing,
        reason:
            'A zero-duration route must reveal pixels without a network tick',
      );
      router.pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'partially dragged detail pages fade instead of flying a clipped neighbor',
    (tester) async {
      final (_, router) = await enterReturnDetails(tester, horizontal: true);
      await tester.pump(WowDesignTokens.sharedElementMotion);
      final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
      final drag = pages.position.drag(DragStartDetails(), () {});
      drag.update(
        DragUpdateDetails(
          globalPosition: const Offset(300, 300),
          delta: const Offset(-160, 0),
          primaryDelta: -160,
        ),
      );
      await tester.pump();
      expect(pages.page, greaterThan(0));
      expect(pages.page, lessThan(.5));
      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(
        tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((paint) => paint.painter)
            .whereType<GalleryPreviewFlight>(),
        isEmpty,
      );
      drag.cancel();
      await tester.pump(WowDesignTokens.sharedElementMotion);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('animated detail media uses fade on return', (tester) async {
    final work = pictureWork(count: 1);
    final (_, router) = await enterReturnDetails(
      tester,
      work: SourceWork.fromJson(work.instanceId, {
        ...work.data,
        'assets': [
          {...work.assets.single, 'mimeType': 'image/gif'},
        ],
      }),
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .whereType<GalleryPreviewFlight>(),
      isEmpty,
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('return recaptures a source card after its layout changes', (
    tester,
  ) async {
    final (registry, router) = await enterReturnDetails(
      tester,
      fromCard: true,
      work: pictureWork(count: 1),
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    final visual = tester
        .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
        .transition!;
    final before = visual.origin.bounds;
    await registry.gallery.setDisplay('sample.one', 'layout', 'list');
    await tester.pump();
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(visual.destination?.image, isNotNull);
    expect(
      visual.destination!.bounds,
      isNot(before),
      reason:
          'The return must use live geometry instead of the entry rectangle',
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    expect(visual.returning?.image, isNull);
    expect(visual.destination?.image, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'replaced source media falls back to fade without a stale flight',
    (tester) async {
      final (registry, router) = await enterReturnDetails(
        tester,
        fromCard: true,
        work: pictureWork(count: 1),
      );
      await tester.pump(WowDesignTokens.sharedElementMotion);
      await registry.gallery.setDisplay('sample.one', 'layout', 'post');
      await tester.pump();
      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(
        tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((paint) => paint.painter)
            .whereType<GalleryPreviewFlight>(),
        isEmpty,
      );
      await tester.pump(WowDesignTokens.sharedElementMotion);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('preview page different from the card cover fades back', (
    tester,
  ) async {
    final (_, router) = await enterReturnDetails(
      tester,
      fromCard: true,
      viaPreview: true,
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .whereType<GalleryPreviewFlight>(),
      isEmpty,
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('account invalidation withdraws outgoing pixels immediately', (
    tester,
  ) async {
    final (registry, router) = await enterReturnDetails(
      tester,
      fromCard: true,
      work: pictureWork(count: 1),
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    final visual = tester
        .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
        .transition!;
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(visual.returning?.image, isNotNull);
    await registry.invalidateAccount('sample.one');
    await tester.pump();
    expect(visual.returning?.image, isNull);
    expect(visual.destination?.image, isNull);
    expect(
      tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .whereType<GalleryPreviewFlight>(),
      isEmpty,
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'back during detail entry keeps the actual detail image hidden under its flight',
    (tester) async {
      final (_, router) = await enterReturnDetails(
        tester,
        fromCard: true,
        work: pictureWork(count: 1),
      );
      router.pop();
      await tester.pump();
      final held = find.byKey(const Key('detail-held-pixels'));
      expect(held, findsOneWidget);
      expect(
        find.ancestor(
          of: held,
          matching: find.byWidgetPredicate(
            (widget) => widget is Opacity && widget.opacity == 0,
          ),
        ),
        findsWidgets,
        reason: 'Only the moving flight may paint during an interrupted entry',
      );
      await tester.pump(WowDesignTokens.sharedElementMotion);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'retargeted entry reverses from its actual last position toward the source',
    (tester) async {
      final (registry, router) = await enterReturnDetails(
        tester,
        fromCard: true,
        work: pictureWork(count: 1),
      );
      final work = pictureWork(count: 1);
      registry.details.single.complete(
        SourceWork.fromJson(work.instanceId, {
          ...work.data,
          'assets': [
            {...work.assets.single, 'width': 4, 'height': 1},
          ],
        }),
      );
      await tester.pump();
      await tester.pump();
      GalleryPreviewFlight flight() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .whereType<GalleryPreviewFlight>()
          .single;
      final before = flight().lastPaintedBounds!;
      final source = tester
          .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
          .transition!
          .origin
          .bounds;
      router.pop();
      await tester.pump();
      expect(flight().lastPaintedBounds, before);
      await tester.pump(const Duration(milliseconds: 10));
      expect(
        (flight().lastPaintedBounds!.width - source.width).abs(),
        lessThan((before.width - source.width).abs()),
        reason:
            'Retargeting must not freeze the reverse until the page disappears',
      );
      await tester.pump(WowDesignTokens.sharedElementMotion);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'preview to detail returns to the live card after the deck closes',
    (tester) async {
      final (_, router) = await enterReturnDetails(
        tester,
        fromCard: true,
        viaPreview: true,
        work: pictureWork(count: 1),
      );
      await tester.pump(WowDesignTokens.sharedElementMotion);
      expect(find.byKey(const Key('card-preview')), findsNothing);
      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(
        tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((paint) => paint.painter)
            .whereType<GalleryPreviewFlight>(),
        isNotEmpty,
      );
      await tester.pump(WowDesignTokens.sharedElementMotion);
      expect(find.byType(SourceWorkCard), findsOneWidget);
      expect(find.byKey(const Key('card-preview')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('post text detail returns to the matching attachment', (
    tester,
  ) async {
    final (_, router) = await enterReturnDetails(
      tester,
      fromCard: true,
      post: true,
      work: pictureWork(count: 1),
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .whereType<GalleryPreviewFlight>(),
      isNotEmpty,
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    expect(find.byType(SourceWorkDetail), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final covered in [false, true]) {
    testWidgets(
      'decoded detail returns after releasing the entry image${covered ? " after another page" : ""}',
      (tester) async {
        final directory = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('detail-return-warm-'),
        ))!;
        final file = (await tester.runAsync(
          () => File(
            '${directory.path}/image.png',
          ).writeAsBytes(img.encodePng(img.Image(width: 40, height: 80))),
        ))!;
        addTearDown(() => directory.delete(recursive: true));
        final supplied = ContinuityRegistry(
          (await fixture()).store,
          imageFile: file,
        );
        final work = pictureWork(count: 1);
        await tester.pumpWidget(app(supplied, const Scaffold()));
        await tester.runAsync(
          () => precacheImage(
            FileImage(file),
            tester.element(find.byType(Scaffold)),
          ),
        );
        final (registry, router) = await enterReturnDetails(
          tester,
          fromCard: true,
          work: work,
          suppliedRegistry: supplied,
        );
        registry.details.single.complete(work);
        await tester.pump();
        await tester.pump();
        registry.highResolution.single.complete(file);
        await tester.pump(WowDesignTokens.sharedElementMotion);
        expect(
          await waitForDecodedImage(
            tester,
            until: () =>
                find.byKey(const Key('detail-held-pixels')).evaluate().isEmpty,
          ),
          isNull,
        );
        final visual = tester
            .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
            .transition!;
        expect(visual.origin.image, isNull);
        if (covered) {
          final navigator = Navigator.of(
            tester.element(find.byType(SourceWorkDetail)),
          );
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Another page')),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Another page'), findsOneWidget);
          navigator.pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(await waitForDecodedImage(tester), isNull);
        }
        final reads = registry.highResolution.length;
        router.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(
          tester
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((paint) => paint.painter)
              .whereType<GalleryPreviewFlight>(),
          isNotEmpty,
        );
        expect(registry.highResolution.length, reads);
        await tester.pump(WowDesignTokens.sharedElementMotion);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('detail back moves current pixels to its still-visible card', (
    tester,
  ) async {
    final (registry, router) = await enterReturnDetails(
      tester,
      fromCard: true,
      work: pictureWork(count: 1),
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    final reads = registry.reads.length;
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final flights = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<GalleryPreviewFlight>();
    expect(
      flights,
      isNotEmpty,
      reason: 'Returning must keep a moving image, not only fade the page',
    );
    expect(flights.single.lastPaintedBounds, isNotNull);
    final detailOpacity = find.ancestor(
      of: find.byType(SourceWorkDetail),
      matching: find.byType(FadeTransition),
    );
    expect(
      tester
          .widgetList<FadeTransition>(detailOpacity)
          .map((layer) => layer.opacity.value),
      contains(
        closeTo(
          1 -
              WowDesignTokens.flightFade.transform(
                flights.single.animation.value,
              ),
          .001,
        ),
      ),
    );
    expect(
      registry.reads.length,
      reads,
      reason: 'Returning reuses displayed pixels without another media read',
    );
    await tester.pump(WowDesignTokens.sharedElementMotion);
    expect(find.byType(SourceWorkCard), findsOneWidget);
    final pixels = find.descendant(
      of: find.byType(SourceWorkCard),
      matching: find.byType(RawImage),
    );
    expect(pixels, findsWidgets);
    expect(
      find.ancestor(
        of: pixels,
        matching: find.byWidgetPredicate(
          (widget) => widget is Opacity && widget.opacity == 0,
        ),
      ),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
