import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_video.dart';
import 'package:wowgallery/features/source_host/gallery_inline_video.dart';
import 'package:wowgallery/features/source_host/gallery_post_card.dart';
import 'package:wowgallery/features/source_host/primary_navigation.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/features/source_host/source_session.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/playback_session.dart';
import 'gallery_video_resume_test.dart' show ResumeFixture, ResumePlatform;
import 'source_host_test.dart' show fixture;

Map<String, dynamic> videoAsset() => {
  'id': 'video',
  'mediaKind': 'video',
  'mimeType': 'video/mp4',
  'width': 640,
  'height': 360,
  'variants': [
    {
      'id': 'original',
      'mimeType': 'video/mp4',
      'purposes': ['playback'],
    },
  ],
};

SourceWork videoWork(String id) => SourceWork.fromJson('sample.one', {
  'id': id,
  'title': id,
  'assets': [videoAsset()],
});

class InlineRegistry extends ResumeFixture {
  InlineRegistry(super.store);
  final opened = <AssetRef>[];
  int epoch = 0;
  @override
  int accountVersion(String id) => epoch;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    if (operation == 'getWork') {
      return Future.value({
        'id': parameters['id'],
        'title': 'Inline detail',
        'assets': [videoAsset()],
      });
    }
    return super.call(id, operation, parameters, cancellation: cancellation);
  }

  @override
  Future<PlaybackSession> openPlayback(
    AssetRef ref, {
    String? variantId,
    PluginCancellation? cancellation,
  }) {
    opened.add(ref);
    return super.openPlayback(
      ref,
      variantId: variantId,
      cancellation: cancellation,
    );
  }
}

class InlinePlatform extends ResumePlatform {
  final firstRelease = Completer<void>();
  int created = 0;
  final playing = <int>{};
  final gains = <int, double>{};
  final speeds = <int, double>{};
  final released = <int>{};
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async =>
      ++created;
  @override
  Future<void> play(int id) async {
    playing.add(id);
  }

  @override
  Future<void> pause(int id) async {
    playing.remove(id);
  }

  @override
  Future<void> setVolume(int id, double value) async {
    gains[id] = value;
  }

  @override
  Future<void> setPlaybackSpeed(int id, double value) async {
    speeds[id] = value;
  }

  @override
  Future<Duration> getPosition(int id) async => const Duration(seconds: 4);
  @override
  Future<void> dispose(int id) async {
    released.add(id);
    playing.remove(id);
    if (!firstRelease.isCompleted) firstRelease.complete();
  }
}

Future<void> settleVideo(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
  await tester.pump();
}

Future<void> closeVideo(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 40)),
  );
  await tester.pump();
}

