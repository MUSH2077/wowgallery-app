import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/gallery_community_segments.dart';
import 'package:wowgallery/features/source_host/video_player_controls.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/video_playback.dart';
import 'package:wowgallery/shared/widgets/inertial_scrub.dart';
import '../plugins/video_playback_test.dart' show Engine, Transport;
import 'source_host_test.dart' show FixtureRegistry, fixture;

void main() {
  testWidgets(
    'options slide in from the right and cancel without a selection',
    (tester) async {
      tester.view.physicalSize = const Size(824, 380);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final player = controlsPlayer(Engine(<String>[]));
      await player.prepare();
      var selections = 0;
      final changes = <bool>[];
      await showControls(
        tester,
        player,
        fullscreen: true,
        onCommunitySegments: () => selections++,
        onPopupChanged: changes.add,
      );
      final panel = find.byKey(const ValueKey('video-options-panel'));
      for (final back in [false, true]) {
        await tester.tap(find.byTooltip('播放选项'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));
        final opening = tester.getRect(panel);
        await tester.pumpAndSettle();
        final opened = tester.getRect(panel);
        expect(opening.left, inExclusiveRange(opened.left, 824));
        expect(opened.right, 824);
        expect(opened.height, 380);
        expect(find.byIcon(Icons.close), findsNothing);
        if (back) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tapAt(const Offset(12, 180));
        }
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
      }
      expect(changes, [true, false, true, false]);
      expect(selections, 0);
      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );

  testWidgets('community option is visible and actionable in a compact menu', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final player = controlsPlayer(Engine(<String>[]));
    await player.prepare();
    var selections = 0;
    await showControls(
      tester,
      player,
      compact: true,
      textScale: 1.8,
      onFormats: () async {},
      onCommunitySegments: () => selections++,
    );
    await tester.tap(find.byTooltip('播放选项'));
    await tester.pumpAndSettle();
    final item = find.byWidgetPredicate(
      (widget) =>
          widget is CheckedPopupMenuItem<String> &&
          widget.value == 'community-segments',
    );
    expect(item.hitTestable(), findsOneWidget);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(selections, 1);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });

  testWidgets(
    'community skip and highlight seek on the current paused player',
    (tester) async {
      final registry = _SegmentRegistry((await fixture()).store);
      final player = controlsPlayer(Engine(<String>[]));
      await player.prepare();
      await player.seek(const Duration(seconds: 4));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryCommunitySegments(
              registry: registry,
              asset: const AssetRef(WorkRef('sample.one', 'work'), 'video'),
              operation: 'videoCommunitySegments',
              player: player,
              showList: true,
              interactive: true,
              onMenuChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.reads, 1);
      expect(player.value!.position, const Duration(seconds: 4));
      await tester.tap(find.text('跳过片段 · 0:03–0:07'));
      await tester.pumpAndSettle();
      expect(player.value!.position, const Duration(seconds: 7));
      await tester.tap(find.byTooltip('社区空降'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('高能点 · 0:12'));
      await tester.pumpAndSettle();
      expect(player.value!.position, const Duration(seconds: 12));
      expect(player.value!.isPlaying, isFalse);
      expect(registry.reads, 1);
      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );

  testWidgets('detail save survives removal of the options button', (
    tester,
  ) async {
    final player = controlsPlayer(Engine(<String>[]));
    await player.prepare();
    final saved = Completer<void>();
    final events = <String>[];
    await showControls(
      tester,
      player,
      compact: true,
      saveLabel: '选择分 P 保存',
      onPopupChanged: (open) => events.add(open ? 'opened' : 'closed'),
      onSave: (_) {
        events.add('save');
        return saved.future;
      },
    );
    expect(find.text('选择分 P 保存'), findsNothing);
    await tester.tap(find.byTooltip('播放选项'));
    await tester.pumpAndSettle();
    final surface = tester.widget<GestureDetector>(
      find.byKey(const ValueKey('video-gesture-surface')),
    );
    // Rebuild the controls while the menu is still open, as on a detail tab change.
    surface.onTap!();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('video-options-button'), skipOffstage: false),
      findsNothing,
    );
    await tester.tap(find.text('选择分 P 保存'));
    await tester.pumpAndSettle();
    expect(events, ['opened', 'save']);
    saved.complete();
    await tester.pumpAndSettle();
    expect(events, ['opened', 'save', 'closed']);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });

  for (final playing in [false, true]) {
    testWidgets('10 second buttons clamp and preserve playing=$playing', (
      tester,
    ) async {
      final engine = Engine(<String>[]);
      final player = controlsPlayer(engine);
      await player.prepare();
      await player.seek(const Duration(seconds: 5));
      if (playing) await player.start();
      final semantics = tester.ensureSemantics();
      await showControls(tester, player);
      expect(
        tester
            .getSemantics(find.widgetWithIcon(IconButton, Icons.replay_10))
            .getSemanticsData()
            .tooltip,
        '后退 10 秒',
      );
      expect(
        tester.getSize(find.byTooltip('后退 10 秒')).width,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.byTooltip('后退 10 秒'));
      await tester.pump();
      expect(player.value!.position, Duration.zero);
      for (final target in [10, 20, 20]) {
        await tester.tap(find.byTooltip('前进 10 秒'));
        await tester.pump();
        expect(player.value!.position, Duration(seconds: target));
        expect(player.value!.isPlaying, playing);
      }
      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
      player.dispose();
    });
  }

  testWidgets('quick seek respects Range, activity and fullscreen lock', (
    tester,
  ) async {
    final transport = Transport()..seekable = false;
    final player = controlsPlayer(Engine(<String>[]), transport: transport);
    await player.prepare();
    await showControls(tester, player);
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.forward_10))
          .onPressed,
      isNull,
    );
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
    transport.seekable = true;
    await showControls(tester, player, active: false);
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.forward_10))
          .onPressed,
      isNull,
    );
    await showControls(tester, player, fullscreen: true);
    expect(find.byIcon(Icons.forward_10), findsNothing);
    expect(find.byTooltip('播放选项'), findsNothing);
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNotNull);
    await tester.tap(find.byTooltip('锁定控制'));
    await tester.pump();
    expect(find.byTooltip('前进 10 秒'), findsNothing);
    expect(find.byType(Slider), findsNothing);
    await tester.tap(find.byTooltip('解锁控制'));
    await tester.pump();
    // The scrubber absorbs pointer events before they reach the visual slider.
    final scrubber = find.ancestor(
      of: find.byType(Slider),
      matching: find.byType(InertialScrub),
    );
    await tester.tap(scrubber.hitTestable());
    await tester.pump();
    expect(player.value!.position, const Duration(seconds: 10));
    expect(player.value!.isPlaying, isFalse);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });

  testWidgets('a pending quick seek cannot repeat or disable a new session', (
    tester,
  ) async {
    final engine = PendingSeekEngine();
    final player = controlsPlayer(engine);
    await player.prepare();
    await showControls(tester, player);
    await tester.tap(find.byTooltip('前进 10 秒'));
    await tester.pump();
    expect(engine.targets, [const Duration(seconds: 10)]);
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.forward_10))
          .onPressed,
      isNull,
    );
    await showControls(tester, player, active: false);
    engine.first.complete();
    await tester.pump();
    await showControls(tester, player);
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.forward_10))
          .onPressed,
      isNotNull,
    );
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });

  testWidgets('quarter speeds display exactly and survive a temporary hold', (
    tester,
  ) async {
    final player = controlsPlayer(Engine(<String>[]));
    await player.start();
    await showControls(tester, player);
    for (final speed in [.75, 1.25, 1.75]) {
      await tester.tap(find.byType(PopupMenuButton<double>));
      await tester.pumpAndSettle();
      final text = speed.toStringAsFixed(2);
      await tester.tap(
        find.ancestor(
          of: find.text('$text 倍'),
          matching: find.byType(CheckedPopupMenuItem<double>),
        ),
      );
      await tester.pumpAndSettle();
      expect(player.rate, speed);
      expect(player.value!.playbackSpeed, speed);
      expect(find.text('$text×'), findsOneWidget);
    }
    final press = await tester.startGesture(const Offset(200, 250));
    await tester.pump(const Duration(milliseconds: 600));
    expect(player.rate, 2);
    await press.up();
    await tester.pump();
    expect(player.rate, 1.75);
    expect(find.text('1.75×'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });

  testWidgets('fullscreen settings fit 320dp with twice-sized English text', (
    tester,
  ) async {
    final original = HostStrings.locale;
    HostStrings.locale = const Locale('en');
    addTearDown(() => HostStrings.locale = original);
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final player = controlsPlayer(Engine(<String>[]));
    await player.prepare();
    final opened = <String>[];
    await showControls(
      tester,
      player,
      textScale: 2,
      fullscreen: true,
      onSubtitles: () async => opened.add('video-subtitles-button'),
      onCommunitySegments: () {},
      onEpisodes: () async => opened.add('video-episodes-button'),
      onFormats: () async => opened.add('video-format-button'),
    );
    expect(
      tester.getSize(find.byType(PopupMenuButton<double>)).height,
      greaterThanOrEqualTo(48),
    );
    expect(
      find.byKey(const ValueKey('video-format-button')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.replay_10), findsNothing);
    expect(find.byIcon(Icons.forward_10), findsNothing);
    for (final key in [
      'video-episodes-button',
      'video-subtitles-button',
      'video-format-button',
    ]) {
      final button = find.byKey(ValueKey(key)).hitTestable();
      expect(button, findsOneWidget);
      expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(button);
      await tester.pump();
      expect(opened.last, key);
    }
    await tester.tap(find.byTooltip('Playback options'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('video-options-panel')), findsOneWidget);
    expect(find.byIcon(Icons.close), findsNothing);
    final entries = tester.widgetList<PopupMenuItem<String>>(
      find.byWidgetPredicate((w) => w is PopupMenuItem<String>),
    );
    expect(entries.map((e) => e.value), ['community-segments']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });

  testWidgets(
    'inline video lets the enclosing attachment pager handle horizontal drags',
    (tester) async {
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: const AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async => Transport(),
        engine: (_) => Engine(<String>[]),
      );
      await player.prepare();
      final pages = PageController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PageView(
              controller: pages,
              children: [
                VideoPlayerControls(
                  player: player,
                  media: SourceMediaItem.fromJson({
                    'id': 'video',
                    'mediaKind': 'video',
                  }),
                  title: 'Video',
                  active: true,
                  fullscreen: false,
                  onFullscreen: () {},
                ),
                const Text('Next attachment'),
              ],
            ),
          ),
        ),
      );
      await tester.dragFrom(const Offset(400, 200), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(pages.page, 1);
      await tester.pumpWidget(const SizedBox());
      pages.dispose();
      player.dispose();
    },
  );

  testWidgets(
    'inactive error recovery asks for activation without reopening media',
    (tester) async {
      var opens = 0, activations = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: const AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async {
          opens++;
          throw StateError('fixture unavailable');
        },
        engine: (_) => Engine(<String>[]),
      );
      player.lastGoodVariant = 'good';
      player.variantId = 'bad';
      await player.prepare();
      expect(player.error, isNotNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoPlayerControls(
              player: player,
              media: SourceMediaItem.fromJson({
                'id': 'video',
                'mediaKind': 'video',
              }),
              title: 'Video',
              active: false,
              fullscreen: false,
              onFullscreen: () {},
              onActivate: () => activations++,
            ),
          ),
        ),
      );
      await tester.tap(find.text('重试'));
      await tester.pump();
      expect(activations, 1);
      expect(opens, 1);
      final recovery = tester
          .widgetList<TextButton>(find.byType(TextButton))
          .last;
      expect(recovery.onPressed, isNull);
      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );

  testWidgets(
    'a previously opened quality menu cannot reopen an inactive player',
    (tester) async {
      var opens = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: const AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async {
          opens++;
          return Transport();
        },
        engine: (_) => Engine(<String>[]),
      );
      player.variantId = 'good';
      await player.prepare();
      final active = ValueNotifier(true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: active,
              builder: (_, value, __) => VideoPlayerControls(
                player: player,
                media: SourceMediaItem.fromJson({
                  'id': 'video',
                  'mediaKind': 'video',
                  'variants': [
                    {
                      'id': 'good',
                      'label': 'Good',
                      'mimeType': 'video/mp4',
                      'purposes': ['playback'],
                    },
                    {
                      'id': 'other',
                      'label': 'Other',
                      'mimeType': 'video/mp4',
                      'purposes': ['playback'],
                    },
                  ],
                }),
                title: 'Video',
                active: value,
                fullscreen: false,
                onFullscreen: () {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('video-options-button')));
      await tester.pumpAndSettle();
      active.value = false;
      await player.stop();
      await tester.pump();
      await tester.tap(
        find.ancestor(
          of: find.text('Other'),
          matching: find.byType(CheckedPopupMenuItem<String>),
        ),
      );
      await tester.pumpAndSettle();
      expect(opens, 1);
      expect(player.engine, isNull);
      expect(player.variantId, 'good');
      await tester.pumpWidget(const SizedBox());
      active.dispose();
      player.dispose();
    },
  );

  testWidgets('completed video offers replay despite a stale buffering flag', (
    tester,
  ) async {
    final engine = Engine(<String>[]);
    var firstEngine = true;
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
      open: (_, __) async => Transport(),
      engine: (_) {
        if (!firstEngine) return Engine(<String>[]);
        firstEngine = false;
        return engine;
      },
    );
    await player.prepare();
    engine.value = engine.value.copyWith(
      position: const Duration(seconds: 20),
      isCompleted: true,
      isBuffering: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoPlayerControls(
            player: player,
            media: SourceMediaItem.fromJson({
              'id': 'video',
              'mediaKind': 'video',
            }),
            title: 'Video',
            active: true,
            fullscreen: true,
            onFullscreen: () {},
          ),
        ),
      ),
    );
    expect(find.byTooltip('重播'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.byTooltip('重播'));
    await tester.pump();
    expect(player.value!.position, Duration.zero);
    expect(player.value!.isPlaying, isTrue);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });
  testWidgets('an older pending seek does not cancel the next gesture', (
    tester,
  ) async {
    final engine = PendingSeekEngine();
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
      open: (_, __) async => Transport(),
      engine: (_) => engine,
    );
    await player.prepare();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoPlayerControls(
            player: player,
            media: SourceMediaItem.fromJson({
              'id': 'video',
              'mediaKind': 'video',
            }),
            title: 'Video',
            active: true,
            fullscreen: true,
            onFullscreen: () {},
          ),
        ),
      ),
    );
    await tester.dragFrom(const Offset(200, 250), const Offset(160, 0));
    await tester.pump(const Duration(milliseconds: 350));
    final next = await tester.startGesture(const Offset(200, 250));
    await next.moveBy(const Offset(320, 0));
    await tester.pump();
    engine.first.complete();
    await tester.pump();
    await next.up();
    await tester.pump(const Duration(milliseconds: 350));
    expect(engine.targets, hasLength(2));
    expect(find.byTooltip('播放'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });
  testWidgets('interrupting a vertical gesture restores usable controls', (
    tester,
  ) async {
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
      open: (_, __) async => Transport(),
      engine: (_) => Engine(<String>[]),
    );
    await player.prepare();
    Widget view(bool full) => MaterialApp(
      home: Scaffold(
        body: VideoPlayerControls(
          player: player,
          media: SourceMediaItem.fromJson({
            'id': 'video',
            'mediaKind': 'video',
          }),
          title: 'Video',
          active: true,
          fullscreen: full,
          onFullscreen: () {},
        ),
      ),
    );
    await tester.pumpWidget(view(true));
    final gesture = await tester.startGesture(const Offset(650, 350));
    await gesture.moveBy(const Offset(0, -100));
    await tester.pump();
    await tester.pumpWidget(view(false));
    await gesture.cancel();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byTooltip('播放'), findsOneWidget);
    expect(find.textContaining('播放器音量'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });
  testWidgets(
    'fullscreen gestures change player gain and restore window brightness',
    (tester) async {
      var brightness = .5;
      const channel = MethodChannel('io.wowgallery.wowgallery/video');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'brightness') return brightness;
        if (call.method == 'setBrightness') {
          brightness = (call.arguments as num).toDouble();
        }
        if (call.method == 'resetBrightness') brightness = .5;
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async => Transport(),
        engine: (_) => Engine(<String>[]),
      );
      await player.prepare();
      Widget view(bool full) => MaterialApp(
        home: Scaffold(
          body: VideoPlayerControls(
            player: player,
            media: SourceMediaItem.fromJson({
              'id': 'video',
              'mediaKind': 'video',
            }),
            title: 'Video',
            active: true,
            fullscreen: full,
            onFullscreen: () {},
          ),
        ),
      );
      await tester.pumpWidget(view(true));
      final bounds = tester.getRect(find.byType(VideoPlayerControls));
      await tester.dragFrom(
        bounds.topLeft + Offset(bounds.width * .8, bounds.height * .58),
        Offset(0, -bounds.height / 6),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(player.muted, isFalse);
      expect(player.value!.volume, inInclusiveRange(.1, .3));
      await tester.dragFrom(
        bounds.topLeft + Offset(bounds.width * .2, bounds.height * .58),
        Offset(0, -bounds.height * .2),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(brightness, greaterThan(.5));
      await tester.pumpWidget(view(false));
      await tester.pump();
      expect(brightness, .5);
      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );
  testWidgets('fullscreen seeking previews locally and commits on release', (
    tester,
  ) async {
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
      open: (_, __) async => Transport(),
      engine: (_) => Engine(<String>[]),
    );
    await player.prepare();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoPlayerControls(
            player: player,
            media: SourceMediaItem.fromJson({
              'id': 'video',
              'mediaKind': 'video',
            }),
            title: 'Video',
            active: true,
            fullscreen: true,
            onFullscreen: () {},
          ),
        ),
      ),
    );
    final bounds = tester.getRect(find.byType(VideoPlayerControls));
    final gesture = await tester.startGesture(
      bounds.topLeft + Offset(bounds.width * .25, bounds.height * .42),
    );
    await gesture.moveBy(Offset(bounds.width * .4, 0));
    await tester.pump();
    expect(player.value!.position, Duration.zero);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 350));
    expect(player.value!.position.inMilliseconds, inInclusiveRange(7000, 8500));
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });
  testWidgets(
    'long press restores the selected speed on release and background',
    (tester) async {
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async => Transport(),
        engine: (_) => Engine(<String>[]),
        rate: 1.5,
      );
      await player.start();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoPlayerControls(
              player: player,
              media: SourceMediaItem.fromJson({
                'id': 'video',
                'mediaKind': 'video',
              }),
              title: 'Video',
              active: true,
              fullscreen: true,
              onFullscreen: () {},
            ),
          ),
        ),
      );
      var press = await tester.startGesture(const Offset(200, 250));
      await tester.pump(const Duration(milliseconds: 600));
      expect(player.rate, 2);
      await press.up();
      await tester.pump();
      expect(player.rate, 1.5);
      press = await tester.startGesture(const Offset(200, 250));
      await tester.pump(const Duration(milliseconds: 600));
      expect(player.rate, 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(player.rate, 1.5);
      await press.cancel();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );
  testWidgets('locked fullscreen ignores playback gestures until unlocked', (
    tester,
  ) async {
    final engine = Engine(<String>[]);
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
      open: (_, __) async => Transport(),
      engine: (_) => engine,
    );
    await player.prepare();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoPlayerControls(
            player: player,
            media: SourceMediaItem.fromJson({
              'id': 'video',
              'mediaKind': 'video',
            }),
            title: 'Video',
            active: true,
            fullscreen: true,
            onFullscreen: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('锁定控制'));
    await tester.pump();
    expect(find.byTooltip('播放'), findsNothing);
    await tester.tapAt(const Offset(250, 250));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(250, 250));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.dragFrom(const Offset(300, 250), const Offset(200, 0));
    await tester.pump();
    expect(player.value!.isPlaying, isFalse);
    expect(player.value!.position, Duration.zero);
    await tester.tap(find.byTooltip('解锁控制'));
    await tester.pump();
    expect(find.byTooltip('播放'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });
  testWidgets('the format control remains actionable without a native engine', (
    tester,
  ) async {
    final player = controlsPlayer(Engine(<String>[]));
    addTearDown(player.dispose);
    player.error = 'Synthetic initial decode failure';
    var selections = 0;
    await showControls(tester, player, onFormats: () async => selections++);
    expect(player.value, isNull);
    final button = find.byKey(const ValueKey('video-format-button'));
    expect(button.hitTestable(), findsOneWidget);
    await tester.tap(button.hitTestable());
    await tester.pump();
    expect(selections, 1);
    expect(player.value, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('A user can open formats on a playing compact detail', (
    tester,
  ) async {
    final player = controlsPlayer(Engine(<String>[]));
    await player.prepare();
    var selections = 0;
    await showControls(
      tester,
      player,
      compact: true,
      detailControls: true,
      onFormats: () async => selections++,
    );
    await player.toggle();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(player.value!.isPlaying, isTrue);
    expect(find.byTooltip('播放选项'), findsNothing);
    expect(find.byKey(const ValueKey('video-format-button')), findsNothing);
    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable());
      await tester.pump();
    }

    await openDetailFormats(
      player,
      ensureVisible: tester.ensureVisible,
      tap: tap,
      wait: (ready) =>
          until(tester, ready, timeout: const Duration(seconds: 5)),
    );
    expect(selections, 1);
    expect(player.value!.isPlaying, isTrue);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });

  testWidgets('playing controls hide and a single tap reveals them', (
    tester,
  ) async {
    final engine = Engine(<String>[]);
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
      open: (_, __) async => Transport(),
      engine: (_) => engine,
    );
    await player.prepare();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoPlayerControls(
            player: player,
            media: SourceMediaItem.fromJson({
              'id': 'video',
              'mediaKind': 'video',
            }),
            title: 'Video',
            active: true,
            fullscreen: true,
            onFullscreen: () {},
            onCommunitySegments: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('播放'));
    await tester.pump();
    expect(player.value!.isPlaying, isTrue);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byTooltip('暂停'), findsNothing);
    final options = await revealPlaybackOptions(
      player,
      tap: (finder) async {
        await tester.tap(finder);
        await tester.pump();
        expect(find.byTooltip('播放选项'), findsNothing);
      },
      wait: (ready) => until(tester, ready),
    );
    expect(options.hitTestable(), findsOneWidget);
    expect(find.byTooltip('暂停'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });
}

