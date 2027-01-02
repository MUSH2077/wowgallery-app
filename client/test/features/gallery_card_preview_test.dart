import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/gallery_video.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'source_host_test.dart' show fixture, FixtureRegistry;
import 'gallery_detail_preview_test.dart' show waitForDecodedImage;
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/features/source_host/gallery_detail_preview.dart';
import 'package:wowgallery/features/source_host/work_selection_overlay.dart';
import 'package:wowgallery/core/network/system_proxy.dart';

class CardRegistry extends FixtureRegistry {
  CardRegistry(super.store);
  final reads = <AssetRef>[];
  final tokens = <CancelToken>[];
  SourceWork? complete;
  Completer<Map<String, dynamic>>? pendingDetail;
  PluginCancellation? detailToken;
  final pendingImages = <Completer<File>>[];
  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) {
    reads.add(ref);
    if (cancellation != null) tokens.add(cancellation);
    final pending = Completer<File>();
    pendingImages.add(pending);
    return pending.future;
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'getWork') {
      detailToken = cancellation;
      return pendingDetail?.future ?? complete!.data;
    }
    return super.call(id, op, args, cancellation: cancellation);
  }
}

class DeviceCardRegistry extends CardRegistry {
  DeviceCardRegistry(super.store);

  @override
  SourceDescription? cachedDescription(String id) =>
      SourceDescription.fromJson({
        'auth': {'kind': 'permission'},
        'presentation': {
          'workDetail': {'preset': 'photo_inspector'},
        },
      });
}

class DisabledActionRegistry extends CardRegistry {
  DisabledActionRegistry(super.store, {this.actionEnabled = false});
  final bool actionEnabled;
  @override
  SourceDescription? cachedDescription(String id) =>
      SourceDescription.fromJson({
        'operations': ['browse'],
        'interactions': [
          {
            'id': 'repost',
            'label': 'Repost',
            'scope': 'work',
            'read': 'getWork',
            'operation': 'repost',
            'stateKey': 'isReposted',
            'enabled': actionEnabled,
          },
        ],
      });
}

class GifCardRegistry extends CardRegistry {
  GifCardRegistry(super.store);
  int leases = 0;
  @override
  CacheLease retainMedia(File file) {
    leases++;
    return CacheLease(() => leases--);
  }

  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) {
    final result = super.media(ref, hint: hint, cancellation: cancellation);
    pendingImages.last.complete(
      File('test/fixtures/card_preview_two_frames.gif'),
    );
    return result;
  }
}

class LateImageRegistry extends CardRegistry {
  LateImageRegistry(super.store, this.pending, this.observer);
  final Completer<File> pending;
  final GifCardRegistry observer;
  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) => pending.future;
  @override
  CacheLease retainMedia(File file) => observer.retainMedia(file);
}

SourceWork pictureWork({String? rating, int count = 2}) =>
    SourceWork.fromJson('sample.one', {
      'id': 'card',
      'title': 'Card',
      'rating': rating,
      'assets': [
        for (var i = 0; i < count; i++)
          {'id': 'p$i', 'width': 1, 'height': 2, 'mimeType': 'image/png'},
      ],
    });