void main() {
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

  testWidgets('root motion stops inline playback without visibility polling', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = InlineRegistry((await fixture()).store);
    final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    addTearDown(() => closeVideo(tester));
    final interactive = ValueNotifier(true);
    addTearDown(interactive.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: interactive,
          builder: (_, value, child) => PrimaryPageScope(
            id: 'browse',
            selected: true,
            interactive: value,
            onDescription: null,
            child: child!,
          ),
          child: Scaffold(
            body: GalleryInlineVideo(
              registry,
              videoWork('root'),
              videoAsset(),
              autoPlay: true,
            ),
          ),
        ),
      ),
    );
    await settleVideo(tester);
    expect(platform.playing, isNotEmpty);
    final opened = registry.opened.length;
    interactive.value = false;
    await tester.pump();
    await tester.pump();
    expect(platform.playing, isEmpty);
    // Drain native/stream completion turns without advancing the 150ms arbiter.
    for (
      var turn = 0;
      turn < 20 && !platform.firstRelease.isCompleted;
      turn++
    ) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(platform.released, contains(1));
    expect(registry.opened, hasLength(opened));
  });
  testWidgets(
    'viewport selects one silent autoplay and manual pause survives scrolling',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = InlineRegistry((await fixture()).store);
      final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = old);
      final scroll = ScrollController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  GalleryInlineVideo(
                    registry,
                    videoWork('first'),
                    videoAsset(),
                    autoPlay: true,
                  ),
                  const SizedBox(height: 400),
                  GalleryInlineVideo(
                    registry,
                    videoWork('second'),
                    videoAsset(),
                    autoPlay: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await settleVideo(tester);
      expect(registry.opened.map((r) => r.work.id), ['first']);
      expect(platform.playing, {1});
      expect(platform.gains[1], 0);
      scroll.jumpTo(700);
      await settleVideo(tester);
      expect(registry.opened.map((r) => r.work.id), ['first', 'second']);
      expect(platform.playing, {2});
      expect(platform.released, contains(1));
      await tester.tap(find.byTooltip('暂停'));
      await settleVideo(tester);
      expect(platform.playing, isEmpty);
      scroll.jumpTo(0);
      await settleVideo(tester);
      scroll.jumpTo(700);
      await settleVideo(tester);
      expect(platform.playing, isEmpty);
      expect(find.byTooltip('播放').hitTestable(), findsOneWidget);
      await closeVideo(tester);
      scroll.dispose();
    },
  );

  testWidgets(
    'inline manual play and fullscreen retain one session and playing position',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = InlineRegistry((await fixture()).store);
      final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = old);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryInlineVideo(
              registry,
              videoWork('manual'),
              videoAsset(),
            ),
          ),
        ),
      );
      await settleVideo(tester);
      expect(registry.opened, isEmpty);
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      await tester.tap(find.byTooltip('播放视频'));
      await settleVideo(tester);
      expect(platform.playing, {1});
      expect(registry.opened, hasLength(1));
      await tester.tap(find.byTooltip('全屏播放'));
      await tester.pumpAndSettle();
      await settleVideo(tester);
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      expect(find.byIcon(Icons.fullscreen_exit), findsNothing);
      expect(platform.playing, {1});
      expect(platform.created, 1);
      expect(registry.opened, hasLength(1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await settleVideo(tester);
      expect(platform.playing, {1});
      expect(platform.created, 1);
      expect(registry.opened, hasLength(1));
      await closeVideo(tester);
    },
  );
  testWidgets('post card autoplays inline without opening detail or viewer', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = InlineRegistry((await fixture()).store);
    final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    var navigations = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GalleryPostCard(
              registry: registry,
              work: videoWork('post'),
              settings: const {},
              sourceBadge: const SizedBox(),
              actions: const [],
              onAction: (_) {},
              onMore: () {},
              onDetail: () => navigations++,
              onLongPress: () {},
            ),
          ),
        ),
      ),
    );
    await settleVideo(tester);
    expect(platform.playing, {1});
    expect(platform.gains[1], 0);
    expect(navigations, 0);
    await tester.tap(find.byTooltip('暂停'));
    await settleVideo(tester);
    expect(platform.playing, isEmpty);
    expect(navigations, 0);
    await closeVideo(tester);
  });

  testWidgets('dragging a playing inline video scrolls the surrounding feed', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = InlineRegistry((await fixture()).store);
    final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    final scroll = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: [
                GalleryPostCard(
                  registry: registry,
                  work: videoWork('drag'),
                  settings: const {},
                  sourceBadge: const SizedBox(),
                  actions: const [],
                  onAction: (_) {},
                  onMore: () {},
                  onDetail: () => fail('video drag must scroll the feed'),
                  onLongPress: () {},
                ),
                const SizedBox(height: 1400),
              ],
            ),
          ),
        ),
      ),
    );
    await settleVideo(tester);
    expect(platform.playing, {1});
    await tester.dragFrom(const Offset(200, 200), const Offset(0, -400));
    await settleVideo(tester);
    expect(scroll.offset, greaterThan(250));
    expect(platform.playing, isEmpty);
    await closeVideo(tester);
    scroll.dispose();
  });

  testWidgets('player popup keeps engine ownership and permission context', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = InlineRegistry((await fixture()).store);
    final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GalleryInlineVideo(
            registry,
            videoWork('popup'),
            videoAsset(),
            autoPlay: true,
          ),
        ),
      ),
    );
    await settleVideo(tester);
    await tester.tap(find.byTooltip('倍速'));
    await tester.pumpAndSettle();
    await settleVideo(tester);
    expect(platform.playing, {1});
    expect(platform.created, 1);
    expect(registry.opened, hasLength(1));
    await tester.tap(
      find.ancestor(
        of: find.text('1.5 倍'),
        matching: find.byType(CheckedPopupMenuItem<double>),
      ),
    );
    await tester.pumpAndSettle();
    await settleVideo(tester);
    expect(platform.playing, {1});
    expect(platform.created, 1);
    expect(registry.opened, hasLength(1));
    expect(platform.speeds[1], 1.5);
    await closeVideo(tester);
  });

  testWidgets(
    'a neighboring post attachment can be selected and played inline',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = InlineRegistry((await fixture()).store);
      final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = old);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'two-videos',
        'assets': [
          videoAsset(),
          {...videoAsset(), 'id': 'second-video'},
        ],
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GalleryPostCard(
                registry: registry,
                work: work,
                settings: const {},
                sourceBadge: const SizedBox(),
                actions: const [],
                onAction: (_) {},
                onMore: () {},
                onDetail: () => fail('video must not open detail'),
                onLongPress: () {},
              ),
            ),
          ),
        ),
      );
      await settleVideo(tester);
      expect(registry.opened.map((ref) => ref.id), ['video']);
      final next = find.descendant(
        of: find.byKey(const ValueKey('post-strip-item:1')),
        matching: find.byType(GalleryInlineVideo),
      );
      await tester.tapAt(tester.getRect(next).centerLeft + const Offset(50, 0));
      await settleVideo(tester);
      expect(registry.opened.map((ref) => ref.id), ['video', 'second-video']);
      expect(platform.playing, {2});
      await closeVideo(tester);
    },
  );

  testWidgets(
    'inactive tab and background stop playback without restoring sound',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = InlineRegistry((await fixture()).store);
      final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = old);
      final enabled = ValueNotifier(true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: enabled,
              builder: (_, value, __) => TickerMode(
                enabled: value,
                child: GalleryInlineVideo(
                  registry,
                  videoWork('tab'),
                  videoAsset(),
                  autoPlay: true,
                ),
              ),
            ),
          ),
        ),
      );
      await settleVideo(tester);
      await tester.tap(find.byTooltip('开启声音'));
      await settleVideo(tester);
      expect(platform.gains[1], 1);
      enabled.value = false;
      await settleVideo(tester);
      expect(platform.playing, isEmpty);
      enabled.value = true;
      await settleVideo(tester);
      expect(platform.playing, isEmpty);
      // Explicit replay still works after an unmuted player was evicted.
      await tester.tap(find.byType(GalleryInlineVideo));
      await settleVideo(tester);
      expect(platform.playing, isNotEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await settleVideo(tester);
      expect(platform.playing, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settleVideo(tester);
      expect(platform.playing, isEmpty);
      await closeVideo(tester);
      enabled.dispose();
    },
  );

  testWidgets('an open player menu cannot keep a hidden tab playing', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = InlineRegistry((await fixture()).store);
    final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    final enabled = ValueNotifier(true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (_, value, __) => TickerMode(
              enabled: value,
              child: GalleryInlineVideo(
                registry,
                videoWork('menu-tab'),
                videoAsset(),
                autoPlay: true,
              ),
            ),
          ),
        ),
      ),
    );
    await settleVideo(tester);
    await tester.tap(find.byTooltip('倍速'));
    await tester.pumpAndSettle();
    await settleVideo(tester);
    expect(platform.playing, {1});
    enabled.value = false;
    await settleVideo(tester);
    expect(platform.playing, isEmpty);
    expect(platform.released, contains(1));
    await closeVideo(tester);
    enabled.dispose();
  });

  testWidgets('manual inline replay works after leaving an unmuted video', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = InlineRegistry((await fixture()).store);
    final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    final enabled = ValueNotifier(true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (_, value, __) => TickerMode(
              enabled: value,
              child: GalleryInlineVideo(
                registry,
                videoWork('manual-replay'),
                videoAsset(),
              ),
            ),
          ),
        ),
      ),
    );
    await settleVideo(tester);
    await tester.tap(find.byTooltip('播放视频'));
    await settleVideo(tester);
    await tester.tap(find.byTooltip('开启声音'));
    await settleVideo(tester);
    expect(platform.gains[1], 1);
    enabled.value = false;
    await settleVideo(tester);
    enabled.value = true;
    await settleVideo(tester);
    expect(platform.playing, isEmpty);
    expect(platform.created, 1);
    await tester.tap(find.byType(GalleryInlineVideo));
    await settleVideo(tester);
    expect(platform.playing, {2});
    expect(platform.gains[2], 1);
    await closeVideo(tester);
    enabled.dispose();
  });

  testWidgets('detail plays in place and account change prevents reopening', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final registry = InlineRegistry((await fixture()).store);
    final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: const MaterialApp(
          home: SourceWorkDetail(WorkRef('sample.one', 'detail')),
        ),
      ),
    );
    await settleVideo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(GalleryInlineVideo), findsOneWidget);
    expect(registry.opened, hasLength(1));
    expect(find.byTooltip('播放视频'), findsNothing);
    expect(platform.playing, {1});
    expect(find.byType(SourceWorkDetail), findsOneWidget);
    expect(find.byTooltip('全屏播放'), findsOneWidget);
    registry.epoch++;
    await settleVideo(tester);
    expect(platform.playing, isEmpty);
    await tester.tap(find.byType(GalleryInlineVideo));
    await settleVideo(tester);
    expect(registry.opened, hasLength(1));
    expect(platform.playing, isEmpty);
    await closeVideo(tester);
  });

  testWidgets(
    'detail fullscreen survives orientation changes without losing the player',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(355, 790);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final registry = InlineRegistry((await fixture()).store);
      final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = old);
      final observer = SourceSessionRouteObserver();
      final router = GoRouter(
        initialLocation: '/rotate',
        observers: [observer],
        routes: [
          GoRoute(
            path: '/rotate',
            builder: (_, __) => const SourceSessionHost(
              'sample.one',
              SourceWorkDetail(WorkRef('sample.one', 'rotate')),
            ),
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
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await settleVideo(tester);
      await tester.pumpAndSettle();
      expect(platform.playing, {1});
      await tester.tap(find.byTooltip('全屏播放'));
      await settleVideo(tester);
      tester.view.physicalSize = const Size(1071, 480);
      await tester.pumpAndSettle();
      await settleVideo(tester);
      expect(platform.playing, {1});
      await tester.binding.handlePopRoute();
      tester.view.physicalSize = const Size(355, 790);
      await tester.pumpAndSettle();
      await settleVideo(tester);
      expect(platform.created, 1);
      expect(platform.released, isEmpty);
      expect(platform.playing, {1});
      expect(registry.opened, hasLength(1));
      expect(find.byTooltip('播放视频'), findsNothing);
      await closeVideo(tester);
    },
  );

  testWidgets(
    'post fullscreen retains ownership until pop animation and rotation finish',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(355, 790);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final registry = InlineRegistry((await fixture()).store);
      final old = VideoPlayerPlatform.instance, platform = InlinePlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = old);
      final asset = {...videoAsset(), 'width': 720, 'height': 720};
      final work = SourceWork.fromJson('sample.one', {
        'id': 'post-rotate',
        'assets': [asset],
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const SizedBox(height: 300),
                  GalleryPostCard(
                    registry: registry,
                    work: work,
                    settings: const {},
                    sourceBadge: const SizedBox(),
                    actions: const [],
                    onAction: (_) {},
                    onMore: () {},
                    onDetail: () {},
                    onLongPress: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await settleVideo(tester);
      expect(platform.playing, {1});
      await tester.tap(find.byTooltip('全屏播放'));
      await settleVideo(tester);
      tester.view.physicalSize = const Size(1071, 480);
      await tester.pumpAndSettle();
      expect(platform.playing, {1});
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      expect(platform.released, isEmpty);
      tester.view.physicalSize = const Size(355, 790);
      await tester.pumpAndSettle();
      await settleVideo(tester);
      expect(platform.created, 1);
      expect(registry.opened, hasLength(1));
      expect(platform.playing, {1});
      await closeVideo(tester);
    },
  );

  testWidgets('one play control covers an unprepared video poster', (
    tester,
  ) async {
    final registry = ResumeFixture((await fixture()).store);
    final work = videoWork('work');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            child: GalleryVideo(
              registry,
              work,
              work.assets.first,
              active: false,
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