VideoPlaybackController controlsPlayer(Engine engine, {Transport? transport}) =>
    VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: const AssetRef(WorkRef('sample.one', 'work'), 'video'),
      open: (_, __) async => transport ?? Transport(),
      engine: (_) => engine,
    );

Future<void> showControls(
  WidgetTester tester,
  VideoPlaybackController player, {
  bool active = true,
  bool fullscreen = false,
  bool compact = false,
  bool detailControls = false,
  double textScale = 1,
  Future<void> Function()? onFormats,
  Future<void> Function()? onEpisodes,
  Future<void> Function()? onSubtitles,
  String? saveLabel,
  Future<void> Function(String?)? onSave,
  ValueChanged<bool>? onPopupChanged,
  VoidCallback? onCommunitySegments,
}) => tester.pumpWidget(
  MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: VideoPlayerControls(
          player: player,
          media: SourceMediaItem.fromJson({
            'id': 'video',
            'mediaKind': 'video',
          }),
          title: 'Video',
          active: active,
          fullscreen: fullscreen,
          compact: compact,
          detailControls: detailControls,
          onFullscreen: () {},
          onFormats: onFormats,
          onEpisodes: onEpisodes,
          onSubtitles: onSubtitles,
          saveLabel: saveLabel,
          onSave: onSave,
          onPopupChanged: onPopupChanged,
          onCommunitySegments: onCommunitySegments,
        ),
      ),
    ),
  ),
);

