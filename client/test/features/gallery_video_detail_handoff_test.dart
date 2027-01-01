import 'dart:async';
import 'dart:ui' as ui show channelBuffers;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:wowgallery/features/source_host/gallery_detail_preview.dart';
import 'package:wowgallery/features/source_host/gallery_episode_picker.dart';
import 'package:wowgallery/features/source_host/gallery_danmaku.dart';
import 'package:wowgallery/features/source_host/gallery_comments.dart';
import 'package:wowgallery/features/source_host/gallery_detail_layout.dart';
import 'package:wowgallery/features/source_host/gallery_inline_video.dart';
import 'package:wowgallery/features/source_host/gallery_video.dart'
    show GalleryPlaybackWindows;
import 'package:wowgallery/features/source_host/gallery_post_card.dart';
import 'package:wowgallery/features/source_host/gallery_post_media_strip.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_session.dart';
import 'package:wowgallery/features/source_host/video_player_controls.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/playback_session.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/video_playback.dart';

import 'gallery_inline_video_test.dart'
    show
        InlineRegistry,
        InlinePlatform,
        videoAsset,
        videoWork,
        settleVideo,
        closeVideo;
import 'source_host_test.dart' show fixture;

class HandoffRegistry extends InlineRegistry {
  HandoffRegistry(super.store);
  Future<Map<String, dynamic>>? response;
  int detailReads = 0;
  bool supportsComments = false;
  bool supportsCommentTimeLinks = false;
  bool supportsDanmaku = false;
  bool supportsVideoDetail = false;
  bool longCommentList = false;
  final danmakuReads = <({String assetId, PluginCancellation cancellation})>[];
  final danmakuResponse = Completer<Map<String, dynamic>>();

  SourceDescription get _videoDescription => SourceDescription.fromJson({
    'operations': [
      'getWork',
      if (supportsComments) 'comments',
      if (supportsDanmaku) 'readDanmaku',
    ],
    'playback': {
      'containers': ['video/mp4'],
      'commentTimeLinks': supportsCommentTimeLinks,
      if (supportsVideoDetail) 'detailPresentation': 'video',
      if (supportsDanmaku) 'danmakuOperation': 'readDanmaku',
    },
  });

  @override
  SourceDescription? cachedDescription(String id) =>
      supportsDanmaku || supportsVideoDetail
      ? _videoDescription
      : super.cachedDescription(id);

  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) => supportsComments || supportsDanmaku || supportsVideoDetail
      ? Future.value(_videoDescription)
      : super.descriptionFor(id, cancellation: cancellation);
  final sessions = <PlaybackSession>[];
  @override
  Future<PlaybackSession> openPlayback(
    AssetRef ref, {
    String? variantId,
    PluginCancellation? cancellation,
  }) async {
    final session = await super.openPlayback(
      ref,
      variantId: variantId,
      cancellation: cancellation,
    );
    sessions.add(session);
    return session;
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    if (operation == 'readDanmaku' && supportsDanmaku) {
      danmakuReads.add((
        assetId: parameters['assetId'] as String,
        cancellation: cancellation!,
      ));
      return danmakuResponse.future;
    }
    if (operation == 'comments' && supportsComments) {
      return Future.value({
        'comments': [
          if (longCommentList)
            for (var index = 0; index < 20; index++)
              {'id': 'comment-$index', 'text': 'Earlier comment $index'},
          {
            'id': 'one',
            'text': supportsCommentTimeLinks
                ? 'Jump to 0：08 or 99:00'
                : 'Video discussion',
          },
        ],
      });
    }
    if (operation == 'getWork') {
      detailReads++;
      if (response case final pending?) return pending;
    }
    return super.call(id, operation, parameters, cancellation: cancellation);
  }
}

class HandoffPlatform extends InlinePlatform {
  HandoffPlatform({
    this.firstStartError,
    this.videoSize = const Size(640, 360),
  });
  final Size videoSize;
  final PlatformException? firstStartError;
  final events = <int, StreamController<VideoEvent>>{};
  final positions = <int, Duration>{};
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox(key: ValueKey('handoff-native-video-view'));
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = (await super.createWithOptions(options))!;
    final stream = events[id] = StreamController<VideoEvent>();
    if (id == 1 && firstStartError != null) {
      stream.addError(firstStartError!);
    } else {
      stream.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 22),
          size: videoSize,
        ),
      );
    }
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int id) => events[id]!.stream;
  @override
  Future<Duration> getPosition(int id) async =>
      positions[id] ?? const Duration(seconds: 4);
  @override
  Future<void> seekTo(int id, Duration position) async {
    seeks.add(position);
    positions[id] = position;
  }

  void finish(int id) {
    positions[id] = const Duration(seconds: 22);
    events[id]!.add(VideoEvent(eventType: VideoEventType.completed));
  }

  @override
  Future<void> dispose(int id) async {
    await super.dispose(id);
    await events.remove(id)?.close();
  }
}

class HandoffHarness {
  HandoffHarness(this.registry, this.platform, SourceWork work)
    : presentation = ValueNotifier(work);
  final HandoffRegistry registry;
  final HandoffPlatform platform;
  final ValueNotifier<SourceWork> presentation;
  SourceWork get work => presentation.value;
  late GoRouter router;
  GalleryDetailRouteData? data;

  static Future<HandoffHarness> mount(
    WidgetTester tester, {
    Future<Map<String, dynamic>>? response,
    SourceWork? work,
    double trailingSpace = 0,
    bool supportsComments = false,
    bool supportsCommentTimeLinks = false,
    bool supportsDanmaku = false,
    bool directDetail = false,
    Size videoSize = const Size(640, 360),
    List<SourceWork> episodes = const [],
    bool supportsVideoDetail = false,
    bool longCommentList = false,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = HandoffRegistry((await fixture()).store)
      ..response = response
      ..supportsComments = supportsComments
      ..supportsCommentTimeLinks = supportsCommentTimeLinks
      ..supportsDanmaku = supportsDanmaku
      ..supportsVideoDetail = supportsVideoDetail
      ..longCommentList = longCommentList;
    final platform = HandoffPlatform(videoSize: videoSize),
        previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final harness = HandoffHarness(
      registry,
      platform,
      work ?? videoWork('continuity'),
    );
    addTearDown(harness.presentation.dispose);
    final directory = episodes.isEmpty
        ? null
        : GalleryEpisodeDirectory(
            harness.work.instanceId,
            registry.browseSessionContext(harness.work.instanceId),
            [
              for (final item in episodes)
                {
                  'kind': 'orderedEntry',
                  'contentType': 'work',
                  'work': item.data,
                },
            ],
          );
    final observer = SourceSessionRouteObserver();
    final router = harness.router = GoRouter(
      initialLocation: directDetail ? '/direct-detail' : '/',
      observers: [observer],
      routes: [
        GoRoute(
          path: '/direct-detail',
          builder: (_, __) => SourceSessionHost(
            harness.work.instanceId,
            SourceWorkDetail(harness.work.ref),
          ),
        ),
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: trailingSpace),
              child: ValueListenableBuilder<SourceWork>(
                valueListenable: harness.presentation,
                builder: (_, current, _) => GalleryPostCard(
                  registry: registry,
                  work: current,
                  settings: const {},
                  sourceBadge: const SizedBox(),
                  actions: const [],
                  onAction: (_) {},
                  onMore: () {},
                  onDetail: () {},
                  onLongPress: () {},
                  onDetailFromMedia: (work, index, origin, capture) {
                    final data = harness.data = GalleryDetailRouteData.fromCard(
                      registry,
                      work,
                      preview: GalleryDetailPreview.capture(
                        registry,
                        work,
                        registry.browseSessionContext(work.instanceId),
                      ),
                      assetId: '${work.assets[index]['id']}',
                      origin: origin,
                      returnCapture: capture,
                    );
                    context.push('/detail', extra: data);
                  },
                ),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/sources/:source/creators/:id',
          builder: (_, _) => const Scaffold(body: Text('Author destination')),
        ),
        GoRoute(
          path: '/other',
          builder: (_, __) => const Scaffold(body: Text('Other route')),
        ),
        for (final path in ['/detail', '/sources/:source/works/:id'])
          GoRoute(
            path: path,
            builder: (_, state) {
              final data = state.extra as GalleryDetailRouteData;
              return SourceSessionHost(
                harness.work.instanceId,
                SourceWorkDetail(
                  WorkRef(
                    harness.work.instanceId,
                    state.pathParameters['id'] ?? harness.work.id,
                  ),
                  key: ValueKey(state.pathParameters['id']),
                  episodeDirectory: data.episodeDirectory ?? directory,
                  initialAssetId: data.initialAssetId,
                  playSelectedEpisode: data.playSelectedEpisode,
                  preview: data.preview,
                  transition: data.transition,
                  videoHandoff: data.videoHandoff,
                ),
              );
            },
          ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
          sourceSessionObserverProvider.overrideWithValue(observer),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => GalleryPlaybackWindows(child: child!),
        ),
      ),
    );
    await settleVideo(tester);
    expect(platform.playing, {1});
    return harness;
  }

