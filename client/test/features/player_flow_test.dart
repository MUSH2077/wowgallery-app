import 'dart:async';
import 'dart:math';
import 'package:wowgallery/features/source_host/source_widgets.dart'
    show SourceScaffold;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/gallery_video.dart'
    show GalleryPlaybackWindows, GalleryVideoPoster;
import 'package:wowgallery/features/source_host/source_session.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_danmaku.dart';
import 'package:wowgallery/features/source_host/gallery_detail_preview.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';
import 'package:wowgallery/features/source_host/video_orientation.dart';
import 'package:wowgallery/features/source_host/settings_search_catalog.dart';
import 'package:wowgallery/features/source_host/video_player_controls.dart';
import 'package:wowgallery/plugins/playback_plan.dart';
import 'package:wowgallery/plugins/video_state.dart';

import '../plugins/video_playback_test.dart' show Engine;
import 'gallery_inline_video_test.dart'
    show videoAsset, closeVideo, settleVideo;
import 'gallery_video_detail_handoff_test.dart'
    show
        HandoffRegistry,
        HandoffPlatform,
        HandoffHarness,
        controls,
        finishVideo;
import 'source_host_test.dart' show fixture;
import 'video_player_controls_test.dart' show controlsPlayer;

void main() {
  testWidgets(
    'settled swipe alone reads detail and filtering keeps the current player',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const channel = MethodChannel('io.wowgallery.wowgallery/video');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'focus' ? true : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final r = HandoffRegistry((await fixture()).store)
        ..supportsVideoDetail = true;
      final old = VideoPlayerPlatform.instance;
      final platform = HandoffPlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = old);
      final works = [
        for (final id in ['a', 'b', 'c'])
          SourceWork.fromJson('sample.one', {
            'type': 'video',
            'id': id,
            'title': 'Video $id',
            'assets': [
              {
                ...videoAsset(),
                'width': id == 'b' ? 640 : 360,
                'height': id == 'b' ? 360 : 640,
              },
            ],
          }),
      ];
      final delayed = Completer<Map<String, dynamic>>();
      r.response = delayed.future;
      final more = Completer<List<WorkRef>>();
      var attempts = 0;
      final list = GalleryWorkSequence(
        'sample.one',
        works.map((w) => w.ref),
        loadedWorks: () => works,
        loadMore: () {
          attempts++;
          return more.future;
        },
        hasMore: () => !more.isCompleted,
      );
      final observer = SourceSessionRouteObserver();
      final container = ProviderContainer(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => r),
          sourceSessionObserverProvider.overrideWithValue(observer),
        ],
      );
      addTearDown(container.dispose);
      await container.read(sourceRegistryProvider.future);
      try {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              builder: (_, child) => GalleryPlaybackWindows(child: child!),
              navigatorObservers: [observer],
              home: SourceSessionHost(
                'sample.one',
                GalleryVideoFlow(
                  works.first.ref,
                  GalleryDetailRouteData.fromCard(
                    r,
                    works.first,
                    sequence: list,
                    preview: GalleryDetailPreview.capture(
                      r,
                      works.first,
                      r.browseSessionContext('sample.one'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        Finder poster(String id) => find.byWidgetPredicate(
          (w) => w is GalleryVideoPoster && w.work.id == id,
        );
        expect(poster('a'), findsOneWidget);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byType(SourceScaffold), findsNothing);
        expect(
          find.byKey(const ValueKey('video-flow-loading')),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);
        final back = find.byKey(const ValueKey('video-route-back'));
        expect(tester.getRect(back).top, 0);
        delayed.complete(works.first.data);
        await settleVideo(tester);
        expect(find.text('Video a'), findsOneWidget);
        expect(r.detailReads, 1);
        await tester.dragFrom(const Offset(180, 420), const Offset(0, -62));
        await tester.pumpAndSettle();
        expect(r.detailReads, 1);
        Future<void> choose(String label) async {
          expect(find.text('只看竖屏'), findsNothing);
          await tester.tap(find.byKey(const ValueKey('video-options-button')));
          await tester.pumpAndSettle();
          expect(find.text('播放范围'), findsOneWidget);
          await tester.tap(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(CheckedPopupMenuItem<String>),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
          await settleVideo(tester);
          expect(find.text(label), findsNothing);
        }

        await choose('全部视频');
        expect(r.detailReads, 1);
        expect(platform.created, 1);
        VideoPlayerControls view() => tester
            .widgetList<VideoPlayerControls>(find.byType(VideoPlayerControls))
            .singleWhere((item) => item.active && item.onSleep != null);
        final panel = view().onSleep!();
        await tester.pumpAndSettle();
        await tester.tap(find.text('15 分钟'));
        await tester.pumpAndSettle();
        await panel;
        expect(view().sleepLabel, startsWith('定时停播'));
        final next = Completer<Map<String, dynamic>>();
        r.response = next.future;
        await tester.flingFrom(
          const Offset(160, 600),
          const Offset(0, -510),
          1400,
        );
        await tester.pump();
        // Keep the decoded neighbor mounted through the first detail frame.
        final cover = tester.element(poster('b'));
        await tester.pump(const Duration(milliseconds: 600));
        for (var i = 0; i < 3; i++) {
          expect(tester.element(poster('b')), same(cover));
          await tester.pump();
        }
        expect(find.byType(SourceScaffold), findsNothing);
        expect(tester.getRect(back).top, 0);
        next.complete(works[1].data);
        await settleVideo(tester);
        await settleVideo(tester);
        expect(find.text('Video b'), findsOneWidget);
        expect(r.detailReads, 2);
        expect(r.opened.last.work.id, 'b');
        expect(view().sleepLabel, startsWith('定时停播'));
        expect(platform.playing.length, 1);
        r.response = Future.value(works.last.data);
        await choose('只看竖屏');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await settleVideo(tester);
        await settleVideo(tester);
        expect(find.text('Video c'), findsOneWidget);
        expect(view().sleepLabel, startsWith('定时停播'));
        expect(r.detailReads, 3);
        final pages = tester
            .widget<PageView>(find.byType(PageView))
            .controller!;
        final drag = await tester.startGesture(const Offset(164, 710));
        await drag.moveBy(const Offset(0, -60));
        await tester.pump();
        await drag.moveBy(const Offset(0, -520));
        await tester.pump();
        expect(pages.page, 1);
        expect(tester.getRect(back).top, 0);
        expect(attempts, 0);
        await drag.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(attempts, 1);
        expect(pages.page, 1);
        more.complete([]);
        await tester.pump();
        expect(r.detailReads, 3);
      } finally {
        await closeVideo(tester);
        await settleVideo(tester);
        expect(r.sessions.every((s) => s.isClosed), isTrue);
      }
    },
  );

  test('only valid display dimensions establish orientation', () {
    for (final asset in [
      {'height': 3},
      {'height': -1, 'width': 7},
      {'height': 200, 'width': 0},
      {'width': double.nan, 'height': 3},
      {'height': 3.2, 'width': 1},
      {'width': 2, 'height': 3, 'rotate': 1},
      {'width': 2, 'height': 32769},
      {'width': '2', 'height': 3},
    ]) {
      expect(videoOrientation(asset), VideoOrientation.unknown);
    }
    expect(
      videoOrientation({'width': 3, 'height': 3}),
      VideoOrientation.square,
    );
    expect(videoOrientation(videoAsset()), VideoOrientation.landscape);
    expect(
      videoOrientation({'width': 360, 'height': 640}),
      VideoOrientation.portrait,
    );
  });

  test(
    'source preferences guard direct entry without changing the original list',
    () async {
      final r = await fixture();
      SourceWork work(String id, {bool loop = false}) =>
          SourceWork.fromJson('sample.one', {
            'id': id,
            'type': 'video',
            'assets': [
              {...videoAsset(), 'width': 360, 'height': 640, 'loop': loop},
            ],
          });
      final first = work('one'), second = work('two', loop: true);
      final list = GalleryWorkSequence('sample.one', [
        first.ref,
        second.ref,
      ], loadedWorks: () => [first, second]);
      GalleryDetailRouteData data(SourceWork w) =>
          GalleryDetailRouteData.fromCard(r, w, sequence: list);
      expect(data(first).openFeed, isTrue);
      expect(GalleryDetailRouteData.fromCard(r, first).openFeed, isTrue);
      final wide = SourceWork.fromJson('sample.one', {
        'type': 'video',
        'id': 'wide',
        'assets': [videoAsset()],
      });
      expect(data(wide).openPlayer, isTrue);
      expect(
        GalleryDetailRouteData.fromCard(
          r,
          wide,
          assetId: 'different',
        ).openPlayer,
        isFalse,
      );
      expect(data(second).openPlayer, isFalse);
      expect(data(second).openFeed, isFalse);
      await VideoState(
        r.store.preferences,
      ).set('sample.one', 'verticalFeed', false);
      expect(data(first).openFeed, isFalse);
      expect(data(wide).openPlayer, isTrue);
      expect(list.refs.length, 2);
    },
  );

  test(
    'bounded filter can skip three pages without losing later matches',
    () async {
      var calls = 0;
      const start = WorkRef('source', 'start');
      final list = GalleryWorkSequence('source', [
        start,
      ], loadMore: () async => [WorkRef('source', '${++calls}')]);
      expect(await list.move(start, 1, matches: (r) => r.id == '4'), isNull);
      expect(calls, 3);
      await list.retryContinuation();
      expect((await list.move(start, 1, matches: (r) => r.id == '4'))?.id, '4');
      expect(calls, 4);
    },
  );

  test('reverse, wrap, shuffle history and malformed lists', () {
    final order = PlaybackOrder<int>(random: Random(4));
    const list = [1, 2, 3, 4];
    expect(order.move(list, 1, order: 'reverse', wrap: false), isNull);
    expect(order.move(list, 1, order: 'reverse', wrap: true), 4);
    expect(order.move([1, 1], 1, order: 'forward', wrap: true), isNull);
    final seen = [2];
    for (var i = 0; i < 3; i++) {
      seen.add(order.move(list, seen.last, order: 'shuffle', wrap: false)!);
    }
    expect(seen.toSet(), list.toSet());
    expect(order.move(list, seen.last, order: 'shuffle', wrap: false), isNull);
    expect(
      order.move(list, seen.last, order: 'shuffle', wrap: false, delta: -1),
      seen[2],
    );
    expect(order.move(list, seen[2], order: 'shuffle', wrap: false), seen.last);
    expect(
      order.move(list, seen.last, order: 'shuffle', wrap: true),
      isNot(seen.last),
    );
  });

  test(
    'sleep timer uses elapsed time and consumes each completion only once',
    () {
      var now = Duration.zero;
      final sleep = SleepCountdown(now: () => now)..setMinutes(15);
      now = const Duration(minutes: 14);
      sleep.addTen();
      expect(sleep.remaining, const Duration(minutes: 11));
      now = const Duration(minutes: 26);
      expect(sleep.expire(), isTrue);
      expect(sleep.expire(), isFalse);
      sleep.setMinutes(10);
      sleep.setEpisodes(2);
      expect(sleep.remaining, isNull);
      expect(sleep.finish(1), isFalse);
      expect(sleep.finish(1), isFalse);
      expect(sleep.finish(2), isTrue);
      expect(sleep.active, isFalse);
      expect(() => sleep.setEpisodes(0), throwsRangeError);
      expect(() => sleep.setMinutes(241), throwsRangeError);
    },
  );

  test(
    'suspend advances the boot deadline even with no process clock ticks',
    () {
      var now = const Duration(seconds: 12);
      final timer = SleepCountdown(now: () => now)..setMinutes(2);
      timer.sampleBootTime(const Duration(seconds: 600));
      expect(timer.bootDeadlineMs, 720000);
      now += const Duration(seconds: 5);
      timer.sampleBootTime(const Duration(seconds: 710));
      expect(timer.remaining, const Duration(seconds: 10));
      expect(timer.bootDeadlineMs, 720000);
      timer.sampleBootTime(const Duration(seconds: 721));
      expect(timer.expire(), isTrue);
      expect(timer.bootDeadlineMs, isNull);
    },
  );

  test(
    'invalid overrides preserve legacy defaults and fall back per field',
    () async {
      SharedPreferences.setMockInitialValues({
        VideoState.preferencesKey:
            '{"defaults":{"endAction":"pause","speed":1.5},"instances":{"s":{"endAction":"bad","speed":999,"playOrder":23,"verticalFeed":false}}}',
      });
      final store = await SharedPreferences.getInstance();
      final state = VideoState(store);
      expect(state.preferences('s')['endAction'], 'pause');
      expect(state.preferences('s')['speed'], 1.5);
      expect(state.preferences('s')['playOrder'], 'forward');
      expect(state.overrides('s'), {'verticalFeed': false});
      await store.setString(VideoState.preferencesKey, '{');
      expect(state.preferences('s'), VideoState.defaults);
    },
  );

  test('danmaku needs an operation and playback but no format catalog', () {
    for (final allowed in [false, true]) {
      for (final hasVideo in [false, true]) {
        final d = SourceDescription.fromJson({
          'operations': [if (allowed) 'timeline'],
          'playback': {
            'containers': [if (hasVideo) 'video/mp4'],
            'danmakuOperation': 'timeline',
          },
        });
        expect(declaresVideoOverlay(d, danmaku: true), allowed && hasVideo);
        expect(declaresVideoOverlay(d, danmaku: false), isFalse);
      }
    }
  });

  test('danmaku inherits untouched fields and isolates sources', () async {
    SharedPreferences.setMockInitialValues({});
    final p = await SharedPreferences.getInstance();
    await const DanmakuPreferences(fontSize: 19).save(p);
    await DanmakuPreferences.load(
      p,
      'a',
    ).copyWith(offsetMs: -200, maxPerSecond: 4).save(p, 'a');
    await DanmakuPreferences.load(p).copyWith(fontSize: 22).save(p);
    expect(DanmakuPreferences.load(p, 'a').fontSize, 22);
    expect(DanmakuPreferences.load(p, 'a').offsetMs, -200);
    expect(DanmakuPreferences.load(p, 'b').offsetMs, 0);
    await DanmakuPreferences.inherit(p, 'a');
    expect(DanmakuPreferences.load(p, 'a'), DanmakuPreferences.load(p));
  });

  testWidgets(
    'vertical feed tap, double tap and hold are separate from regular gestures',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final engine = Engine([]);
      final p = controlsPlayer(engine);
      await p.start();
      engine.value = engine.value.copyWith(size: const Size(360, 640));
      var likes = 0, details = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoPlayerControls(
              player: p,
              media: SourceMediaItem.fromJson(videoAsset()),
              title: '一个很长的标题' * 10,
              active: true,
              compact: true,
              detailControls: true,
              fullscreen: false,
              onFullscreen: () {},
              flow: VideoFlowChrome(
                portrait: true,
                changeMode: () {},
                loading: false,
              ),
              onDetails: () => details++,
              overlay: const SizedBox.expand(key: ValueKey('overlay-probe')),
              onLike: () => likes++,
              onComments: () {},
              creator: '测试作者',
            ),
          ),
        ),
      );
      await tester.pump();
      final overlay = tester.getRect(
        find.byKey(const ValueKey('overlay-probe')),
      );
      expect(overlay.left, 8);
      expect(overlay.right, 352);
      expect(overlay.top, 80);
      expect(tester.getRect(find.byType(BackButton)).top, 0);
      await tester.tap(find.byKey(const ValueKey('video-player-details')));
      expect(details, 1);
      const point = Offset(180, 400);
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 400));
      expect(likes, 1);
      expect(p.value?.isPlaying, isTrue);
      final press = await tester.startGesture(point);
      await tester.pump(const Duration(milliseconds: 600));
      expect(p.rate, 2);
      await press.cancel();
      await tester.pump();
      expect(p.rate, 1);
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 400));
      expect(p.value?.isPlaying, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      p.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'a completion deferred by the sleep panel advances once after dismissal',
    (tester) async {
      const channel = MethodChannel('io.wowgallery.wowgallery/video');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'focus' ? true : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final work = SourceWork.fromJson('sample.one', {
        'id': 'two',
        'title': 'Parts',
        'type': 'video',
        'assets': [
          for (final id in ['one', 'two']) {...videoAsset(), 'id': id},
        ],
        'playbackSequence': {
          'assetIds': ['one', 'two'],
          'autoAdvance': true,
        },
      });
      final h = await HandoffHarness.mount(
        tester,
        work: work,
        response: Future.value(work.data),
        supportsVideoDetail: true,
      );
      try {
        await h.open(tester);
        final view = tester
            .widgetList<VideoPlayerControls>(find.byType(VideoPlayerControls))
            .singleWhere((item) => item.active && item.onSleep != null);
        final panel = view.onSleep!();
        await tester.pumpAndSettle();
        expect(find.text('本集结束暂停'), findsOneWidget);
        h.platform.finish(1);
        await settleVideo(tester);
        expect(h.registry.opened.map((r) => r.id), ['one']);
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await panel;
        await settleVideo(tester);
        await settleVideo(tester);
        expect(h.registry.opened.map((r) => r.id), ['one', 'two']);
        expect(h.platform.playing, {2});
      } finally {
        await finishVideo(tester, h);
      }
    },
  );

  testWidgets(
    'manual unmute retains one session through background, pop and explicit close',
    (tester) async {
      const channel = MethodChannel('io.wowgallery.wowgallery/video');
      final messenger = tester.binding.defaultBinaryMessenger;
      final updates = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'session' && call.arguments != null) {
          updates.add(call.arguments as Map);
        }
        return call.method == 'focus' || call.method == 'session' ? true : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final w = SourceWork.fromJson('sample.one', {
        'id': 'listen',
        'type': 'video',
        'title': 'Listening',
        'assets': [videoAsset()],
      });
      final h = await HandoffHarness.mount(
        tester,
        work: w,
        response: Future.value(w.data),
        supportsVideoDetail: true,
      );
      try {
        await h.open(tester);
        final p = controls(tester);
        expect(updates, isEmpty);
        await p.setMuted(false);
        final view = tester
            .widgetList<VideoPlayerControls>(find.byType(VideoPlayerControls))
            .last;
        view.onMutedChanged!(false);
        await tester.pump();
        expect(updates, isNotEmpty);
        expect(updates.any((row) => row.containsKey('title')), isFalse);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump(const Duration(seconds: 2));
        expect(h.platform.playing, {1});
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await h.back(tester);
        expect(find.byKey(const ValueKey('mini:结束播放并清空临时队列')), findsOneWidget);
        h.oneLivePlayer();
        Future<void> tapNotification(int id) async {
          await messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('transport', {'id': id, 'action': 'open'}),
            ),
            null,
          );
          await tester.pumpAndSettle();
        }

        final id = updates.last['id'] as int;
        await tapNotification(id - 1);
        expect(find.byType(SourceWorkDetail), findsNothing);
        await tapNotification(id);
        expect(find.byType(SourceWorkDetail), findsOneWidget);
        h.oneLivePlayer();
        await h.back(tester);
        h.oneLivePlayer();
        await tester.tap(find.byKey(const ValueKey('mini:播放队列')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('加入临时队列'));
        await tester.pumpAndSettle();
        expect(find.text('临时队列'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('mini:结束播放并清空临时队列')));
        await tester.pumpAndSettle();
        expect(h.platform.playing, isEmpty);
      } finally {
        if (tester.binding.lifecycleState == AppLifecycleState.paused) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
        await finishVideo(tester, h);
      }
    },
  );
}