class PendingSeekEngine extends Engine {
  PendingSeekEngine() : super(<String>[]);
  final first = Completer<void>();
  final targets = <Duration>[];
  @override
  Future<void> seek(Duration position) async {
    targets.add(position);
    if (targets.length == 1) await first.future;
    await super.seek(position);
  }
}

class _SegmentRegistry extends FixtureRegistry {
  _SegmentRegistry(super.store);

  int reads = 0;

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    expect(instanceId, 'sample.one');
    expect(operation, 'videoCommunitySegments');
    expect(parameters, {'workId': 'work', 'assetId': 'video'});
    reads++;
    return {
      'assetId': 'video',
      'segments': [
        {'startMs': 3000, 'endMs': 7000, 'kind': 'skip'},
        {'startMs': 12000, 'endMs': 12000, 'kind': 'point'},
      ],
    };
  }
}

Future<void> until(
  WidgetTester tester,
  bool Function() ready, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  const frame = Duration(milliseconds: 100);
  for (var elapsed = Duration.zero; !ready(); elapsed += frame) {
    if (elapsed >= timeout) fail('Timed out waiting for playback controls');
    await tester.pump(frame);
  }
}

bool _tapReady(Finder target) {
  final hits = target.hitTestable().evaluate();
  // Popup rows and sheet footers can move between hit tests during entry.
  return hits.length == 1 &&
      ModalRoute.of(hits.single)?.animation?.isCompleted != false;
}

