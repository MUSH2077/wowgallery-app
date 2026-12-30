import 'package:wowgallery/features/source_host/gallery_video.dart';
import 'package:wowgallery/features/source_host/host_library_actions.dart';
import 'package:wowgallery/features/source_host/cancellable_source_image.dart';
import 'package:wowgallery/core/design_tokens.dart';
import 'dart:async';
import 'dart:io';
import 'package:wowgallery/features/source_host/wow_creator_tile.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/work_selection_overlay.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/features/source_host/gallery_preview_origin.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/gallery_catalog.dart';
import 'package:wowgallery/features/source_host/gallery_animation.dart';
import 'package:wowgallery/features/source_host/gallery_regions.dart';
import 'package:wowgallery/features/source_host/gallery_detail_preview.dart';
import 'package:wowgallery/features/source_host/gallery_detail_layout.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';

import 'gallery_card_preview_test.dart'
    show CardRegistry, GifCardRegistry, pictureWork, cardApp, openCard;
import 'gallery_detail_preview_test.dart' show waitForDecodedImage;
import 'gallery_preview_settings_test.dart' show app;
import 'source_host_test.dart' show fixture;

class ContinuityRegistry extends GifCardRegistry {
  ContinuityRegistry(
    super.store, {
    this.imageFile,
    this.supportsComments = false,
  });
  final File? imageFile;
  final bool supportsComments;
  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) {
    if (imageFile == null) {
      return super.media(
        ref,
        hint: hint,
        cancellation: cancellation,
        onProgress: onProgress,
        fresh: fresh,
        expectedMimeType: expectedMimeType,
      );
    }
    reads.add(ref);
    if (cancellation != null) tokens.add(cancellation);
    return Future.value(imageFile);
  }

  final details = <Completer<SourceWork>>[];
  final _acceptedDetails = Expando<bool>();
  final highResolution = <Completer<File>>[];
  int openingHooks = 0;
  bool holdDescription = false;
  final descriptionGate = Completer<void>();
  @override
  Future<SourceDescription> describe(SourceInstance instance) async {
    if (holdDescription) await descriptionGate.future;
    if (supportsComments) {
      return SourceDescription.fromJson({
        'operations': ['getWork', 'comments'],
      });
    }
    return super.describe(instance);
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    if (supportsComments && operation == 'comments') {
      return Future.value({
        'comments': [
          {'id': 'comment', 'text': 'Comment on the long image'},
        ],
      });
    }
    return super.call(id, operation, parameters, cancellation: cancellation);
  }

  @override
  Future<File> mediaForWork(
    SourceWork work,
    AssetRef ref, {
    cancellation,
    bool fresh = false,
  }) {
    if (_acceptedDetails[work] != true) {
      return media(ref, cancellation: cancellation, fresh: fresh);
    }
    final pending = Completer<File>();
    highResolution.add(pending);
    return pending.future;
  }

  @override
  Future<SourceWork> getWork(WorkRef ref, {PluginCancellation? cancellation}) {
    final pending = Completer<SourceWork>();
    details.add(pending);
    return pending.future.then((work) {
      _acceptedDetails[work] = true;
      return work;
    });
  }
}