  Future<void> open(WidgetTester tester, {bool pending = false}) async {
    await tester.tap(find.text(work.title).first);
    if (!pending) await tester.pumpAndSettle();
    await settleVideo(tester);
    expect(find.byType(SourceWorkDetail), findsOneWidget);
    expect(data?.videoHandoff, isNotNull);
    expect(registry.detailReads, 1);
  }

  Future<void> back(WidgetTester tester) async {
    router.pop();
    await tester.pumpAndSettle();
    await settleVideo(tester);
  }

  void oneLivePlayer() {
    expect(platform.created, 1);
    expect(registry.opened, hasLength(1));
    expect(platform.released, isEmpty);
  }
}

VideoPlaybackController controls(WidgetTester tester) => tester
    .widget<VideoPlayerControls>(
      find.byWidgetPredicate(
        (widget) =>
            widget is VideoPlayerControls &&
            widget.active &&
            widget.player.engine != null,
      ),
    )
    .player;

Future<void> waitForFirstFullscreenPart(WidgetTester tester) async {
  final first = find.descendant(
    of: find.byType(SourceMediaViewer),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is VideoPlayerControls &&
          widget.active &&
          widget.fullscreen &&
          widget.player.engine != null &&
          widget.media.id == 'first',
    ),
  );
  bool ready() {
    if (first.evaluate().length != 1) return false;
    final route = ModalRoute.of(tester.element(first));
    return route?.isCurrent == true &&
        route?.animation?.status == AnimationStatus.completed;
  }

  for (var attempt = 0; attempt < 8 && !ready(); attempt++) {
    await settleVideo(tester);
  }
  expect(first, findsOneWidget);
  expect(ready(), isTrue);
}

Future<void> finishVideo(WidgetTester tester, HandoffHarness h) async {
  await closeVideo(tester);
  // Stream cancellation completes on the test clock; let transport I/O finish
  // after that cancellation, then assert production code closed every session.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
  await tester.pump();
  expect(h.registry.sessions.every((s) => s.isClosed), isTrue);
}