Future<Finder> revealPlaybackOptions(
  VideoPlaybackController player, {
  Future<void> Function(Finder)? ensureVisible,
  required Future<void> Function(Finder) tap,
  required Future<void> Function(bool Function()) wait,
}) => revealPlaybackControl(
  player,
  find.byTooltip('播放选项'),
  ensureVisible: ensureVisible,
  tap: tap,
  wait: wait,
);

/// Opens the detail player's menu action after the popup is ready for input.
/// The caller still waits for the picker and its catalog to finish loading.
Future<void> openDetailFormats(
  VideoPlaybackController player, {
  required Future<void> Function(Finder) ensureVisible,
  required Future<void> Function(Finder) tap,
  required Future<void> Function(bool Function()) wait,
}) async {
  // Compact detail controls expose formats in the menu without a bar button.
  final options = await revealPlaybackOptions(
    player,
    ensureVisible: ensureVisible,
    tap: tap,
    wait: wait,
  );
  final formats = find.byWidgetPredicate(
    (widget) =>
        widget is PopupMenuItem<String> &&
        widget.value == 'formats' &&
        widget.enabled,
  );
  await tap(options);
  await wait(() => _tapReady(formats));
  await tap(formats);
}

Future<Finder> revealPlaybackControl(
  VideoPlaybackController player,
  Finder matching, {
  Future<void> Function(Finder)? ensureVisible,
  required Future<void> Function(Finder) tap,
  required Future<void> Function(bool Function()) wait,
}) async {
  final controls = find.byWidgetPredicate(
    (widget) =>
        widget is VideoPlayerControls &&
        widget.active &&
        identical(widget.player, player),
  );
  final action = find.descendant(of: controls, matching: matching);
  final surface = find.descendant(
    of: controls,
    matching: find.byKey(const ValueKey('video-gesture-surface')),
  );
  // A clipped control can exist and still fail a hit test. Bring the player
  // into view before deciding if its controls need a tap to reveal them.
  if (ensureVisible != null && surface.hitTestable().evaluate().isEmpty) {
    await ensureVisible(surface);
  }
  // The route can finish entering while playback starts. Check visibility
  // again after the surface is ready so a late tap won't hide the controls.
  if (action.hitTestable().evaluate().isEmpty) {
    await wait(() => _tapReady(surface) || _tapReady(action));
    if (action.hitTestable().evaluate().isEmpty) await tap(surface);
  }
  // The single tap waits for the double-tap recognizer to release the gesture.
  await wait(() => action.hitTestable().evaluate().length == 1);
  return action;
}