Future<(ContinuityRegistry, GoRouter)> enterDetails(
  WidgetTester tester, {
  bool? horizontal,
  bool mask = false,
  bool disableAnimations = false,
  SourceWork? work,
  ContinuityRegistry? suppliedRegistry,
  bool fromCard = false,
  bool viaPreview = false,
  bool post = false,
  bool direct = false,
  bool holdDescription = false,
  bool catalog = false,
  bool region = false,
  GalleryWorkSequence? sequence,
}) async {
  final registry =
      suppliedRegistry ?? ContinuityRegistry((await fixture()).store);
  if (disableAnimations) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  addTearDown(registry.disposeCache);
  if (post) await registry.gallery.setDisplay('sample.one', 'layout', 'post');
  if (horizontal != null) {
    await registry.gallery.setDisplay(
      'sample.one',
      'detailLayout',
      horizontal ? 'horizontal' : 'vertical',
    );
  }
  if (mask) {
    await registry.gallery.setDisplay('sample.one', 'restrictedMask', true);
  }
  final container = ProviderContainer(
    overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
  );
  addTearDown(container.dispose);
  final production = container.read(routerProvider);
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Scaffold(
          body: WorkSelectionHost(
            registry: registry,
            scopeKey: 'detail-continuity',
            child: SizedBox(
              width: 350,
              child: CustomScrollView(
                slivers: [
                  if (region)
                    SliverToBoxAdapter(
                      child: GalleryRegion(
                        registry,
                        SourceDescription.fromJson({
                          'presentation': {
                            'work.information': {
                              'blocks': [
                                {
                                  'id': 'more',
                                  'type': 'list',
                                  'dataKey': 'more',
                                },
                              ],
                            },
                          },
                        }),
                        const WorkRef('sample.one', 'parent'),
                        name: 'work.information',
                        entity: {
                          'more': [(work ?? pictureWork()).data],
                        },
                      ),
                    )
                  else if (catalog)
                    SliverToBoxAdapter(
                      child: GalleryCreatorCard(registry, 'sample.one', {
                        'id': 'creator',
                        'name': 'Creator',
                        'previewWorks': [(work ?? pictureWork()).data],
                      }),
                    )
                  else
                    SourceWorkSliver.mixed(
                      registry,
                      [work ?? pictureWork()],
                      previewContextForWork: (ref) =>
                          registry.browseSessionContext(ref.instanceId),
                      onOpening: () => registry.openingHooks++,
                      imageBuilder: fromCard
                          ? null
                          : (_, _) => const SizedBox(height: 120),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      ...production.configuration.routes.whereType<GoRoute>().where(
        (route) => route.path == '/sources/:instance/works/:id',
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(app(registry, const SizedBox(), router: router));
  if (post) {
    await tester.pump();
    await tester.pump();
  } else {
    await tester.pumpAndSettle();
  }
  if (direct) {
    registry.holdDescription = holdDescription;
    unawaited(
      router.push(
        workPath((work ?? pictureWork()).ref),
        extra: GalleryDetailRouteData(sequence: sequence),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    return (registry, router);
  }
  if (fromCard && !viaPreview) {
    // A decoded navigation icon says nothing about the card's flight frame.
    final sourceImages = find.descendant(
      of: catalog
          ? find.byType(GalleryCatalogPreview)
          : find.byType(SourceWorkCard),
      matching: find.byType(RawImage),
    );
    expect(
      await waitForDecodedImage(
        tester,
        until: () => tester
            .widgetList<RawImage>(sourceImages)
            .any((w) => w.image != null),
      ),
      isNull,
    );
    // A slow thumbnail can be decoded but still fully transparent.
    // Tap the visible cover, as required by the capture contract.
    if (work?.type == 'manga') {
      await tester.pump(WowDesignTokens.imageMotion);
    }
    registry.holdDescription = holdDescription;
    await tester.tap(
      catalog
          ? find.byType(GalleryCatalogPreview)
          : post
          ? find.text('Card').first
          : find.byType(SourceWorkCard),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    return (registry, router);
  }
  if (fromCard && viaPreview) {
    expect(await waitForDecodedImage(tester), isNull);
  }
  await tester.longPress(find.byType(SourceWorkCard));
  await tester.pumpAndSettle();
  expect(await waitForDecodedImage(tester), isNull);
  if (work?.assets.length != 1) {
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 800);
    await tester.pumpAndSettle();
    expect(find.text('2 / 2 P'), findsOneWidget);
  }
  // A retained feed thumbnail or a neighbouring page can decode first.
  // Only the selected attachment is allowed to satisfy this handoff.
  final targetPage = work?.assets.length == 1 ? 0 : 1;
  final key = workSelectionKey((work ?? pictureWork()).ref);
  final selected = find.descendant(
    of: find.byKey(ValueKey('deck_anchor_${key}_$targetPage')),
    matching: find.byType(RawImage),
  );
  expect(
    await waitForDecodedImage(
      tester,
      until: () =>
          tester.widgetList<RawImage>(selected).any((w) => w.image != null),
    ),
    isNull,
  );
  await tester.tapAt(
    tester.getCenter(find.byKey(const Key('card-preview-media'))),
  );
  await tester.pump();
  expect(
    find.byKey(const Key('card-preview')).evaluate().isNotEmpty ||
        find.byKey(const Key('detail-held-pixels')).evaluate().isNotEmpty ||
        find.byType(SourceWorkDetail).evaluate().isNotEmpty,
    isTrue,
    reason: 'An intermediate frame must not expose the underlying feed',
  );
  await tester.pump(const Duration(milliseconds: 40));
  return (registry, router);
}

class _HydratingRegistry extends ContinuityRegistry {
  _HydratingRegistry(super.store);
  @override
  Future<SourceWork> getWork(WorkRef ref, {PluginCancellation? cancellation}) {
    final result = super.getWork(ref, cancellation: cancellation);
    if (details.length == 1) details.first.complete(pictureWork(count: 3));
    return result;
  }
}

void main() {
  testWidgets(
    'a late video poster replaces held pixels without fading through the surface',
    (tester) async {
      final registry = CardRegistry((await fixture()).store);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'movie',
        'type': 'video',
        'assets': [
          {
            'id': 'part1',
            'mediaKind': 'video',
            'formatCatalog': true,
            'thumbnailUrl': 'https://example.com/part1.jpg',
          },
        ],
      });
      const retained = Key('held-poster');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryVideoPoster(
              registry,
              work,
              work.assets.single,
              onPlay: () {},
              showPlayControl: false,
              loadingPlaceholder: const ColoredBox(
                key: retained,
                color: Colors.blue,
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(retained), findsOneWidget);
      // SourceImage measures the actual read latency with a Stopwatch.
      await tester.runAsync(
        () => Future<void>.delayed(
          WowDesignTokens.badgeMotion + const Duration(milliseconds: 35),
        ),
      );
      registry.pendingImages.single.complete(
        File('test/fixtures/card_preview_two_frames.gif'),
      );
      await tester.pump();
      expect(await waitForDecodedImage(tester), isNull);
      expect(find.byKey(retained), findsNothing);
      expect(find.byType(ThumbnailReveal), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  // Each route owns a fresh fake transport. Pending GIF decodes from the
  // previous fake clock cannot complete under the next test's clock.
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });
  for (final comments in [false, true]) {
    testWidgets(
      'long vertical image detail reserves distant pages and loads on scroll (comments $comments)',
      (tester) async {
        final work = pictureWork(count: 24);
        final (registry, router) = await enterDetails(
          tester,
          suppliedRegistry: ContinuityRegistry(
            (await fixture()).store,
            supportsComments: comments,
          ),
          work: work,
          horizontal: false,
          direct: true,
        );
        registry.details.single.complete(work);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();
        final position = tester
            .stateList<ScrollableState>(find.byType(Scrollable))
            .map((s) => s.position)
            .firstWhere(
              (p) => p.axis == Axis.vertical && p.maxScrollExtent > 30000,
            );
        final extent = position.maxScrollExtent;
        expect(registry.highResolution.length, inInclusiveRange(1, 4));
        final started = registry.highResolution.length;
        position.jumpTo(1600 * 15.0);
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(registry.highResolution.length, greaterThan(started));
        expect(registry.highResolution.length, lessThan(10));
        expect(position.maxScrollExtent, closeTo(extent, 1));
        expect(
          tester
              .widgetList<SourceImage>(find.byType(SourceImage))
              .any((image) => image.asset?['id'] == 'p15'),
          isTrue,
        );
        router.pop();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('deck hands off an already hydrated image detail once', (
    tester,
  ) async {
    final registry = _HydratingRegistry((await fixture()).store);
    final full = pictureWork(count: 3);
    final cover = SourceWork.fromJson(full.instanceId, {
      ...full.data,
      'assets': full.assets.take(1).toList(),
      'mediaComplete': false,
      'pageCount': 3,
    });
    await enterDetails(
      tester,
      fromCard: true,
      viaPreview: true,
      suppliedRegistry: registry,
      work: cover,
    );
    await tester.pump();
    expect(registry.details, hasLength(1));
    expect(registry.highResolution, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('deck restores its source in the first uncovered frame', (
    tester,
  ) async {
    final registry = ContinuityRegistry((await fixture()).store);
    addTearDown(registry.disposeCache);
    await cardApp(
      tester,
      registry,
      pictureWork(count: 1),
      cover: Image.file(
        File('test/fixtures/card_preview_two_frames.gif'),
        height: 250,
        fit: BoxFit.cover,
      ),
    );
    expect(await waitForDecodedImage(tester), isNull);
    await openCard(tester);
    final overlay = find.byKey(const Key('card-preview'));
    expect(overlay, findsOneWidget);
    await tester.tapAt(const Offset(2, 2));
    for (var i = 0; i < 60 && overlay.evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(overlay, findsNothing);
    expect(
      tester
          .widgetList<Opacity>(
            find.descendant(
              of: find.byType(SourceWorkCard),
              matching: find.byType(Opacity),
            ),
          )
          .map((v) => v.opacity),
      contains(1.0),
    );
    await tester.pumpWidget(const SizedBox());
  });
  for (final horizontal in [true, false]) {
    for (final change in [false, true]) {
      testWidgets(
        'pending image detail keeps reading position horizontal=$horizontal geometry=$change',
        (tester) async {
          final (registry, _) = await enterDetails(
            tester,
            horizontal: horizontal,
            fromCard: true,
          );
          await tester.pump(const Duration(milliseconds: 500));
          ScrollPosition position() => tester
              .stateList<ScrollableState>(find.byType(Scrollable))
              .map((s) => s.position)
              .firstWhere(
                (p) =>
                    p.hasContentDimensions &&
                    p.maxScrollExtent > 0 &&
                    p.axis == (horizontal ? Axis.horizontal : Axis.vertical),
              );
          await tester.dragFrom(
            const Offset(390, 360),
            horizontal ? const Offset(-550, 0) : const Offset(0, -270),
          );
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          final moved = position().pixels;
          expect(moved, greaterThan(200));
          final original = pictureWork();
          registry.details.single.complete(
            SourceWork.fromJson(original.instanceId, {
              ...original.data,
              'title': 'Updated title',
              if (change)
                'assets': [
                  original.assets.first,
                  {...original.assets.last, 'height': 3},
                ],
            }),
          );
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(position().pixels, closeTo(moved, 1));
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
  testWidgets(
    'animation preserves its download across equivalent work rebuilds',
    (tester) async {
      final registry = CardRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      Future<void> show(String id) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SourceAnimation(
              registry,
              SourceWork.fromJson('sample.one', {
                'id': id,
                'assets': [],
                'animation': {
                  'frames': [
                    {'file': '0.png', 'delayMs': 100},
                  ],
                },
              }),
            ),
          ),
        ),
      );
      await show('one');
      await show('one');
      expect(registry.reads, hasLength(1));
      expect(registry.tokens.first.isCancelled, isFalse);
      await show('two');
      expect(registry.reads, hasLength(2));
      expect(registry.tokens.first.isCancelled, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(registry.tokens.last.isCancelled, isTrue);
    },
  );

  testWidgets('image details adapt during a swipe and fade the page number', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final work = SourceWork.fromJson('sample.one', {
      ...pictureWork().data,
      'pageUrl': 'https://example.com/works/card',
      'tags': ['landscape'],
      'assets': [
        {'id': 'tall', 'width': 200, 'height': 400, 'mimeType': 'image/png'},
        {'id': 'wide', 'width': 400, 'height': 200, 'mimeType': 'image/png'},
      ],
    });
    final (registry, _) = await enterDetails(tester, direct: true, work: work);
    registry.details.single.complete(work);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    final pages = find.byType(PageView);
    expect(tester.getSize(pages), const Size(400, 800));
    expect(
      find.byKey(const Key('floating_source_orb')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.more_horiz), findsNothing);
    final links = find.byKey(const ValueKey('detail-link-dock'));
    final back = find.byKey(const ValueKey('detail-floating-back'));
    expect(back.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(back), const Offset(12, 8));
    final initialLinks = tester.getRect(links);
    expect(initialLinks.left, lessThan(24));
    expect(initialLinks.bottom, inInclusiveRange(1068, 1100));
    final badge = find.ancestor(
      of: find.text('1/2'),
      matching: find.byType(AnimatedOpacity),
    );
    expect(tester.widget<AnimatedOpacity>(badge).opacity, 0);

    final gesture = await tester.startGesture(tester.getCenter(pages));
    await gesture.moveBy(const Offset(-40, 0));
    await gesture.moveBy(const Offset(-200, 0));
    await tester.pump();
    expect(tester.getSize(pages).height, inExclusiveRange(200, 800));
    await gesture.up();
    await tester.pump();
    final controller = tester.widget<PageView>(pages).controller!;
    final scrolling = controller.position.isScrollingNotifier;
    for (var frame = 0; scrolling.value && frame < 120; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(scrolling.value, isFalse);
    expect(tester.getSize(pages).width, 400);
    expect(tester.getSize(pages).height, closeTo(200, 1));

    final nextBadge = find.ancestor(
      of: find.text('2/2'),
      matching: find.byType(AnimatedOpacity),
    );
    expect(tester.widget<AnimatedOpacity>(nextBadge).opacity, 1);
    final pageRect = tester.getRect(pages);
    expect(tester.getCenter(find.text('2/2')).dx, pageRect.center.dx);
    expect(
      tester.getBottomLeft(find.text('2/2')).dy,
      lessThan(pageRect.bottom),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<AnimatedOpacity>(nextBadge).opacity, 1);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.widget<AnimatedOpacity>(nextBadge).opacity, 0);
    expect(
      tester.widget<AnimatedOpacity>(nextBadge).duration,
      WowDesignTokens.badgeMotion,
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.getRect(links), initialLinks);
    double left = 0;
    for (final label in [
      'hShareWork205',
      'hCopyLink209',
      'hOpenOriginalWebpage144',
    ]) {
      final button = find.byTooltip(ht(label));
      expect(button, findsOneWidget);
      expect(button.hitTestable(), findsOneWidget);
      final center = tester.getCenter(button);
      expect(initialLinks.contains(center), isTrue);
      expect(center.dx, greaterThan(left));
      left = center.dx;
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long images scroll into work and comment tabs', (tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final work = SourceWork.fromJson('sample.one', {
      ...pictureWork(count: 1).data,
      'assets': [
        {'id': 'long', 'width': 400, 'height': 840, 'mimeType': 'image/png'},
      ],
    });
    final registry = ContinuityRegistry(
      (await fixture()).store,
      supportsComments: true,
    );
    await enterDetails(
      tester,
      direct: true,
      work: work,
      suppliedRegistry: registry,
    );
    registry.details.single.complete(work);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.getSize(find.byType(SourceImage)), const Size(400, 840));
    final comments = find.widgetWithText(Tab, hostLabel('评论'));
    expect(comments.hitTestable(), findsNothing);
    await tester.dragFrom(const Offset(200, 450), const Offset(0, -540));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(comments.hitTestable(), findsOneWidget);
    await tester.tap(comments);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final comment = find.text('Comment on the long image', findRichText: true);
    expect(comment, findsOneWidget);
    expect(tester.getTopLeft(comment).dy, inExclusiveRange(0, 600));
    expect(
      find.byKey(const Key('floating_source_orb')).hitTestable(),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'horizontal drag keeps the detail and a single back returns to the feed',
    (tester) async {
      final work = pictureWork(count: 1);
      final sequence = GalleryWorkSequence(work.instanceId, [
        work.ref,
        const WorkRef('sample.one', 'next'),
      ]);
      final (registry, router) = await enterDetails(
        tester,
        direct: true,
        sequence: sequence,
      );
      registry.details.single.complete(work);
      await tester.pump();
      await tester.pump(WowDesignTokens.sharedElementMotion);
      await tester.fling(
        find.byType(GalleryDetailLayout),
        const Offset(-400, 0),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester
            .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
            .workRef
            .id,
        work.id,
      );
      expect(registry.details, hasLength(1));
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(SourceWorkCard), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final networkFailure in [false, true]) {
    testWidgets(
      'fresh restriction withdraws pixels with description ${networkFailure ? 'failed' : 'pending'}',
      (tester) async {
        final initial = pictureWork(count: 1, rating: 'safe');
        final (registry, router) = await enterDetails(
          tester,
          fromCard: true,
          holdDescription: true,
          mask: true,
          work: initial,
        );
        final detail = tester.widget<SourceWorkDetail>(
          find.byType(SourceWorkDetail),
        );
        if (networkFailure) {
          registry.descriptionGate.completeError(
            const PluginExecutionException('offline', code: 'network'),
          );
          await tester.pump();
        }
        registry.details.single.complete(
          SourceWork.fromJson(initial.instanceId, {
            ...initial.data,
            'rating': 'explicit',
          }),
        );
        await tester.pump();
        await tester.pump();
        expect(detail.transition!.origin.image, isNull);
        expect(find.byKey(const Key('detail-held-pixels')), findsNothing);
        // The route is translucent during flight. Releasing the painter must
        // not reveal the old "safe" thumbnail underneath or after a pop.
        final source = find.descendant(
          of: find.byType(SourceWorkCard),
          matching: find.byType(GalleryRestrictedPreview),
        );
        void expectMaskedOrigin() {
          expect(source, findsOneWidget);
          expect(
            find.descendant(of: source, matching: find.byType(RawImage)),
            findsNothing,
          );
          expect(
            find.descendant(
              of: source,
              matching: find.byIcon(Icons.visibility_off_outlined),
            ),
            findsOneWidget,
          );
        }

        expectMaskedOrigin();
        if (!networkFailure) registry.descriptionGate.complete();
        await tester.pump();
        router.pop();
        await tester.pumpAndSettle();
        expectMaskedOrigin();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'plugin list cards reuse their visible image when opening details',
    (tester) async {
      final (_, _) = await enterDetails(tester, fromCard: true, region: true);
      expect(
        tester
            .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
            .transition,
        isNotNull,
      );
      expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'late detail denial after description network failure still withdraws pixels',
    (tester) async {
      final (registry, _) = await enterDetails(
        tester,
        fromCard: true,
        holdDescription: true,
      );
      final detail = tester.widget<SourceWorkDetail>(
        find.byType(SourceWorkDetail),
      );
      registry.descriptionGate.completeError(
        const PluginExecutionException('offline', code: 'network'),
      );
      await tester.pump();
      await tester.pump();
      expect(detail.transition!.origin.image, isNotNull);
      registry.details.single.completeError(
        const PluginExecutionException('denied', code: 'forbidden'),
      );
      await tester.pump();
      await tester.pump();
      expect(detail.transition!.origin.image, isNull);
      expect(find.byKey(const Key('detail-held-pixels')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'detail denial withdraws held pixels while description is still pending',
    (tester) async {
      final (registry, _) = await enterDetails(
        tester,
        fromCard: true,
        holdDescription: true,
      );
      final detail = tester.widget<SourceWorkDetail>(
        find.byType(SourceWorkDetail),
      );
      registry.details.single.completeError(
        const PluginExecutionException('denied', code: 'forbidden'),
      );
      await tester.pump();
      await tester.pump();
      expect(detail.transition!.origin.image, isNull);
      expect(find.byKey(const Key('detail-held-pixels')), findsNothing);
      registry.descriptionGate.completeError(
        const PluginExecutionException('late network', code: 'network'),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'catalog thumbnails hand displayed pixels into the production detail route',
    (tester) async {
      final (registry, _) = await enterDetails(
        tester,
        fromCard: true,
        catalog: true,
      );
      final detail = tester.widget<SourceWorkDetail>(
        find.byType(SourceWorkDetail),
      );
      expect(detail.transition, isNotNull);
      expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
      expect(registry.details, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'detail and description reads overlap without publishing partial actions',
    (tester) async {
      final (registry, _) = await enterDetails(
        tester,
        direct: true,
        holdDescription: true,
      );
      expect(
        registry.details,
        hasLength(1),
        reason: 'Detail must start before description finishes',
      );
      registry.details.single.complete(pictureWork(count: 1));
      await tester.pump();
      expect(registry.highResolution, isEmpty);
      registry.descriptionGate.complete();
      await tester.pump();
      await tester.pump();
      expect(registry.highResolution, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('an ID-only detail entry fades without moving the layout', (
    tester,
  ) async {
    final (registry, _) = await enterDetails(tester, direct: true);
    final detail = find.byType(SourceWorkDetail);
    final fades = tester.widgetList<FadeTransition>(
      find.ancestor(of: detail, matching: find.byType(FadeTransition)),
    );
    expect(
      fades.any(
        (opacity) => opacity.opacity.value > 0 && opacity.opacity.value < 1,
      ),
      true,
    );
    final position = tester.getTopLeft(detail);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getTopLeft(detail), position);
    expect(registry.details, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'post text opens details from the currently displayed attachment',
    (tester) async {
      final (registry, router) = await enterDetails(
        tester,
        fromCard: true,
        post: true,
        work: pictureWork(count: 1),
      );
      final detail = tester.widget<SourceWorkDetail>(
        find.byType(SourceWorkDetail),
      );
      expect(detail.transition, isNotNull);
      expect(detail.transition!.assetId, 'p0');
      expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
      expect(registry.openingHooks, 1);
      final sourcePixels = find
          .descendant(
            of: find.byType(SourceWorkCard, skipOffstage: false),
            matching: find.byType(RawImage, skipOffstage: false),
          )
          .first;
      final sourceOpacity = tester.widgetList<Opacity>(
        find.ancestor(
          of: sourcePixels,
          matching: find.byType(Opacity, skipOffstage: false),
        ),
      );
      expect(
        sourceOpacity.any((opacity) => opacity.opacity == 0),
        true,
        reason: 'A moving image must not leave a second painted copy behind',
      );
      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      final returnedOpacity = tester.widgetList<Opacity>(
        find.ancestor(
          of: sourcePixels,
          matching: find.byType(Opacity, skipOffstage: false),
        ),
      );
      expect(
        returnedOpacity.every((opacity) => opacity.opacity == 1),
        true,
        reason: 'Returning during the flight must restore the source image',
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'ordinary card opens details with its displayed pixels before fresh data',
    (tester) async {
      final (registry, _) = await enterDetails(tester, fromCard: true);
      final detail = tester.widget<SourceWorkDetail>(
        find.byType(SourceWorkDetail),
      );
      expect(detail.transition, isNotNull);
      expect(detail.transition!.origin.image, isNotNull);
      expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
      expect(registry.details, hasLength(1));
      expect(
        registry.highResolution,
        isEmpty,
        reason: 'List pixels never authorize detail media',
      );
      expect(registry.openingHooks, 1);
      await tester.pumpWidget(const SizedBox());
      expect(detail.transition!.origin.image, isNull);
    },
  );
  Future<File> makeCover(WidgetTester tester, int width, int height) async {
    return (await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp(
        'detail-continuity-ratio-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..color = Colors.blue,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final file = await File(
        '${directory.path}/landscape.png',
      ).writeAsBytes(bytes.buffer.asUint8List());
      image.dispose();
      picture.dispose();
      return file;
    }))!;
  }

  testWidgets(
    'unknown fresh dimensions keep the decoded landscape ratio through loading and failure',
    (tester) async {
      final file = await makeCover(tester, 640, 320);
      final work = pictureWork(count: 1);
      final unknown = SourceWork.fromJson(work.instanceId, {
        ...work.data,
        'assets': [
          {...work.assets.single, 'width': 0, 'height': 0},
        ],
      });
      final supplied = ContinuityRegistry(
        (await fixture()).store,
        imageFile: file,
      );
      final (registry, _) = await enterDetails(
        tester,
        work: unknown,
        suppliedRegistry: supplied,
      );
      final held = find.byKey(const Key('detail-held-pixels'));
      expect(tester.getSize(held).aspectRatio, 2);
      registry.details.single.complete(unknown);
      await tester.pump();
      await tester.pump();
      expect(
        tester.getSize(held).aspectRatio,
        2,
        reason: 'Pending natural-size media must keep the decoded ratio',
      );
      registry.highResolution.single.completeError(
        const PluginExecutionException('offline', code: 'network'),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.getSize(held).aspectRatio, 2);
      final visual = tester
          .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
          .transition!;
      await tester.pump(WowDesignTokens.sharedElementMotion);
      await tester.tap(find.byKey(const Key('detail-held-retry')));
      await tester.pump();
      registry.highResolution.last.complete(file);
      expect(
        await waitForDecodedImage(tester, until: () => held.evaluate().isEmpty),
        isNull,
      );
      expect(visual.origin.image, isNull);
      expect(visual.aspectRatio(unknown.assets.single), 2);
      final selected = find.byWidgetPredicate(
        (widget) => widget is SourceImage && widget.ref.id == 'p0',
      );
      expect(tester.getSize(selected).aspectRatio, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('manga revokes the retained cover on late denial', (
    tester,
  ) async {
    final base = pictureWork(count: 1);
    final book = SourceWork.fromJson(base.instanceId, {
      ...base.data,
      'type': 'manga',
      'mediaComplete': false,
      'assets': [
        {...base.assets.single, 'id': 'cover'},
      ],
    });
    final (registry, _) = await enterDetails(
      tester,
      work: book,
      fromCard: true,
    );
    await tester.pump(const Duration(milliseconds: 450));
    final visual = tester
        .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
        .transition!;
    final held = find.byKey(const Key('detail-held-pixels'));
    expect(held, findsOneWidget);
    registry.details.single.completeError(
      const PluginExecutionException('denied', code: 'forbidden'),
    );
    await tester.pump();
    await tester.pump();
    expect(visual.origin.image, isNull);
    expect(held, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final wide in [true, false]) {
    testWidgets(
      'manga keeps every cover pixel across the chapter swap (wide $wide)',
      (tester) async {
        final file = await makeCover(
          tester,
          wide ? 600 : 150,
          wide ? 150 : 600,
        );
        final base = pictureWork(count: 1);
        final book = SourceWork.fromJson(base.instanceId, {
          ...base.data,
          'type': 'manga',
          'mediaComplete': false,
          'assets': [
            {...base.assets.single, 'id': 'cover'},
          ],
        });
        final (registry, _) = await enterDetails(
          tester,
          work: book,
          suppliedRegistry: ContinuityRegistry(
            (await fixture()).store,
            imageFile: file,
          ),
          fromCard: true,
        );
        final visual = tester
            .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
            .transition!;
        final captured = visual.origin.image!;
        final slot = find.byKey(const ValueKey('manga-cover-slot'));
        final aspect = captured.width / captured.height;
        expect(aspect, closeTo(wide ? 4 : 0.25, .01));
        final frame = find.descendant(
          of: slot,
          matching: find.byType(GalleryPreviewFrame),
        );
        final bounds = tester.getRect(frame);
        expect(bounds.size.aspectRatio, closeTo(aspect, .01));
        expect(
          bounds.height,
          lessThanOrEqualTo(tester.getSize(slot).width / .55 + .01),
        );
        void unchanged() {
          expect(tester.getRect(frame), bounds);
          final painted = tester.widget<RawImage>(
            find.descendant(of: slot, matching: find.byType(RawImage)),
          );
          expect(painted.image, same(captured));
          expect(painted.fit, BoxFit.contain);
        }

        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump();
        unchanged();
        registry.details.single.complete(
          SourceWork.fromJson(base.instanceId, {
            ...book.data,
            'creator': {'name': 'Studio'},
            'pageUrl': 'https://example.invalid/book',
            'extensions': {
              'chapters': [
                {'id': 'next', 'title': 'Next'},
              ],
            },
            'assets': [
              {...base.assets.single, 'id': 'p1'},
              ...book.assets,
            ],
          }),
        );
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 8));
          unchanged();
        }
        expect(find.byKey(const ValueKey('manga-detail')), findsOneWidget);
        expect(registry.reads.every((r) => r.id == 'cover'), isTrue);
        expect(find.byType(AppBar), findsNothing);
        final back = find.byKey(const ValueKey('detail-floating-back'));
        final dock = find.byKey(const ValueKey('detail-link-dock'));
        expect(tester.getRect(back).bottom, lessThan(bounds.top));
        expect(tester.getRect(back).left, 12);
        expect(tester.getRect(dock).left, 12);
        expect(
          tester.widget<WowCreatorTile>(find.byType(WowCreatorTile)).variant,
          WowCreatorTileVariant.detailRow,
        );
        await tester.tap(back);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 18));
        expect(visual.returning!.bounds, bounds);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpWidget(const SizedBox());
        expect(visual.origin.image, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final early in [false, true]) {
    testWidgets('manga declared cover survives handoff (early $early)', (
      tester,
    ) async {
      final base = pictureWork(count: 2);
      final book = SourceWork.fromJson(base.instanceId, {
        ...base.data,
        'type': 'manga',
        'mediaComplete': false,
        'extensions': {
          'coverAssetId': 'jacket',
          'chapters': [
            {'id': 'one', 'title': 'Chapter'},
          ],
        },
        'assets': [
          {...base.assets.first, 'id': 'page1'},
          {...base.assets.last, 'id': 'jacket'},
        ],
      });
      final (registry, router) = await enterDetails(
        tester,
        work: book,
        fromCard: true,
      );
      expect(registry.reads.first.id, 'jacket');
      final slot = find.byKey(const ValueKey('manga-cover-slot'));
      final target = tester.getRect(slot);
      if (early) registry.details.single.complete(book);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 210));
      final flight = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<GalleryPreviewFlight>()
          .single;
      expect(flight.endRadius, 14);
      expect(flight.lastPaintedBounds, isNotNull);
      expect(
        (flight.lastPaintedBounds!.center - target.center).distance,
        lessThan(30),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      if (!early) {
        registry.details.single.complete(
          SourceWork.fromJson(book.instanceId, {
            ...book.data,
            'mediaComplete': true,
            'extensions': {},
            'assets': [book.assets.first],
          }),
        );
        await tester.pump();
        await tester.pump();
      }
      expect(tester.getRect(slot), target);
      final image = find.descendant(
        of: slot,
        matching: find.byType(SourceImage),
      );
      expect(tester.widget<SourceImage>(image).ref.id, 'jacket');
      expect(tester.widget<SourceImage>(image).fadeSlowThumbnail, isFalse);
      final saved = tester
          .widget<WorkLibraryActions>(find.byType(WorkLibraryActions))
          .work;
      expect(saved.extensions['coverAssetId'], 'jacket');
      if (!early) expect(saved.assets.single['id'], 'page1');
      expect(
        tester
            .widgetList<Opacity>(
              find.descendant(of: slot, matching: find.byType(Opacity)),
            )
            .where((o) => o.opacity == 0),
        isEmpty,
      );
      expect(
        await waitForDecodedImage(
          tester,
          until: () => tester
              .widgetList<RawImage>(
                find.descendant(of: slot, matching: find.byType(RawImage)),
              )
              .any((i) => i.image != null),
        ),
        isNull,
      );
      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 28));
      final back = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<GalleryPreviewFlight>()
          .single;
      expect(back.startRadius, 14);
      expect(
        (back.lastPaintedBounds!.center - target.center).distance,
        lessThan(45),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for (final width in [340.0, 390.0, 840.0]) {
    testWidgets('manga cover keeps the same landing position at $width dp', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final sample = pictureWork(count: 1);
      final book = SourceWork.fromJson(sample.instanceId, {
        ...sample.data,
        'type': 'manga',
        'mediaComplete': false,
        'extensions': {
          'chapters': [
            {'id': 'one', 'title': 'Chapter'},
          ],
        },
      });
      final (registry, router) = await enterDetails(
        tester,
        work: book,
        fromCard: true,
      );
      final slot = find.byKey(const ValueKey('manga-cover-slot'));
      final preview = tester.getRect(slot);
      expect(preview.top, lessThan(160));
      expect(preview.width, width >= 800 ? 174 : 116);
      final flight = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .whereType<GalleryPreviewFlight>()
          .single;
      expect(flight.lastPaintedBounds, isNotNull);
      await tester.pump(const Duration(milliseconds: 350));
      registry.details.single.complete(book);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('manga-detail')), findsOneWidget);
      expect(tester.getRect(slot), preview);
      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('reversing a partial entry retraces the painted rectangle', (
    tester,
  ) async {
    final (_, router) = await enterDetails(tester, fromCard: true);
    Rect bounds() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<GalleryPreviewFlight>()
        .single
        .lastPaintedBounds!;
    final early = bounds();
    await tester.pump(const Duration(milliseconds: 64));
    final before = bounds();
    expect(before, isNot(early));
    router.pop();
    await tester.pump();
    expect(bounds(), before);
    await tester.pump(const Duration(milliseconds: 64));
    expect((bounds().center - early.center).distance, lessThan(1));
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'fresh geometry cannot teleport the image at the same animation time',
    (tester) async {
      final (registry, _) = await enterDetails(tester);
      GalleryPreviewFlight flight() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .whereType<GalleryPreviewFlight>()
          .single;
      final before = flight().lastPaintedBounds!;
      final work = pictureWork();
      registry.details.single.complete(
        SourceWork.fromJson(work.instanceId, {
          ...work.data,
          'assets': [
            for (final asset in work.assets)
              {...asset, 'width': 4, 'height': 1},
          ],
        }),
      );
      await tester.pump();
      await tester.pump();
      expect(
        flight().lastPaintedBounds,
        before,
        reason:
            'Fresh target geometry must retarget from the last painted image, not restart its interpolation',
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'covered details release retained pixels and cannot revive them',
    (tester) async {
      final (registry, _) = await enterDetails(tester);
      final state = tester.element(find.byType(SourceWorkDetail));
      Navigator.of(state).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Covered')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(
        tester
            .widget<SourceWorkDetail>(
              find.byType(SourceWorkDetail, skipOffstage: false),
            )
            .transition!
            .origin
            .image,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
      expect(registry.leases, 0);
    },
  );

  testWidgets('background releases held pixels before another frame', (
    tester,
  ) async {
    final (registry, _) = await enterDetails(tester);
    final transition = tester
        .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
        .transition!;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(transition.origin.image, isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byKey(const Key('detail-held-pixels')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(registry.leases, 0);
  });

  testWidgets(
    'pending fresh detail can fail and retry while pixels stay visible',
    (tester) async {
      final (registry, _) = await enterDetails(tester);
      registry.details.single.completeError(
        const PluginExecutionException('offline', code: 'network'),
      );
      await tester.pump();
      await tester.pump(WowDesignTokens.sharedElementMotion);
      expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byType(SourceFailure),
        300,
        scrollable: find
            .descendant(
              of: find.byType(SourceWorkDetail),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pump();
      tester.widget<SourceFailure>(find.byType(SourceFailure)).retry!();
      await tester.pump();
      await tester.pump();
      expect(registry.details, hasLength(2));
      expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'back during the flight removes popup and late detail cannot reopen it',
    (tester) async {
      final (registry, router) = await enterDetails(tester);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(SourceWorkCard), findsOneWidget);
      expect(find.byKey(const Key('card-preview')), findsNothing);
      registry.details.single.complete(pictureWork());
      await tester.pump();
      expect(registry.highResolution, isEmpty);
      expect(registry.leases, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final horizontal in [false, true]) {
    testWidgets(
      'fresh reordered attachments keep the tapped image (${horizontal ? 'horizontal' : 'vertical'})',
      (tester) async {
        final (registry, router) = await enterDetails(
          tester,
          horizontal: horizontal,
        );
        final old = pictureWork();
        final fresh = SourceWork.fromJson(old.instanceId, {
          ...old.data,
          'assets': old.assets.reversed.toList(),
        });
        registry.details.single.complete(fresh);
        await tester.pump();
        await tester.pump();
        await tester.pump(WowDesignTokens.sharedElementMotion);
        final held = find.byKey(const Key('detail-held-pixels'));
        expect(held, findsOneWidget);
        final bounds = tester.getRect(held);
        expect(
          bounds.intersect(const Rect.fromLTWH(0, 0, 800, 600)).height,
          greaterThan(200),
        );
        if (horizontal) {
          expect(
            tester.widget<PageView>(find.byType(PageView)).controller!.page,
            0,
          );
        }
        router.pop();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('card-preview')), findsNothing);
        expect(find.byType(SourceWorkCard), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'unknown dimensions use decoded aspect ratio without an invalid first frame',
    (tester) async {
      final work = pictureWork();
      final unknown = SourceWork.fromJson(work.instanceId, {
        ...work.data,
        'assets': [
          for (final asset in work.assets) {...asset, 'width': 0, 'height': 0},
        ],
      });
      final (registry, _) = await enterDetails(tester, work: unknown);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(registry.leases, 0);
    },
  );

  testWidgets(
    'account invalidation retires the flight and late details cannot revive it',
    (tester) async {
      final (registry, _) = await enterDetails(tester);
      await registry.invalidateAccount('sample.one');
      await tester.pump();
      registry.details.single.complete(pictureWork());
      await tester.pump();
      await tester.pump(WowDesignTokens.sharedElementMotion);
      expect(find.byKey(const Key('detail-held-pixels')), findsNothing);
      expect(registry.highResolution, isEmpty);
      expect(find.byType(SourceFailure), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(registry.leases, 0);
    },
  );

  testWidgets('reduced motion enters details directly and releases popup', (
    tester,
  ) async {
    final (registry, router) = await enterDetails(
      tester,
      disableAnimations: true,
    );
    expect(find.byType(SourceWorkDetail), findsOneWidget);
    expect(find.byKey(const Key('card-preview')), findsNothing);
    expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(SourceWorkCard), findsOneWidget);
    expect(registry.leases, 0);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('fresh restricted metadata withdraws flying pixels immediately', (
    tester,
  ) async {
    final (registry, _) = await enterDetails(tester);
    await registry.gallery.setDisplay('sample.one', 'restrictedMask', true);
    // This changes the setting after capture and exercises immediate revocation.
    await tester.pump();
    expect(find.byKey(const Key('detail-held-pixels')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('fresh restriction overrides a safe preview during the flight', (
    tester,
  ) async {
    final (registry, _) = await enterDetails(tester, mask: true);
    // The mask was enabled before capture; the list response had no restricted rating.
    registry.details.single.complete(pictureWork(rating: 'explicit'));
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.visibility_off_outlined), findsWidgets);
    final flights = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((widget) => widget.painter)
        .whereType<GalleryPreviewFlight>();
    expect(
      flights.every((flight) => flight.lastPaintedBounds == null),
      isTrue,
      reason: 'The flight must obey the newly accepted restriction',
    );
    expect(find.byKey(const Key('detail-held-pixels')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'network image failure retains pixels and allows retry until a real frame',
    (tester) async {
      final (registry, _) = await enterDetails(tester);
      registry.details.single.complete(pictureWork());
      await tester.pump();
      await tester.pump();
      await tester.pump(WowDesignTokens.sharedElementMotion);
      expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
      final detailReads = registry.highResolution.length;
      registry.highResolution.last.completeError(
        const PluginExecutionException('offline', code: 'network'),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('detail-held-pixels')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('detail-held-retry')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('detail-held-retry')));
      await tester.pump();
      expect(registry.highResolution, hasLength(detailReads + 1));
      registry.highResolution.last.complete(
        File('test/fixtures/card_preview_two_frames.gif'),
      );
      expect(
        await waitForDecodedImage(
          tester,
          until: () =>
              find.byKey(const Key('detail-held-pixels')).evaluate().isEmpty,
        ),
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'preview hands current pixels to details without returning to feed',
    (tester) async {
      final (registry, _) = await enterDetails(tester);
      expect(registry.openingHooks, 1);
      expect(
        find.byKey(const Key('card-preview'), skipOffstage: false),
        findsNothing,
        reason: 'The deck must be removed before entering detail',
      );
      expect(
        find.byType(SourceWorkDetail),
        findsOneWidget,
        reason: 'Details must enter directly, without a reverse flight',
      );
      expect(registry.details, hasLength(1));
      expect(
        find
            .byType(RawImage)
            .evaluate()
            .any((element) => (element.widget as RawImage).image != null),
        isTrue,
        reason: 'Displayed pixels must survive pending fresh getWork',
      );
      expect(registry.tokens.every((token) => token.isCancelled), isTrue);
      await tester.pumpWidget(const SizedBox());
      for (final pending in registry.details) {
        pending.complete(pictureWork());
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