Future<void> cardApp(
  WidgetTester tester,
  CardRegistry registry,
  SourceWork work, {
  VoidCallback? open,
  GlobalKey<NavigatorState>? navigator,
  Widget? cover,
  bool disableAnimations = false,
  double scale = 1,
  WorkSelectionController? selection,
  ValueChanged<GalleryDetailRouteData>? navigate,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
      child: MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: disableAnimations,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: WorkSelectionHost(
            registry: registry,
            scopeKey: 'card-test',
            controller: selection,
            child: SizedBox(
              width: 350,
              child: SourceWorkCard(
                registry,
                work,
                imageOverride: cover ?? const SizedBox(height: 120),
                onOpen: open,
                onDetailNavigate: navigate,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> openCard(WidgetTester tester) async {
  await tester.longPress(find.byType(SourceWorkCard));
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 560));
  await tester.pump();
}

Future<void> closeCard(WidgetTester tester) async {
  await tester.tapAt(const Offset(2, 2));
  await tester.pumpAndSettle();
}

Finder deckImage(String work, String asset, {String quality = 'thumbnail'}) =>
    find.descendant(
      of: find.byKey(const Key('selection-stack-preview')),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SourceImage &&
            widget.ref.work.id == work &&
            widget.ref.id == asset &&
            widget.ref.quality == quality,
      ),
    );

void main() {
  testWidgets(
    'cached cards wait for their pending repair before showing retry',
    (tester) async {
      final registry = CardRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      var requests = 0;
      Widget card(bool waiting) => MaterialApp(
        home: ThumbnailRecoveryScope(
          pending: (_) => waiting,
          request: (_) => requests++,
          child: SourceImage(
            registry: registry,
            ref: AssetRef(pictureWork().ref, 'p0', quality: 'thumbnail'),
            asset: const {'id': 'p0'},
            loadingPlaceholder: const Text('waiting for live page'),
            failure: const Text('retry now'),
          ),
        ),
      );
      await tester.pumpWidget(card(true));
      registry.pendingImages.single.completeError(
        const FormatException('missing resource'),
      );
      await tester.pump();
      expect(requests, 1);
      expect(find.text('waiting for live page'), findsOneWidget);
      expect(find.text('retry now'), findsNothing);
      await tester.pumpWidget(card(false));
      expect(find.text('retry now'), findsOneWidget);
      expect(requests, 1);
      expect(registry.reads, hasLength(1));
    },
  );
  testWidgets(
    'live thumbnail hint repairs failed cached card without rebuilding a healthy image',
    (tester) async {
      final registry = CardRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      Widget card(String? url) => MaterialApp(
        home: SourceImage(
          registry: registry,
          ref: AssetRef(pictureWork().ref, 'p0', quality: 'thumbnail'),
          asset: {'id': 'p0', if (url != null) 'thumbnailUrl': url},
          failure: const Text('thumbnail failed'),
        ),
      );
      await tester.pumpWidget(card(null));
      registry.pendingImages.single.completeError(
        const FormatException('missing media address'),
      );
      await tester.pump();
      expect(find.text('thumbnail failed'), findsOneWidget);
      await tester.pumpWidget(card(null));
      expect(registry.reads, hasLength(1));
      await tester.pumpWidget(card('https://example.com/fresh.jpg'));
      expect(registry.reads, hasLength(2));
      registry.pendingImages.last.complete(
        File('test/fixtures/card_preview_two_frames.gif'),
      );
      expect(await waitForDecodedImage(tester), isNull);
      await tester.pumpWidget(card('https://example.com/fresher.jpg'));
      expect(registry.reads, hasLength(2));
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('browse artwork bounds decode in both display dimensions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    final registry = CardRegistry((await fixture()).store);
    addTearDown(registry.disposeCache);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 144,
              child: SourceArtwork(
                registry,
                pictureWork(count: 1),
                quality: 'original',
              ),
            ),
          ),
        ),
      ),
    );
    final image = tester.widget<SourceImage>(find.byType(SourceImage));
    expect(image.ref.quality, 'original');
    expect(image.cacheWidth, 320);
    expect(image.cacheHeight, 576);
  });

  testWidgets('a device gallery photo opens directly in the media viewer', (
    tester,
  ) async {
    final registry = DeviceCardRegistry((await fixture()).store);
    addTearDown(registry.disposeCache);
    final navigation = GlobalKey<NavigatorState>();
    await cardApp(
      tester,
      registry,
      pictureWork(count: 1),
      navigator: navigation,
    );
    await tester.tap(find.byType(SourceWorkCard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byType(SourceMediaViewer),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(SnackBar),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data)
          .join(' '),
    );
    navigation.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(SourceWorkCard), findsOneWidget);
  });

  testWidgets('a device gallery video opens straight in the player', (
    tester,
  ) async {
    final registry = DeviceCardRegistry((await fixture()).store);
    addTearDown(registry.disposeCache);
    final navigation = GlobalKey<NavigatorState>();
    final video = SourceWork.fromJson('sample.one', {
      'id': 'local-video',
      'title': 'Local video',
      'assets': [
        {
          'id': 'local-video',
          'mediaKind': 'video',
          'mimeType': 'video/mp4',
          'variants': [
            {
              'id': 'original',
              'mimeType': 'video/mp4',
              'purposes': ['playback'],
            },
          ],
        },
      ],
    });
    await cardApp(tester, registry, video, navigator: navigation);
    await tester.tap(find.byType(SourceWorkCard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.widget<GalleryVideo>(find.byType(GalleryVideo)).autoPlay,
      isTrue,
    );
    navigation.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(SourceWorkCard), findsOneWidget);
  });

  testWidgets(
    'stationary long release skips the capsule and can enter selection',
    (tester) async {
      final registry = CardRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      await cardApp(tester, registry, pictureWork(count: 1));
      final hold = await tester.startGesture(
        tester.getCenter(find.byType(SourceWorkCard)),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const Key('selection_stack_capsule')), findsNothing);
      expect(find.byKey(const Key('selection-stack-preview')), findsNothing);
      await hold.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('selection-stack-preview')), findsOneWidget);
      expect(find.byKey(const Key('selection_stack_capsule')), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byKey(const Key('card-preview-open')), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(
        find.byKey(const Key('selection_preview_continue_multi')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('selection_stack_capsule')), findsOneWidget);
    },
  );

  testWidgets(
    'direct deck opens the selected asset while its image is pending',
    (tester) async {
      final registry = CardRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      GalleryDetailRouteData? opened;
      await cardApp(
        tester,
        registry,
        pictureWork(count: 3),
        navigate: (data) => opened = data,
      );
      await openCard(tester);
      expect(find.text('1 / 3 P'), findsOneWidget);
      expect(
        registry.reads.map((read) => read.id).toSet(),
        containsAll(['p0', 'p1', 'p2']),
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 800);
      await tester.pumpAndSettle();
      expect(find.text('2 / 3 P'), findsOneWidget);
      await tester.tap(find.byType(PageView));
      await tester.pumpAndSettle();
      expect(opened?.initialAssetId, 'p1');
      expect(find.byKey(const Key('selection_stack_capsule')), findsNothing);
      expect(
        registry.tokens,
        everyElement(predicate<CancelToken>((token) => token.isCancelled)),
      );
    },
  );

  testWidgets(
    'late details fan pages out of a stable cover without a spinner',
    (tester) async {
      final registry = CardRegistry((await fixture()).store)
        ..pendingDetail = Completer<Map<String, dynamic>>();
      addTearDown(registry.disposeCache);
      final complete = pictureWork(count: 3);
      final cover = SourceWork.fromJson(complete.instanceId, {
        ...complete.data,
        'assets': complete.assets.take(1).toList(),
        'mediaComplete': false,
      });
      await cardApp(tester, registry, cover);
      final hold = await tester.startGesture(
        tester.getCenter(find.byType(SourceWorkCard)),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(registry.detailToken, isNotNull);
      await hold.up();
      await tester.pumpAndSettle();
      final media = find.byKey(const Key('card-preview-media'));
      final before = tester.getRect(media);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      registry.pendingDetail!.complete(complete.data);
      await tester.pumpAndSettle();
      expect(find.text('1 / 3 P'), findsOneWidget);
      expect(tester.getRect(media), before);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await closeCard(tester);
    },
  );

  for (final direct in [true, false]) {
    testWidgets('horizontal deck swipe keeps both thumbnails direct=$direct', (
      tester,
    ) async {
      final registry = CardRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      final selection = WorkSelectionController();
      addTearDown(selection.dispose);
      final work = pictureWork(count: direct ? 3 : 1);
      final other = SourceWork.fromJson(work.instanceId, {
        ...work.data,
        'id': 'other',
      });
      await cardApp(tester, registry, work, selection: selection);

      if (direct) {
        await openCard(tester);
      } else {
        selection.selectAll([work, other]);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('selection_stack_capsule')));
        await tester.pumpAndSettle();
      }

      final first = deckImage('card', 'p0');
      final second = direct
          ? deckImage('card', 'p1')
          : deckImage('other', 'p0');
      final upgraded = deckImage('card', 'p0', quality: 'medium');
      final firstState = tester.state(first);
      final secondState = tester.state(second);
      final upgradedState = tester.state(upgraded);
      final drag = await tester.startGesture(
        tester.getCenter(find.byType(PageView)),
      );
      await drag.moveBy(const Offset(-40, 0));
      await tester.pump();
      expect(tester.state(upgraded), same(upgradedState));
      await drag.moveBy(const Offset(-450, 0));
      await tester.pump();

      // Crossing the active index must not re-create either media subtree.
      expect(tester.state(first), same(firstState));
      expect(tester.state(second), same(secondState));
      await drag.up();
      await tester.pumpAndSettle();
      final back = await tester.startGesture(
        tester.getCenter(find.byType(PageView)),
      );
      await back.moveBy(const Offset(40, 0));
      await back.moveBy(const Offset(450, 0));
      await tester.pump();
      expect(tester.state(first), same(firstState));
      expect(tester.state(second), same(secondState));
      await back.up();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('returning from page two starts with that page still visible', (
    tester,
  ) async {
    final registry = CardRegistry((await fixture()).store);
    addTearDown(registry.disposeCache);
    await cardApp(tester, registry, pictureWork(count: 3));
    await openCard(tester);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 800);
    await tester.pumpAndSettle();
    expect(find.text('2 / 3 P'), findsOneWidget);
    final current = deckImage('card', 'p1');
    final upgraded = deckImage('card', 'p1', quality: 'medium');
    final position = tester.getRect(current);
    final upgradedState = tester.state(upgraded);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(tester.getRect(current), position);
    expect(tester.state(upgraded), same(upgradedState));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('selection-stack-preview')), findsNothing);
  });

  testWidgets('returning to the capsule keeps its mounted thumbnails', (
    tester,
  ) async {
    final registry = CardRegistry((await fixture()).store);
    addTearDown(registry.disposeCache);
    final selection = WorkSelectionController();
    addTearDown(selection.dispose);
    final work = pictureWork(count: 1);
    final other = SourceWork.fromJson(work.instanceId, {
      ...work.data,
      'id': 'other',
    });
    await cardApp(tester, registry, work, selection: selection);
    selection.selectAll([work, other]);
    await tester.pumpAndSettle();

    final capsule = find.byKey(const Key('selection_stack_capsule'));
    final thumbnail = find.descendant(
      of: capsule,
      matching: find.byWidgetPredicate(
        (widget) => widget is SourceImage && widget.ref.work.id == work.ref.id,
      ),
    );
    final state = tester.state(thumbnail);
    await tester.tap(capsule);
    await tester.pumpAndSettle();
    await closeCard(tester);
    expect(tester.state(thumbnail), same(state));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'expanded work pages return to the same selection slot on flick up',
    (tester) async {
      final registry = CardRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      final controller = WorkSelectionController();
      addTearDown(controller.dispose);
      final multi = pictureWork(count: 4);
      final other = SourceWork.fromJson(multi.instanceId, {
        ...pictureWork(count: 1).data,
        'id': 'other',
        'title': 'Other',
      });
      await cardApp(tester, registry, multi, selection: controller);
      controller.selectAll([other, multi]);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('selection_stack_capsule')));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 800);
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.text('4 P'), findsOneWidget);
      await tester.tapAt(
        tester.getCenter(find.byKey(const Key('card-preview-media'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 / 4 P'), findsOneWidget);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 800);
      await tester.pumpAndSettle();
      expect(find.text('2 / 4 P'), findsOneWidget);
      await tester.fling(find.byType(PageView), const Offset(0, -160), 800);
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.text('4 P'), findsOneWidget);
      expect(controller.selectedRefs.map((ref) => ref.id), ['other', 'card']);
      await tester.fling(find.byType(PageView), const Offset(0, -160), 800);
      await tester.pumpAndSettle();
      expect(controller.selectedRefs.map((ref) => ref.id), ['other']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final listedRestricted in [false, true]) {
    testWidgets(
      'mask blocks page IO until explicit reveal, listed=$listedRestricted',
      (tester) async {
        final registry = CardRegistry((await fixture()).store);
        addTearDown(registry.disposeCache);
        await registry.gallery.setDisplay('sample.one', 'restrictedMask', true);
        registry.complete = pictureWork(rating: 'sensitive');
        final work = SourceWork.fromJson('sample.one', {
          'id': 'card',
          'title': 'Card',
          'rating': listedRestricted ? 'sensitive' : 'safe',
          'pageCount': 2,
          'mediaComplete': false,
          'assets': [],
        });
        await cardApp(tester, registry, work);
        await openCard(tester);
        expect(registry.reads, isEmpty);
        if (listedRestricted) expect(registry.detailToken, isNull);
        await tester.tapAt(const Offset(400, 276));
        await tester.pumpAndSettle();
        expect(
          registry.reads.map((read) => read.id).toSet(),
          containsAll(['p0', 'p1']),
        );
        await closeCard(tester);
        expect(
          registry.tokens,
          everyElement(predicate<CancelToken>((token) => token.isCancelled)),
        );
      },
    );
  }

  for (final reason in ['background', 'account', 'proxy', 'mask', 'package']) {
    testWidgets('$reason revokes a pending preview and its late result', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = CardRegistry((await fixture()).store)
        ..pendingDetail = Completer<Map<String, dynamic>>();
      addTearDown(registry.disposeCache);
      final complete = pictureWork();
      final work = SourceWork.fromJson(complete.instanceId, {
        ...complete.data,
        'assets': [],
        'pageCount': 2,
      });
      await cardApp(tester, registry, work);
      await openCard(tester);
      expect(registry.detailToken, isNotNull);
      switch (reason) {
        case 'background':
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        case 'account':
          await registry.invalidateAccount('sample.one');
        case 'proxy':
          final proxy = SystemProxyManager.instance;
          addTearDown(() => proxy.configure(const ProxyConfiguration()));
          await proxy.configure(
            const ProxyConfiguration(mode: ProxyMode.direct),
          );
        case 'mask':
          await registry.gallery.setDisplay(
            'sample.one',
            'restrictedMask',
            true,
          );
        case 'package':
          await registry.packages.setEnabled('sample', false);
      }
      await tester.pumpAndSettle();
      expect(registry.detailToken!.isCancelled, isTrue);
      expect(find.byKey(const Key('selection-stack-preview')), findsNothing);
      registry.pendingDetail!.complete(complete.data);
      await tester.pumpAndSettle();
      expect(registry.reads, isEmpty);
    });
  }

  testWidgets(
    'narrow reduced-motion layout keeps actions accessible at 2x text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final registry = CardRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      await cardApp(
        tester,
        registry,
        pictureWork(count: 2),
        scale: 2,
        disableAnimations: true,
      );
      await tester.longPress(find.byType(SourceWorkCard));
      await tester.pump();
      expect(find.text('1 / 2 P'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('card-preview-open')), findsNothing);
      final action = find.byKey(const Key('selection_preview_continue_multi'));
      expect(tester.getSize(action).shortestSide, greaterThanOrEqualTo(48));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('selection-stack-preview')), findsNothing);
    },
  );

  test(
    'synthetic GIF has two distinct decoded frames, not a MIME-only label',
    () async {
      final bytes = await File(
        'test/fixtures/card_preview_two_frames.gif',
      ).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      expect(codec.frameCount, 2);
      final first = await codec.getNextFrame(),
          second = await codec.getNextFrame();
      final a = await first.image.toByteData(),
          b = await second.image.toByteData();
      expect(
        a!.buffer.asUint8List(),
        isNot(orderedEquals(b!.buffer.asUint8List())),
      );
      expect(first.duration, const Duration(milliseconds: 100));
      first.image.dispose();
      second.image.dispose();
      codec.dispose();
    },
  );
}