void main() {
  for (final size in [
    const Size(640, 480),
    const Size(360, 640),
    const Size(960, 400),
  ]) {
    testWidgets('detail follows decoded video size $size across rotation', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.reset);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'ratio',
        'title': 'Ratio',
        'type': 'video',
        'assets': [videoAsset()],
      });
      final h = await HandoffHarness.mount(
        tester,
        work: work,
        response: Future.value(work.data),
        supportsVideoDetail: true,
        supportsComments: true,
        videoSize: size,
        directDetail: true,
      );
      try {
        for (final viewport in [
          const Size(360, 780),
          const Size(800, 360),
          const Size(920, 480),
        ]) {
          tester.view.physicalSize = viewport;
          await settleVideo(tester);
          final picture = tester.getRect(
            find.byKey(const ValueKey('handoff-native-video-view')),
          );
          final frame = tester.getRect(
            find.byKey(const ValueKey('video-gesture-surface')),
          );
          final header = tester.getRect(find.byType(GalleryDetailLayout));
          final availableWidth = viewport.width >= 850
              ? header.width * .6
              : viewport.width > viewport.height
              ? header.width - 24
              : header.width;
          final availableHeight = viewport.width >= 850
              ? header.height
              : viewport.width > viewport.height
              ? header.height * 5 / 11 - 24
              : header.height * .56;
          final fitted = applyBoxFit(
            BoxFit.contain,
            size,
            Size(availableWidth, availableHeight),
          ).destination;
          expect(picture.width, closeTo(fitted.width, 1));
          expect(picture.height, closeTo(fitted.height, 1));
          expect(picture.size.aspectRatio, closeTo(size.aspectRatio, .001));
          expect(
            picture.center.dx,
            closeTo(
              header.left + header.width * (viewport.width >= 850 ? .3 : .5),
              1,
            ),
          );
          expect(frame.height, closeTo(picture.height, 1));
        }
        h.oneLivePlayer();
      } finally {
        await finishVideo(tester, h);
      }
    });
  }

  testWidgets('back floats over a playing video and follows its controls', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);
    final work = SourceWork.fromJson('sample.one', {
      'id': 'overlay',
      'title': 'Overlay',
      'type': 'video',
      'assets': [videoAsset()],
    });
    final h = await HandoffHarness.mount(
      tester,
      work: work,
      supportsComments: true,
      response: Future.value(work.data),
      supportsVideoDetail: true,
    );
    try {
      await h.open(tester);
      final back = find.byKey(const ValueKey('detail-floating-back'));
      final frame = find.byKey(const ValueKey('video-gesture-surface'));
      expect(tester.getRect(frame).top, 0);
      expect(tester.getRect(frame).contains(tester.getCenter(back)), isTrue);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(back.hitTestable(), findsNothing);
      await tester.tap(frame);
      // A single tap is confirmed after the double-tap window.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(back.hitTestable(), findsOneWidget);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.byType(SourceWorkDetail), findsNothing);
      h.oneLivePlayer();
    } finally {
      await finishVideo(tester, h);
    }
  });

  for (final mode in [
    'playing',
    'paused',
    'unrelated',
    'contextChanged',
    'background',
    'evicted',
  ]) {
    testWidgets('creator route return $mode', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(426, 900);
      addTearDown(tester.view.reset);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'demo',
        'title': 'Demo',
        'type': 'video',
        'creator': {'name': 'Example author', 'id': 'creator1'},
        'assets': [videoAsset()],
      });
      final h = await HandoffHarness.mount(
        tester,
        work: work,
        supportsVideoDetail: true,
        response: Future.value(work.data),
        directDetail: true,
      );
      try {
        final p = controls(tester);
        await p.seek(const Duration(seconds: 7));
        if (mode == 'paused') {
          await p.pause();
        }
        expect(h.platform.playing.isEmpty, mode == 'paused');
        if (mode == 'unrelated') {
          h.router.push('/other');
        } else {
          await tester.tap(find.text('Example author').hitTestable().first);
        }
        await tester.pumpAndSettle();
        await settleVideo(tester);
        expect(
          find.text(mode == 'unrelated' ? 'Other route' : 'Author destination'),
          findsOneWidget,
        );
        expect(h.platform.playing, isEmpty);
        if (mode == 'playing' || mode == 'paused') {
          // A fresh resolution can return only unusable redirects for the
          // audio track. The original player must still own the paused stream.
          h.oneLivePlayer();
        }
        if (mode == 'contextChanged') {
          h.registry.epoch++;
        }
        if (mode == 'background') {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await settleVideo(tester);
          expect(h.platform.released, {1});
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await settleVideo(tester);
        }
        if (mode == 'evicted') {
          unawaited(p.stop());
          await settleVideo(tester);
          expect(h.platform.released, {1});
        }
        await h.back(tester);
        await settleVideo(tester);
        expect(
          h.platform.playing.length,
          mode == 'playing' || mode == 'evicted' ? 1 : 0,
        );
        if (mode == 'evicted') {
          expect(h.registry.opened, hasLength(2));
          expect(controls(tester).value?.position, const Duration(seconds: 7));
        }
        if (mode == 'playing' || mode == 'paused') {
          h.oneLivePlayer();
          expect(controls(tester), same(p));
          expect(controls(tester).value?.position, const Duration(seconds: 7));
        }
      } finally {
        await finishVideo(tester, h);
      }
    });
  }

  test(
    'declared video detail wins over direct player for card entry',
    () async {
      final r = HandoffRegistry((await fixture()).store)
        ..supportsVideoDetail = true;
      for (final dimensions in [(640, 360), (360, 360), (0, 0), (360, 640)]) {
        final work = SourceWork.fromJson('sample.one', {
          'id': 'video-card',
          'type': 'video',
          'assets': [
            {...videoAsset(), 'width': dimensions.$1, 'height': dimensions.$2},
          ],
        });
        final data = GalleryDetailRouteData.fromCard(r, work);
        expect(data.openPlayer, isFalse, reason: dimensions.toString());
        expect(data.openFeed, dimensions.$1 < dimensions.$2);
      }
    },
  );

  testWidgets('the detail tabs fill the portrait height below a wide video', (
    tester,
  ) async {
    const layoutKey = ValueKey('layout'), panelKey = ValueKey('tabs-panel');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(426, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 426,
              height: 808,
              child: GalleryDetailLayout(
                key: layoutKey,
                work: SourceWork.fromJson('sample.one', {'id': 'video'}),
                media: const AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ColoredBox(color: Colors.black),
                ),
                information: const [],
                panel: const SizedBox.expand(key: panelKey),
              ),
            ),
          ),
        ),
      ),
    );
    final layout = tester.getRect(find.byKey(layoutKey));
    final panel = tester.getRect(find.byKey(panelKey));
    expect(panel.bottom, closeTo(layout.bottom, .5));
  });

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('io.wowgallery.wowgallery/video'),
          (call) async => call.method == 'focus' ? true : null,
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('io.wowgallery.wowgallery/video'),
          null,
        );
  });

  testWidgets(
    'feed detail and return retain one live video and playback intent',
    (tester) async {
      final h = await HandoffHarness.mount(tester);
      final source = controls(tester);
      await source.seek(const Duration(seconds: 9));
      await source.setSpeed(1.5);
      await source.setMuted(false);
      await h.open(tester);
      expect(controls(tester), same(source));
      h.oneLivePlayer();
      expect(h.platform.playing, {1});
      expect(source.value?.position, const Duration(seconds: 9));
      expect(source.rate, 1.5);
      expect(source.muted, isFalse);
      expect(find.byTooltip('暂停'), findsOneWidget);
      expect(find.byTooltip('后退 10 秒'), findsNothing);
      final surface = find.byKey(const ValueKey('video-gesture-surface'));
      await tester.tap(surface);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(surface);
      await settleVideo(tester);
      expect(h.platform.playing, isEmpty);
      await h.back(tester);
      expect(controls(tester), same(source));
      h.oneLivePlayer();
      expect(h.platform.playing, isEmpty);
      expect(source.value?.position, const Duration(seconds: 9));
      await finishVideo(tester, h);
      expect(h.platform.released, {1});
    },
  );

  testWidgets('detail comments keep the visible video playing', (tester) async {
    final h = await HandoffHarness.mount(tester, supportsComments: true);
    h.registry.response = Future.value(h.work.data);
    try {
      final original = controls(tester);
      await h.open(tester);
      expect(controls(tester), same(original));
      final video = find.descendant(
        of: find.byType(SourceWorkDetail),
        matching: find.byKey(const ValueKey('video-gesture-surface')),
      );
      final before = tester.getRect(video);
      await tester.drag(find.byType(TabBar), const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(video.hitTestable(), findsOneWidget);
      expect(tester.getRect(video), before);
      expect(find.text('Video discussion'), findsOneWidget);
      expect(controls(tester), same(original));
      expect(h.platform.playing, {1});
      h.oneLivePlayer();
    } finally {
      await finishVideo(tester, h);
    }
  });

  testWidgets('in-app mini player restores a borrowed detail session', (
    tester,
  ) async {
    final work = SourceWork.fromJson('sample.one', {
      'id': 'mini-fixture',
      'type': 'video',
      'title': 'Mini player fixture',
      'assets': [videoAsset()],
    });
    final h = await HandoffHarness.mount(
      tester,
      work: work,
      response: Future.value(work.data),
      supportsVideoDetail: true,
    );
    try {
      await h.open(tester);
      final player = controls(tester);
      final options = find.byTooltip('播放选项').hitTestable();
      if (options.evaluate().isEmpty) {
        await tester.tap(
          find.byKey(const ValueKey('video-gesture-surface')).last,
        );
        await tester.pumpAndSettle();
      }
      await tester.tap(options);
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用内小窗'));
      await tester.pumpAndSettle();
      expect(find.byType(SourceWorkDetail), findsNothing);
      expect(h.platform.playing, {1});
      h.oneLivePlayer();
      await tester.tap(
        find.byKey(const ValueKey('hPlayerExpandVideo')).hitTestable(),
      );
      await tester.pumpAndSettle();
      await settleVideo(tester);
      expect(controls(tester), same(player));
      expect(find.byType(SourceWorkDetail), findsOneWidget);
      h.oneLivePlayer();
    } finally {
      await finishVideo(tester, h);
    }
  });

  testWidgets(
    'Android PiP keeps a borrowed session through lifecycle loss and returns to detail',
    (tester) async {
      const channel = MethodChannel(
        'io.wowgallery.wowgallery/picture_in_picture',
      );
      final config = <Map<dynamic, dynamic>>[];
      var nativeEntryRequests = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'available') return true;
        if (call.method == 'configure') config.add(call.arguments as Map);
        if (call.method == 'enter') {
          nativeEntryRequests++;
          return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      void nativeMode(bool active) => ui.channelBuffers.push(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('mode', active),
        ),
        (_) {},
      );

      final work = SourceWork.fromJson('sample.one', {
        'id': 'pip-fixture',
        'type': 'video',
        'title': 'Picture in picture fixture',
        'assets': [videoAsset()],
      });
      final h = await HandoffHarness.mount(
        tester,
        work: work,
        response: Future.value(work.data),
        supportsVideoDetail: true,
      );
      try {
        final preview = controls(tester);
        await h.open(tester);
        final player = controls(tester);
        expect(player, same(preview));
        expect(config.last['auto'], isFalse);
        Future<void> openOptions() async {
          final options = find.byTooltip('播放选项').hitTestable();
          if (options.evaluate().isEmpty) {
            await tester.tap(
              find.byKey(const ValueKey('video-gesture-surface')).last,
            );
            await tester.pumpAndSettle();
          }
          await tester.tap(options);
          await tester.pumpAndSettle();
        }

        await openOptions();
        final manual = find.byWidgetPredicate(
          (widget) => widget is PopupMenuItem<String> && widget.value == 'pip',
        );
        await tester.ensureVisible(manual);
        await tester.tap(manual);
        await tester.pumpAndSettle();
        expect(nativeEntryRequests, 1);
        // Let viewport arbitration run while the native callback is pending.
        await tester.pump(const Duration(milliseconds: 180));
        await tester.pump();
        expect(controls(tester), same(player));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(h.platform.playing, {1});
        h.oneLivePlayer();
        nativeMode(true);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('video-picture-in-picture')),
          findsOneWidget,
        );
        nativeMode(false);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(controls(tester), same(player));

        await openOptions();
        final auto = find.byWidgetPredicate(
          (widget) =>
              widget is CheckedPopupMenuItem<String> &&
              widget.value == 'auto-pip',
        );
        await tester.ensureVisible(auto);
        await tester.tap(auto);
        await tester.pumpAndSettle();
        expect(config.last['auto'], isTrue);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        nativeMode(true);
        await tester.pump();
        expect(find.byType(SourceWorkDetail), findsNothing);
        expect(h.platform.playing, {1});
        nativeMode(false);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(controls(tester), same(player));
        h.oneLivePlayer();
      } finally {
        await finishVideo(tester, h);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'seeking from scrolled comments keeps the paused player controls reachable',
    (tester) async {
      tester.view.physicalSize = const Size(400, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'scrolled-comments',
        'type': 'video',
        'title': 'Scrolled comments',
        'assets': [
          {...videoAsset(), 'durationMs': 22000, 'danmaku': true},
        ],
      });
      final h = await HandoffHarness.mount(
        tester,
        work: work,
        response: Future.value(work.data),
        directDetail: true,
        supportsVideoDetail: true,
        supportsComments: true,
        supportsDanmaku: true,
        supportsCommentTimeLinks: true,
        longCommentList: true,
      );
      try {
        final player = controls(tester);
        await player.pause();
        await tester.pumpAndSettle();
        await tester.tap(find.text('评论').last);
        await tester.pumpAndSettle();
        const comment = 'Jump to 0：08 or 99:00';
        final rich = find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText() == comment,
        );
        final list = find
            .descendant(
              of: find.byType(GalleryComments),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(rich, 160, scrollable: list);
        await tester.ensureVisible(rich);
        await tester.pumpAndSettle();
        final paragraph = tester.renderObject<RenderParagraph>(rich);
        final time = paragraph
            .getBoxesForSelection(
              const TextSelection(baseOffset: 8, extentOffset: 12),
            )
            .single;
        await tester.tapAt(paragraph.localToGlobal(time.toRect().center));
        await tester.pump();
        expect(h.platform.seeks, [const Duration(seconds: 8)]);
        final tab = find.descendant(
          of: find.byType(TabBar),
          matching: find.text('作品'),
        );
        expect(tab.hitTestable(), findsOneWidget);
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(controls(tester), same(player));
        expect(find.byTooltip('显示弹幕').hitTestable(), findsOneWidget);
      } finally {
        await finishVideo(tester, h);
      }
    },
  );

  testWidgets('comment timestamp seeks the same live player', (tester) async {
    final work = SourceWork.fromJson('sample.one', {
      'id': 'timestamp-video',
      'title': 'Timestamp video',
      'assets': [
        {...videoAsset(), 'durationMs': 22000},
      ],
    });
    final h = await HandoffHarness.mount(
      tester,
      work: work,
      response: Future.value(work.data),
      supportsComments: true,
      supportsCommentTimeLinks: true,
      directDetail: true,
    );
    try {
      final player = controls(tester);
      await tester.tap(find.text('评论').last);
      await tester.pumpAndSettle();
      const comment = 'Jump to 0：08 or 99:00';
      final rich = find.byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText() == comment,
      );
      final paragraph = tester.renderObject<RenderParagraph>(rich);
      final start = comment.indexOf('0：08');
      final time = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: start + 4),
          )
          .single;
      await tester.tapAt(paragraph.localToGlobal(time.toRect().center));
      await tester.pump();
      expect(h.platform.seeks, [const Duration(seconds: 8)]);
      expect(controls(tester), same(player));
      h.oneLivePlayer();
      final invalidStart = comment.indexOf('99:00');
      final invalid = paragraph
          .getBoxesForSelection(
            TextSelection(
              baseOffset: invalidStart,
              extentOffset: invalidStart + 5,
            ),
          )
          .single;
      await tester.tapAt(paragraph.localToGlobal(invalid.toRect().center));
      await tester.pump();
      expect(h.platform.seeks, hasLength(1));
    } finally {
      await finishVideo(tester, h);
    }
  });

  for (final declared in [true, false]) {
    testWidgets(
      'MP4 needs both a declared timeline and an asset track (declared $declared)',
      (tester) async {
        final work = SourceWork.fromJson('sample.one', {
          'id': 'plain-video',
          'title': 'Plain MP4',
          'assets': [
            {...videoAsset(), 'danmaku': !declared},
          ],
        });
        final h = await HandoffHarness.mount(
          tester,
          work: work,
          response: Future.value(work.data),
          supportsDanmaku: declared,
          directDetail: true,
        );
        try {
          h.oneLivePlayer();
          expect(find.byTooltip('显示弹幕'), findsNothing);
          expect(find.byTooltip('隐藏弹幕'), findsNothing);
          expect(
            find.byKey(const ValueKey('danmaku-settings-button')),
            findsNothing,
          );
          expect(find.byType(GalleryDanmaku), findsNothing);
          expect(h.registry.danmakuReads, isEmpty);
        } finally {
          await finishVideo(tester, h);
        }
      },
    );
  }

  testWidgets(
    'disabling the source cancels an open timeline and drops late cues',
    (tester) async {
      final work = SourceWork.fromJson('sample.one', {
        'id': 'changing-video',
        'title': 'Changing timeline',
        'assets': [
          {...videoAsset(), 'danmaku': true},
        ],
      });
      final h = await HandoffHarness.mount(
        tester,
        work: work,
        response: Future.value(work.data),
        supportsDanmaku: true,
        directDetail: true,
      );
      try {
        await tester.tap(find.byTooltip('显示弹幕'));
        await tester.pump();
        final read = h.registry.danmakuReads.single;
        await h.registry.packages.setEnabled('sample', false);
        await tester.pump();
        await tester.pump();
        expect(read.cancellation.isCancelled, isTrue);
        h.registry.danmakuResponse.complete({
          'assetId': 'video',
          'cues': [
            {'atMs': 4100, 'text': 'Late', 'mode': 'scroll', 'color': 0xffffff},
          ],
        });
        await tester.pump();
        expect(find.byType(GalleryDanmaku), findsNothing);
        expect(find.byTooltip('显示弹幕'), findsNothing);
        expect(find.byTooltip('隐藏弹幕'), findsNothing);
        expect(h.registry.danmakuReads, hasLength(1));
      } finally {
        await finishVideo(tester, h);
      }
    },
  );

  testWidgets('danmaku is opt-in and closing it cancels the asset read', (
    tester,
  ) async {
    final work = SourceWork.fromJson('sample.one', {
      'id': 'danmaku-video',
      'title': 'Danmaku video',
      'assets': [
        {...videoAsset(), 'danmaku': true},
      ],
    });
    final h = await HandoffHarness.mount(
      tester,
      work: work,
      response: Future.value(work.data),
      supportsDanmaku: true,
      directDetail: true,
    );
    try {
      expect(h.registry.danmakuReads, isEmpty);
      await tester.tap(find.byTooltip('显示弹幕'));
      await tester.pump();
      expect(find.byType(GalleryDanmaku), findsOneWidget);
      final read = h.registry.danmakuReads.single;
      expect(read.assetId, 'video');
      await tester.pump(const Duration(milliseconds: 350));
      expect(h.registry.danmakuReads, hasLength(1));
      await tester.tap(find.byTooltip('隐藏弹幕'));
      await tester.pump();
      expect(read.cancellation.isCancelled, isTrue);
      h.registry.danmakuResponse.complete({
        'assetId': 'video',
        'cues': [
          {'atMs': 4100, 'text': 'Late', 'mode': 'scroll', 'color': 0xffffff},
        ],
      });
      await tester.pump();
      expect(find.byType(GalleryDanmaku), findsNothing);
      h.oneLivePlayer();
    } finally {
      await finishVideo(tester, h);
    }
  });

  testWidgets('portrait video controls fit above the detail tabs', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 600);
    addTearDown(tester.view.reset);
    final work = SourceWork.fromJson('sample.one', {
      'id': 'portrait',
      'title': 'Portrait video',
      'assets': [
        {...videoAsset(), 'width': 360, 'height': 640},
      ],
    });
    final h = await HandoffHarness.mount(
      tester,
      work: work,
      response: Future.value(work.data),
      supportsComments: true,
      directDetail: true,
    );
    try {
      final player = find.byType(VideoPlayerControls);
      final playerBounds = tester.getRect(player);
      final tabs = tester.getRect(find.byType(TabBar));
      final more = find.descendant(
        of: player,
        matching: find.byIcon(Icons.more_vert),
      );
      expect(playerBounds.bottom, lessThanOrEqualTo(tabs.top));
      expect(tester.getCenter(more).dx, greaterThan(playerBounds.center.dx));
      expect(tester.getCenter(more).dy, lessThan(playerBounds.center.dy));
      expect(
        find
            .descendant(of: player, matching: find.byIcon(Icons.fullscreen))
            .hitTestable(),
        findsOneWidget,
      );
    } finally {
      await finishVideo(tester, h);
    }
  });

  testWidgets('a direct detail starts one video without tapping play', (
    tester,
  ) async {
    final work = videoWork('direct-autoplay');
    final h = await HandoffHarness.mount(
      tester,
      work: work,
      response: Future.value(work.data),
      directDetail: true,
    );
    try {
      expect(find.byType(SourceWorkDetail), findsOneWidget);
      expect(h.platform.playing, {1});
      h.oneLivePlayer();
      expect(h.registry.detailReads, 1);
    } finally {
      await finishVideo(tester, h);
    }
  });

  testWidgets(
    'detail loading and quick return retain authorized pixels and engine',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      final h = await HandoffHarness.mount(tester, response: pending.future);
      final source = controls(tester);
      await h.open(tester, pending: true);
      h.oneLivePlayer();
      expect(h.platform.playing, {1});
      expect(
        find.descendant(
          of: find.byType(SourceWorkDetail),
          matching: find.byType(VideoPlayerControls),
        ),
        findsNothing,
      );
      expect(
        h.data!.videoHandoff!.placeholder(h.work, h.work.assets.first),
        isNotNull,
      );
      await h.back(tester);
      expect(controls(tester), same(source));
      h.oneLivePlayer();
      expect(h.platform.playing, {1});
      pending.complete(h.work.data);
      await settleVideo(tester);
      h.oneLivePlayer();
      await finishVideo(tester, h);
      expect(h.platform.released, {1});
    },
  );

  testWidgets(
    'permission failure retires the borrowed frame and blocks stale resume',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      final h = await HandoffHarness.mount(tester, response: pending.future);
      await h.open(tester, pending: true);
      pending.completeError(
        const PluginExecutionException('Denied', code: 'forbidden'),
      );
      await settleVideo(tester);
      expect(h.data!.videoHandoff!.current, isFalse);
      expect(
        h.data!.videoHandoff!.placeholder(h.work, h.work.assets.first),
        isNull,
      );
      expect(h.platform.playing, isEmpty);
      expect(h.platform.released, {1});
      await h.back(tester);
      expect(h.platform.playing, isEmpty);
      expect(h.platform.created, 1);
      expect(h.registry.opened, hasLength(1));
      await finishVideo(tester, h);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('account change during fresh detail read rejects late success', (
    tester,
  ) async {
    final pending = Completer<Map<String, dynamic>>();
    final h = await HandoffHarness.mount(tester, response: pending.future);
    await h.open(tester, pending: true);
    h.registry.epoch++;
    await settleVideo(tester);
    pending.complete(h.work.data);
    await settleVideo(tester);
    expect(h.platform.playing, isEmpty);
    expect(h.platform.released, {1});
    expect(h.data!.videoHandoff!.current, isFalse);
    await h.back(tester);
    expect(h.platform.created, 1);
    expect(h.registry.opened, hasLength(1));
    await finishVideo(tester, h);
  });

  for (final entry in ['feed', 'detail']) {
    testWidgets(
      'UGC continues to next part and stops after last part from $entry',
      (tester) async {
        final work = SourceWork.fromJson('sample.one', {
          'id': 'ugc-sequence',
          'title': 'Two parts',
          'assets': [
            {...videoAsset(), 'id': 'first'},
            {...videoAsset(), 'id': 'second'},
          ],
          'playbackSequence': {
            'assetIds': ['first', 'second'],
            'autoAdvance': true,
          },
        });
        expect(work.playbackSequence!.autoAdvance, isTrue);
        final h = await HandoffHarness.mount(tester, work: work);
        try {
          if (entry == 'detail') {
            h.registry.response = Future.value(work.data);
            await h.open(tester);
            final detailPlayer = find.descendant(
              of: find.byType(SourceWorkDetail),
              matching: find.byWidgetPredicate(
                (v) =>
                    v is VideoPlayerControls &&
                    v.active &&
                    v.player.engine != null,
              ),
            );
            for (var i = 0; i < 8 && detailPlayer.evaluate().isEmpty; i++) {
              await settleVideo(tester);
            }
            expect(detailPlayer, findsOneWidget);
          }
          if (entry == 'feed') {
            expect(
              find.byKey(
                const ValueKey('handoff-native-video-view'),
                skipOffstage: false,
              ),
              findsOneWidget,
            );
          } else {
            h.oneLivePlayer();
          }
          h.platform.finish(1);
          await settleVideo(tester);
          if (entry == 'feed') {
            expect(
              tester
                  .widget<GalleryPostMediaStrip>(
                    find.byType(GalleryPostMediaStrip),
                  )
                  .initialPage,
              1,
            );
          }
          // The page switch mounts the next player after the completion frame.
          await settleVideo(tester);
          expect(h.registry.opened.map((ref) => ref.id), ['first', 'second']);
          expect(h.platform.playing, {2});
          h.platform.finish(2);
          await settleVideo(tester);
          expect(h.registry.opened.map((ref) => ref.id), ['first', 'second']);
          expect(h.platform.playing, isEmpty);
        } finally {
          await finishVideo(tester, h);
        }
      },
    );
  }

  testWidgets(
    'detail fullscreen returns a borrowed player without changing its playback intent',
    (tester) async {
      final work = SourceWork.fromJson('sample.one', {
        'id': 'nested-fullscreen-return',
        'title': 'Return through detail',
        'assets': [
          for (final id in ['first', 'second']) {...videoAsset(), 'id': id},
        ],
        'playbackSequence': {
          'assetIds': ['first', 'second'],
          'autoAdvance': true,
        },
      });
      final h = await HandoffHarness.mount(tester, work: work);
      h.registry.response = Future.value(work.data);
      try {
        final original = controls(tester);
        await original.seek(const Duration(seconds: 9));
        await original.setSpeed(1.5);
        await original.setMuted(false);
        await h.open(tester);
        final detailFullscreen = find.descendant(
          of: find.byType(SourceWorkDetail),
          matching: find.byTooltip('全屏播放'),
        );
        for (
          var attempt = 0;
          attempt < 8 && detailFullscreen.evaluate().isEmpty;
          attempt++
        ) {
          await settleVideo(tester);
        }
        await tester.tap(detailFullscreen);
        await settleVideo(tester);
        final fullControls = find.byWidgetPredicate(
          (v) =>
              v is VideoPlayerControls &&
              v.fullscreen &&
              v.active &&
              v.player.engine != null,
        );
        for (
          var attempt = 0;
          attempt < 8 && fullControls.evaluate().isEmpty;
          attempt++
        ) {
          await settleVideo(tester);
        }
        expect(controls(tester), same(original));
        h.oneLivePlayer();
        final exit = find.descendant(
          of: fullControls,
          matching: find.byIcon(Icons.arrow_back),
        );
        await tester.tap(exit);
        await tester.pumpAndSettle();
        await settleVideo(tester);
        expect(fullControls, findsNothing);
        expect(find.byType(SourceWorkDetail), findsOneWidget);
        expect(controls(tester), same(original));
        expect(original.value?.position, const Duration(seconds: 9));
        expect(original.rate, 1.5);
        expect(original.muted, isFalse);
        expect(h.platform.playing, {1});
        h.oneLivePlayer();
        await h.back(tester);
        expect(controls(tester), same(original));
        expect(h.platform.playing, {1});
        h.oneLivePlayer();
      } finally {
        await finishVideo(tester, h);
      }
    },
  );

  testWidgets(
    'a visible fullscreen button on a partially scrolled part opens the viewer',
    (tester) async {
      final work = SourceWork.fromJson('sample.one', {
        'id': 'part-visible-controls',
        'title': 'Two video parts',
        'description': List.filled(34, 'Long video description').join('\n'),
        'assets': [
          for (final id in ['first', 'second']) {...videoAsset(), 'id': id},
        ],
        'playbackSequence': {
          'assetIds': ['first', 'second'],
          'autoAdvance': true,
        },
      });
      final h = await HandoffHarness.mount(tester, work: work);
      h.registry.response = Future.value(work.data);
      try {
        await h.open(tester);
        final detail = find.byType(SourceWorkDetail);
        final video = find.descendant(
          of: detail,
          matching: find.byWidgetPredicate(
            (v) => v is GalleryInlineVideo && v.asset['id'] == 'first',
          ),
        );
        final target = find.descendant(
          of: detail,
          matching: find.byTooltip('全屏播放'),
        );
        final size = tester.getRect(video);
        final scroll = Scrollable.of(tester.element(video)).position;
        expect(scroll.maxScrollExtent, greaterThan(size.height * .57));
        scroll.jumpTo(size.top + size.height * .55);
        await tester.pump();
        expect(tester.getRect(video).top, lessThan(-size.height * .5));
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target.hitTestable());
        await settleVideo(tester);
        expect(
          h.registry.detailReads,
          2,
          reason: 'The fullscreen handler received the tap',
        );
        await waitForFirstFullscreenPart(tester);
        h.oneLivePlayer();
      } finally {
        await finishVideo(tester, h);
      }
    },
  );

  testWidgets('detail shows one video and lets the part list choose another', (
    tester,
  ) async {
    final work = SourceWork.fromJson('sample.one', {
      'id': 'parts-with-list',
      'title': 'Video parts with a list',
      'assets': [
        {...videoAsset(), 'id': 'first', 'title': 'Opening'},
        {...videoAsset(), 'id': 'second', 'title': 'Second'},
      ],
      'playbackSequence': {
        'assetIds': ['first', 'second'],
        'autoAdvance': true,
      },
    });
    final h = await HandoffHarness.mount(tester, work: work);
    h.registry.response = Future.value(work.data);
    try {
      await h.open(tester);
      final detail = find.byType(SourceWorkDetail);
      final videos = find.descendant(
        of: detail,
        matching: find.byType(GalleryInlineVideo),
      );
      expect(videos, findsOneWidget);
      expect(tester.widget<GalleryInlineVideo>(videos).asset['id'], 'first');
      final target = find.byKey(
        const ValueKey(('detail-video-part', 'second')),
      );
      await tester.ensureVisible(target);
      await tester.tap(target);
      await settleVideo(tester);
      await settleVideo(tester);
      expect(videos, findsOneWidget);
      expect(tester.widget<GalleryInlineVideo>(videos).asset['id'], 'second');
      expect(tester.widget<Semantics>(target).properties.selected, isTrue);
      expect(h.registry.opened.map((item) => item.id), ['first', 'second']);
      expect(h.platform.playing, {2});
      expect(h.platform.released, {1});
    } finally {
      await finishVideo(tester, h);
    }
  });

  testWidgets(
    'fullscreen directory changes a single-part episode without leaving fullscreen',
    (tester) async {
      SourceWork entry(String id) => SourceWork.fromJson('sample.one', {
        'id': id,
        'type': 'video',
        'title': 'Episode $id',
        'assets': [
          {...videoAsset(), 'id': 'first'},
        ],
      });
      final one = entry('one'), two = entry('two');
      final h = await HandoffHarness.mount(
        tester,
        work: one,
        episodes: [one, two],
      );
      h.registry.response = Future.value(one.data);
      try {
        await h.open(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(SourceWorkDetail),
            matching: find.byTooltip('全屏播放'),
          ),
        );
        await waitForFirstFullscreenPart(tester);
        await tester.tap(find.byKey(const ValueKey('video-episodes-button')));
        await tester.pumpAndSettle();
        h.registry.response = Future.value(two.data);
        await tester.tap(
          find.byKey(const ValueKey(('fullscreen-episode', 'two'))),
        );
        await settleVideo(tester);
        await settleVideo(tester);
        await waitForFirstFullscreenPart(tester);
        expect(
          tester
              .widget<SourceMediaViewer>(find.byType(SourceMediaViewer))
              .work
              .id,
          'two',
        );
        expect(h.platform.playing, {2});
        expect(h.platform.released, {1});
      } finally {
        await finishVideo(tester, h);
      }
    },
  );

  testWidgets(
    'fullscreen directory changes parts and works, preserves cancel and exits to the selected work',
    (tester) async {
      SourceWork entry(String id) => SourceWork.fromJson('sample.one', {
        'id': id,
        'type': 'video',
        'title': 'Episode $id',
        'assets': [
          for (final part in ['first', 'second'])
            {...videoAsset(), 'id': part, 'title': 'Part $part'},
        ],
        'playbackSequence': {
          'assetIds': ['first', 'second'],
          'autoAdvance': false,
        },
      });
      final one = entry('one'), two = entry('two');
      final h = await HandoffHarness.mount(
        tester,
        work: one,
        episodes: [one, two],
      );
      h.registry.response = Future.value(one.data);
      Future<void> openDrawer() async {
        final button = find
            .byKey(const ValueKey('video-episodes-button'))
            .hitTestable();
        if (button.evaluate().isEmpty) {
          await tester.tapAt(const Offset(145, 170));
          await tester.pump(const Duration(milliseconds: 400));
        }
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      try {
        await h.open(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(SourceWorkDetail),
            matching: find.byTooltip('全屏播放'),
          ),
        );
        await waitForFirstFullscreenPart(tester);
        await openDrawer();
        final episode = find.byKey(
          const ValueKey(('fullscreen-episode', 'two')),
        );
        expect(episode, findsOneWidget);
        expect(find.byIcon(Icons.close).hitTestable(), findsNothing);
        await tester.tapAt(const Offset(25, 220));
        await tester.pumpAndSettle();
        h.oneLivePlayer();
        await openDrawer();
        await tester.tap(
          find.byKey(const ValueKey(('fullscreen-part', 'second'))),
        );
        await settleVideo(tester);
        await settleVideo(tester);
        expect(h.registry.opened.last.id, 'second');
        expect(h.platform.playing, isNotEmpty);
        await openDrawer();
        expect(h.platform.playing, {2});
        final pending = Completer<Map<String, dynamic>>();
        h.registry.response = pending.future;
        await tester.tap(episode);
        await tester.pump();
        await tester.binding.handlePopRoute();
        await settleVideo(tester);
        pending.complete(two.data);
        await settleVideo(tester);
        expect(h.platform.playing, {2});
        expect(
          tester
              .widget<SourceMediaViewer>(find.byType(SourceMediaViewer))
              .work
              .id,
          'one',
        );
        await openDrawer();
        h.registry.response = Future.value({
          ...two.data,
          'assets': [],
          'playbackSequence': null,
        });
        await tester.tap(episode);
        await settleVideo(tester);
        expect(episode, findsOneWidget);
        expect(h.registry.opened.last.id, 'second');
        expect(h.platform.created, 2);
        expect(h.platform.released, {1});
        expect(h.platform.playing, {2});
        expect(h.registry.opened.map((ref) => ref.id), ['first', 'second']);
        h.registry.response = Future.value(two.data);
        await tester.tap(episode);
        await settleVideo(tester);
        await settleVideo(tester);
        await waitForFirstFullscreenPart(tester);
        expect(
          tester
              .widget<SourceMediaViewer>(find.byType(SourceMediaViewer))
              .work
              .id,
          'two',
        );
        expect(h.platform.playing, hasLength(1));
        h.router.pop();
        // The playing indicator repeats while playback is active.
        for (var i = 0; i < 6; i++) {
          await settleVideo(tester);
        }
        expect(find.byType(SourceMediaViewer), findsNothing);
        expect(
          tester
              .widget<SourceWorkDetail>(find.byType(SourceWorkDetail))
              .workRef
              .id,
          'two',
        );
        expect(tester.takeException(), isNull);
      } finally {
        await finishVideo(tester, h);
      }
    },
  );

  for (final layout in ['vertical', 'horizontal']) {
    for (final reverseMetadata in [false, true]) {
      testWidgets(
        'detail fullscreen continues and returns paused: $layout, reordered=$reverseMetadata',
        (tester) async {
          final work = SourceWork.fromJson('sample.one', {
            'id': 'nested-fullscreen-parts',
            'title': 'Two parts from detail',
            'assets': [
              for (final id in ['first', 'second']) {...videoAsset(), 'id': id},
            ],
            'playbackSequence': {
              'assetIds': ['first', 'second'],
              'autoAdvance': true,
            },
          });
          final h = await HandoffHarness.mount(tester, work: work);
          h.registry.response = Future.value(work.data);
          try {
            await h.registry.gallery.setDisplay(
              work.instanceId,
              'detailLayout',
              layout,
            );
            await h.open(tester);
            h.registry.response = Future.delayed(
              const Duration(milliseconds: 1200),
              () => {
                ...work.data,
                if (reverseMetadata) 'assets': work.assets.reversed.toList(),
              },
            );
            await tester.tap(
              find.descendant(
                of: find.byType(SourceWorkDetail),
                matching: find.byTooltip('全屏播放'),
              ),
            );
            await settleVideo(tester);
            await waitForFirstFullscreenPart(tester);
            h.oneLivePlayer();
            h.platform.finish(1);
            await settleVideo(tester);
            await settleVideo(tester);
            final playing = tester
                .widgetList<VideoPlayerControls>(
                  find.byType(VideoPlayerControls),
                )
                .singleWhere(
                  (video) => video.active && video.player.engine != null,
                );
            expect(playing.media.id, 'second');
            expect(playing.fullscreen, isTrue);
            expect(h.registry.opened.map((ref) => ref.id), ['first', 'second']);
            expect(h.platform.playing, {2});
            h.platform.finish(2);
            await settleVideo(tester);
            expect(h.platform.playing, isEmpty);
            expect(h.registry.opened, hasLength(2));
            await h.back(tester);
            expect(find.byType(SourceWorkDetail), findsOneWidget);
            final second = find.descendant(
              of: find.byType(SourceWorkDetail),
              matching: find.byWidgetPredicate(
                (v) => v is GalleryInlineVideo && v.asset['id'] == 'second',
              ),
            );
            final bounds = tester.getRect(second);
            final visible = bounds.intersect(
              Offset.zero &
                  tester.view.physicalSize / tester.view.devicePixelRatio,
            );
            expect(visible.height / bounds.height, greaterThanOrEqualTo(.6));
            expect(h.platform.playing, isEmpty);
            await h.back(tester);
            await settleVideo(tester);
            expect(h.platform.playing, isEmpty);
            expect(
              h.registry.opened.where((ref) => ref.id == 'first'),
              hasLength(1),
            );
            expect(h.data!.videoHandoff!.current, isFalse);
          } finally {
            await finishVideo(tester, h);
          }
        },
      );
    }
  }

  for (final interruption in ['route removed', 'account changed']) {
    testWidgets('nested fullscreen releases playback after $interruption', (
      tester,
    ) async {
      final work = SourceWork.fromJson('sample.one', {
        'id': 'nested-interruption',
        'title': 'Nested interruption',
        'assets': [
          for (final id in ['first', 'second']) {...videoAsset(), 'id': id},
        ],
        'playbackSequence': {
          'assetIds': ['first', 'second'],
          'autoAdvance': true,
        },
      });
      final h = await HandoffHarness.mount(tester, work: work);
      h.registry.response = Future.value(work.data);
      try {
        await h.open(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(SourceWorkDetail),
            matching: find.byTooltip('全屏播放'),
          ),
        );
        await settleVideo(tester);
        final fullControls = find.byWidgetPredicate(
          (v) =>
              v is VideoPlayerControls &&
              v.fullscreen &&
              v.active &&
              v.player.engine != null,
        );
        for (var i = 0; i < 8 && fullControls.evaluate().isEmpty; i++) {
          await settleVideo(tester);
        }
        expect(fullControls, findsOneWidget);
        if (interruption == 'route removed') {
          h.router.go('/other');
          await tester.pumpAndSettle();
        } else {
          h.registry.epoch++;
        }
        await settleVideo(tester);
        expect(h.platform.playing, isEmpty);
        expect(h.registry.opened, hasLength(1));
        expect(h.data!.videoHandoff!.current, isFalse);
      } finally {
        await finishVideo(tester, h);
      }
    });
  }

  for (final reverseMetadata in [false, true]) {
    testWidgets(
      'card fullscreen returns to the current part paused, reordered=$reverseMetadata',
      (tester) async {
        final work = SourceWork.fromJson('sample.one', {
          'id': 'card-fullscreen-parts',
          'assets': [
            for (final id in ['first', 'second']) {...videoAsset(), 'id': id},
          ],
          'playbackSequence': {
            'assetIds': ['first', 'second'],
            'autoAdvance': true,
          },
        });
        final h = await HandoffHarness.mount(tester, work: work);
        h.registry.response = Future.delayed(
          const Duration(milliseconds: 1200),
          () => {
            ...work.data,
            if (reverseMetadata) 'assets': work.assets.reversed.toList(),
          },
        );
        try {
          final original = controls(tester);
          await tester.tap(find.byTooltip('全屏播放'));
          await settleVideo(tester);
          expect(h.registry.detailReads, 1);
          await waitForFirstFullscreenPart(tester);
          expect(controls(tester), same(original));
          h.oneLivePlayer();
          // Retained routes can show the same player; count the current view.
          expect(
            find.descendant(
              of: find.byType(SourceMediaViewer),
              matching: find.byKey(const ValueKey('handoff-native-video-view')),
            ),
            findsOneWidget,
          );
          h.platform.finish(1);
          await settleVideo(tester);
          await settleVideo(tester);
          expect(h.registry.opened.map((ref) => ref.id), ['first', 'second']);
          expect(h.platform.playing, {2});
          expect(find.byType(SourceMediaViewer), findsOneWidget);
          expect(h.registry.detailReads, 1);
          await h.back(tester);
          expect(find.byType(SourceMediaViewer), findsNothing);
          expect(
            tester
                .widget<GalleryPostMediaStrip>(
                  find.byType(GalleryPostMediaStrip),
                )
                .initialPage,
            reverseMetadata ? 0 : 1,
          );
          expect(
            tester
                .widgetList<GalleryInlineVideo>(find.byType(GalleryInlineVideo))
                .singleWhere((video) => video.active)
                .asset['id'],
            'second',
          );
          expect(h.platform.playing, isEmpty);
          await settleVideo(tester);
          expect(h.platform.playing, isEmpty);
          expect(h.platform.released, contains(1));
        } finally {
          await finishVideo(tester, h);
        }
      },
    );
  }

  testWidgets('scrolling away cancels a pending fullscreen detail read', (
    tester,
  ) async {
    final pending = Completer<Map<String, dynamic>>();
    final work = SourceWork.fromJson('sample.one', {
      'id': 'pending-fullscreen',
      'assets': [
        for (final id in ['first', 'second']) {...videoAsset(), 'id': id},
      ],
      'playbackSequence': {
        'assetIds': ['first', 'second'],
        'autoAdvance': true,
      },
    });
    final h = await HandoffHarness.mount(
      tester,
      work: work,
      response: pending.future,
      trailingSpace: 1200,
    );
    try {
      await tester.tap(find.byTooltip('全屏播放'));
      await settleVideo(tester);
      expect(h.registry.detailReads, 1);
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -900),
      );
      await settleVideo(tester);
      expect(tester.getRect(find.byType(GalleryPostCard)).bottom, lessThan(0));
      pending.complete(work.data);
      await settleVideo(tester);
      await settleVideo(tester);
      expect(find.byType(SourceMediaViewer), findsNothing);
      expect(h.platform.playing, isEmpty);
    } finally {
      if (!pending.isCompleted) pending.complete(work.data);
      await finishVideo(tester, h);
    }
  });

  for (final entry in ['feed', 'detail']) {
    testWidgets('automatic next part retains sound and speed from $entry', (
      tester,
    ) async {
      final work = SourceWork.fromJson('sample.one', {
        'id': 'ugc-preferences',
        'title': 'Two parts with playback preferences',
        'assets': [
          {...videoAsset(), 'id': 'first'},
          {...videoAsset(), 'id': 'second'},
        ],
        'playbackSequence': {
          'assetIds': ['first', 'second'],
          'autoAdvance': true,
        },
      });
      final h = await HandoffHarness.mount(tester, work: work);
      try {
        final first = controls(tester);
        await first.setVolume(.35);
        await first.setSpeed(1.5);
        if (entry == 'detail') {
          h.registry.response = Future.value(work.data);
          await h.open(tester);
          final owner = find.descendant(
            of: find.byType(SourceWorkDetail),
            matching: find.byWidgetPredicate(
              (v) =>
                  v is VideoPlayerControls &&
                  v.active &&
                  v.player.engine != null,
            ),
          );
          for (var i = 0; i < 8 && owner.evaluate().isEmpty; i++) {
            await settleVideo(tester);
          }
          expect(owner, findsOneWidget);
        }
        h.platform.finish(1);
        await settleVideo(tester);
        await settleVideo(tester);
        expect(h.registry.opened.map((ref) => ref.id), ['first', 'second']);
        final second = controls(tester);
        expect(second.muted, isFalse);
        expect(second.volume, .35);
        expect(second.rate, 1.5);
        expect(h.platform.gains[2], .35);
        expect(h.platform.speeds[2], 1.5);
        expect(h.platform.playing, {2});
      } finally {
        await finishVideo(tester, h);
      }
    });
  }

  testWidgets('metadata refresh cannot reapply the previous part sound', (
    tester,
  ) async {
    final work = SourceWork.fromJson('sample.one', {
      'id': 'ugc-preferences-refresh',
      'title': 'Two parts with refreshed media',
      'assets': [
        {...videoAsset(), 'id': 'first'},
        {...videoAsset(), 'id': 'second'},
      ],
      'playbackSequence': {
        'assetIds': ['first', 'second'],
        'autoAdvance': true,
      },
    });
    final h = await HandoffHarness.mount(tester, work: work);
    try {
      await controls(tester).setVolume(.35);
      h.platform.finish(1);
      await settleVideo(tester);
      await settleVideo(tester);
      expect(h.registry.opened.map((ref) => ref.id), ['first', 'second']);
      await controls(tester).setMuted(true);
      h.presentation.value = SourceWork.fromJson(work.instanceId, {
        ...work.data,
        'assets': [
          work.assets.first,
          {...work.assets.last, 'width': 800},
        ],
      });
      await settleVideo(tester);
      await settleVideo(tester);
      expect(h.registry.opened.map((ref) => ref.id), [
        'first',
        'second',
        'second',
      ]);
      expect(controls(tester).muted, isTrue);
      expect(h.platform.gains[3], 0);
    } finally {
      await finishVideo(tester, h);
    }
  });

  testWidgets('finished video stays finished across detail and return', (
    tester,
  ) async {
    final h = await HandoffHarness.mount(tester);
    final source = controls(tester);
    h.platform.finish(1);
    await settleVideo(tester);
    expect(source.completed, isTrue);
    expect(h.platform.playing, isEmpty);
    await h.open(tester);
    h.oneLivePlayer();
    expect(controls(tester), same(source));
    expect(source.completed, isTrue);
    await h.back(tester);
    h.oneLivePlayer();
    expect(source.completed, isTrue);
    expect(h.platform.playing, isEmpty);
    await finishVideo(tester, h);
  });

  testWidgets('platform-paused video does not restart on transfer or return', (
    tester,
  ) async {
    final h = await HandoffHarness.mount(tester);
    final source = controls(tester);
    await source.pause();
    await h.open(tester);
    h.oneLivePlayer();
    expect(h.platform.playing, isEmpty);
    await h.back(tester);
    h.oneLivePlayer();
    expect(h.platform.playing, isEmpty);
    await finishVideo(tester, h);
  });

  testWidgets(
    'network failure pauses the retained frame instead of leaving uncontrolled audio',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      final h = await HandoffHarness.mount(tester, response: pending.future);
      final source = controls(tester);
      await source.setMuted(false);
      await h.open(tester, pending: true);
      pending.completeError(StateError('Network unavailable'));
      await settleVideo(tester);
      h.oneLivePlayer();
      expect(h.platform.playing, isEmpty);
      expect(
        h.data!.videoHandoff!.placeholder(h.work, h.work.assets.first),
        isNotNull,
      );
      await h.back(tester);
      h.oneLivePlayer();
      expect(h.platform.playing, isEmpty);
      await finishVideo(tester, h);
    },
  );

  testWidgets(
    'rejected shared player retry reauthorizes detail without disposing its source owner',
    (tester) async {
      final h = await HandoffHarness.mount(tester);
      await h.open(tester);
      await h.registry.gallery.setDisplay(
        h.work.instanceId,
        'restrictedMask',
        true,
      );
      await settleVideo(tester);
      expect(h.platform.released, {1});
      expect(h.data!.videoHandoff!.current, isFalse);
      await tester.tap(find.text('重试').first);
      await tester.pumpAndSettle();
      await settleVideo(tester);
      expect(h.registry.detailReads, 2);
      expect(h.platform.created, 1);
      expect(h.registry.opened, hasLength(1));
      await h.back(tester);
      await finishVideo(tester, h);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('capture never lends a different asset or a different work', (
    tester,
  ) async {
    final h = await HandoffHarness.mount(tester);
    expect(
      GalleryInlineVideo.capture(h.registry, h.work, 'other-asset'),
      isNull,
    );
    expect(
      GalleryInlineVideo.capture(h.registry, videoWork('other-work'), 'video'),
      isNull,
    );
    h.oneLivePlayer();
    await finishVideo(tester, h);
  });

  testWidgets(
    'detail removing the selected asset does not reuse its old stream',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      final h = await HandoffHarness.mount(tester, response: pending.future);
      await h.open(tester, pending: true);
      pending.complete({
        'id': h.work.id,
        'assets': [
          {...videoAsset(), 'id': 'replacement'},
        ],
      });
      await settleVideo(tester);
      expect(h.data!.videoHandoff!.current, isFalse);
      expect(h.platform.playing, isEmpty);
      expect(h.platform.created, 1);
      expect(h.registry.opened, hasLength(1));
      expect(h.platform.released, {1});
      await h.back(tester);
      await finishVideo(tester, h);
    },
  );

  testWidgets('delayed accepted detail adopts the existing live frame', (
    tester,
  ) async {
    final pending = Completer<Map<String, dynamic>>();
    final h = await HandoffHarness.mount(tester, response: pending.future);
    final source = controls(tester);
    await h.open(tester, pending: true);
    pending.complete(h.work.data);
    await tester.pumpAndSettle();
    await settleVideo(tester);
    expect(controls(tester), same(source));
    h.oneLivePlayer();
    expect(h.platform.playing, {1});
    await h.back(tester);
    h.oneLivePlayer();
    await finishVideo(tester, h);
  });

  testWidgets(
    'background during detail loading cannot resume sound after acceptance',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      final h = await HandoffHarness.mount(tester, response: pending.future);
      await controls(tester).setMuted(false);
      await h.open(tester, pending: true);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await settleVideo(tester);
      expect(h.platform.playing, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      pending.complete(h.work.data);
      await tester.pumpAndSettle();
      await settleVideo(tester);
      h.oneLivePlayer();
      expect(h.platform.playing, isEmpty);
      await h.back(tester);
      h.oneLivePlayer();
      expect(h.platform.playing, isEmpty);
      await finishVideo(tester, h);
    },
  );

  testWidgets(
    'replacing both routes releases the shared session exactly once',
    (tester) async {
      final h = await HandoffHarness.mount(tester);
      await h.open(tester);
      h.router.go('/other');
      await tester.pumpAndSettle();
      await settleVideo(tester);
      expect(h.platform.created, 1);
      expect(h.platform.released, {1});
      expect(h.platform.playing, isEmpty);
      await finishVideo(tester, h);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unused capture returns ownership without leaking a route loan', (
    tester,
  ) async {
    final h = await HandoffHarness.mount(tester);
    final source = controls(tester);
    final loan = GalleryInlineVideo.capture(h.registry, h.work, 'video');
    expect(loan, isNotNull);
    await tester.pumpAndSettle();
    await settleVideo(tester);
    expect(loan!.current, isFalse);
    expect(controls(tester), same(source));
    h.oneLivePlayer();
    expect(h.platform.playing, {1});
    await finishVideo(tester, h);
  });

  for (final horizontal in [false, true]) {
    testWidgets(
      'selected second video stays selected in ${horizontal ? 'horizontal' : 'vertical'} detail',
      (tester) async {
        final work = SourceWork.fromJson('sample.one', {
          'id': 'continuity',
          'title': 'continuity',
          'assets': [
            videoAsset(),
            {...videoAsset(), 'id': 'second-video'},
          ],
        });
        final h = await HandoffHarness.mount(
          tester,
          work: work,
          response: Future.value(work.data),
        );
        await h.registry.gallery.setDisplay(
          work.instanceId,
          'detailLayout',
          horizontal ? 'horizontal' : 'vertical',
        );
        final next = find.descendant(
          of: find.byKey(const ValueKey('post-strip-item:1')),
          matching: find.byType(GalleryInlineVideo),
        );
        await tester.tapAt(
          tester.getRect(next).centerLeft + const Offset(50, 0),
        );
        await settleVideo(tester);
        expect(h.platform.playing, {2});
        final source = controls(tester);
        await h.open(tester);
        expect(controls(tester), same(source));
        expect(source.reference.id, 'second-video');
        expect(h.data!.videoHandoff!.assetId, 'second-video');
        expect(h.platform.created, 2);
        expect(h.registry.opened, hasLength(2));
        expect(h.platform.released, {1});
        await h.back(tester);
        expect(controls(tester), same(source));
        expect(h.platform.created, 2);
        expect(h.platform.released, {1});
        expect(h.platform.playing, {2});
        await finishVideo(tester, h);
        expect(h.platform.released, {1, 2});
      },
    );
  }
}
