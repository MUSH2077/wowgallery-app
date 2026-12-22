import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_community_segments.dart';
import 'package:wowgallery/features/source_host/gallery_danmaku.dart';
import 'package:wowgallery/features/source_host/gallery_subtitles.dart';
import 'package:wowgallery/features/source_host/video_player_controls.dart';

import '../plugins/video_playback_test.dart' show Engine;
import 'source_host_test.dart' show FixtureRegistry, fixture;
import 'video_player_controls_test.dart' show controlsPlayer, showControls;

void main() {
  for (final fullscreen in [true, false]) {
    testWidgets(
      'double taps toggle across the whole video without seeking, fullscreen=$fullscreen',
      (tester) async {
        final player = controlsPlayer(Engine(<String>[]));
        await player.prepare();
        await player.seek(const Duration(seconds: 5));
        await showControls(
          tester,
          player,
          fullscreen: fullscreen,
          compact: !fullscreen,
        );
        final bounds = tester.getRect(
          find.byKey(const ValueKey('video-gesture-surface')),
        );
        for (final x in [.15, .85, .5]) {
          final playing = player.value!.isPlaying;
          final point =
              bounds.topLeft + Offset(bounds.width * x, bounds.height * .28);
          await tester.tapAt(point);
          await tester.pump(const Duration(milliseconds: 60));
          await tester.tapAt(point);
          await tester.pump(const Duration(milliseconds: 350));
          expect(player.value!.position, const Duration(seconds: 5));
          expect(player.value!.isPlaying, !playing);
          expect(
            find.byKey(const ValueKey('video-double-tap-hud')),
            findsNothing,
          );
        }
        await tester.pumpWidget(const SizedBox());
        player.dispose();
      },
    );
  }

  testWidgets(
    'portrait detail supports horizontal seek, slide-to-adjust hold speed, and swipe up fullscreen',
    (tester) async {
      final player = controlsPlayer(Engine(<String>[]));
      await player.start();
      var fullscreenCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 225,
              child: VideoPlayerControls(
                player: player,
                media: SourceMediaItem.fromJson({
                  'id': 'video',
                  'mediaKind': 'video',
                }),
                title: 'Detail Video',
                active: true,
                fullscreen: false,
                compact: true,
                detailControls: true,
                onFullscreen: () => fullscreenCount++,
              ),
            ),
          ),
        ),
      );

      final bounds = tester.getRect(
        find.byKey(const ValueKey('video-gesture-surface')),
      );

      // Portrait detail horizontal seek
      final drag = await tester.startGesture(
        bounds.topLeft + Offset(bounds.width * 0.25, bounds.height * 0.5),
      );
      await drag.moveBy(Offset(bounds.width * 0.5, 0));
      await tester.pump();
      expect(find.byKey(const ValueKey('video-seek-hud')), findsOneWidget);
      await drag.up();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        player.value!.position.inMilliseconds,
        inInclusiveRange(9000, 11000),
      );

      // Portrait detail long-press speed + horizontal slide to 3.0x and 1.5x
      final hold = await tester.startGesture(bounds.center);
      await tester.pump(const Duration(milliseconds: 600));
      expect(player.rate, 2.0);
      expect(
        find.byKey(const ValueKey('video-hold-speed-hud')),
        findsOneWidget,
      );
      await hold.moveBy(const Offset(80, 0));
      await tester.pump();
      expect(player.rate, 3.0);
      await hold.moveBy(const Offset(-160, 0));
      await tester.pump();
      expect(player.rate, 1.5);
      await hold.up();
      await tester.pump();
      expect(player.rate, 1.0);

      // Upward vertical swipe enters fullscreen
      await tester.dragFrom(
        bounds.center + const Offset(0, 40),
        const Offset(0, -90),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(fullscreenCount, 1);

      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );

  testWidgets(
    'smart timeline renders segment markers and hairline bar appears when controls hide',
    (tester) async {
      final player = controlsPlayer(Engine(<String>[]));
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
              title: 'Timeline Video',
              active: true,
              fullscreen: true,
              onFullscreen: () {},
              timelineSegments: const [
                (
                  start: Duration(seconds: 3),
                  end: Duration(seconds: 7),
                  skip: true,
                ),
                (
                  start: Duration(seconds: 12),
                  end: Duration(seconds: 12),
                  skip: false,
                ),
              ],
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('timeline-segment-markers')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('video-hairline-progress')),
        findsNothing,
      );

      // Wait for auto-hide timer (3s)
      await tester.pump(const Duration(seconds: 4));
      expect(
        find.byKey(const ValueKey('video-hairline-progress')),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );

  testWidgets(
    'removing a track clears the drawer and releases its popup even if the same player survives',
    (tester) async {
      final player = controlsPlayer(Engine(<String>[]));
      await player.prepare();
      final events = <bool>[];
      Widget controls(bool track) => MaterialApp(
        home: Scaffold(
          body: VideoPlayerControls(
            player: player,
            media: SourceMediaItem.fromJson({
              'id': 'part',
              'mediaKind': 'video',
            }),
            title: 'Sample',
            active: true,
            fullscreen: true,
            onFullscreen: () {},
            danmakuEnabled: track,
            onDanmaku: track ? () {} : null,
            onPopupChanged: events.add,
            danmakuSettingsBuilder: track
                ? (close) => const Text('Track settings')
                : null,
          ),
        ),
      );
      await tester.pumpWidget(controls(true));
      await tester.tap(find.byKey(const ValueKey('danmaku-settings-button')));
      await tester.pump();
      expect(find.text('Track settings'), findsOneWidget);
      await tester.pumpWidget(controls(false));
      await tester.pump();
      expect(events, [true, false]);
      expect(
        find.byKey(const ValueKey('danmaku-settings-button')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('fullscreen-side-drawer')),
        findsNothing,
      );
      await tester.pumpWidget(controls(true));
      expect(find.text('Track settings'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );

  testWidgets(
    'fullscreen danmaku side drawer opens, updates preferences live, and persists',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var current = DanmakuPreferences.load(prefs);
      final popupEvents = <bool>[];
      final player = controlsPlayer(Engine(<String>[]));
      await player.prepare();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setState) => VideoPlayerControls(
                player: player,
                media: SourceMediaItem.fromJson({
                  'id': 'video',
                  'mediaKind': 'video',
                }),
                title: 'Danmaku Video',
                active: true,
                fullscreen: true,
                onFullscreen: () {},
                danmakuEnabled: true,
                onDanmaku: () {},
                onPopupChanged: popupEvents.add,
                danmakuSettingsBuilder: (close) => Column(
                  children: [
                    DanmakuSettingsPanel(
                      value: current,
                      onChanged: (next) {
                        setState(() => current = next);
                        next.save(prefs);
                      },
                    ),
                    TextButton(onPressed: close, child: const Text('关闭面板')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('danmaku-settings-button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('fullscreen-side-drawer')),
        findsOneWidget,
      );
      expect(popupEvents, [true]);

      // Toggle '顶部' off
      await tester.tap(find.widgetWithText(FilterChip, '顶部'));
      await tester.pumpAndSettle();
      expect(current.hideTop, isTrue);
      expect(DanmakuPreferences.load(prefs).hideTop, isTrue);

      await tester.tap(find.text('关闭面板'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('fullscreen-side-drawer')),
        findsNothing,
      );
      expect(popupEvents, [true, false]);

      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );

  testWidgets(
    'community segments emit loaded markers and undo restores pre-skip position',
    (tester) async {
      final registry = _UndoSegmentRegistry((await fixture()).store);
      final player = controlsPlayer(Engine(<String>[]));
      await player.prepare();
      await player.seek(const Duration(seconds: 4));
      List<CommunitySegmentMarker>? loaded;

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
              onSegmentsLoaded: (segments) => loaded = segments,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(loaded, hasLength(2));

      await tester.tap(find.text('跳过片段 · 0:03–0:07'));
      await tester.pumpAndSettle();
      expect(player.value!.position, const Duration(seconds: 7));
      expect(find.byKey(const ValueKey('community-skip-undo')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('community-skip-undo')));
      await tester.pumpAndSettle();
      expect(player.value!.position, const Duration(seconds: 4));

      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );

  testWidgets(
    'subtitles dynamically adjust bottom padding when controls visibility toggles',
    (tester) async {
      final registry = _SubtitleRegistry((await fixture()).store);
      final player = controlsPlayer(Engine(<String>[]));
      await player.prepare();
      await player.seek(const Duration(seconds: 2));

      final source = GallerySubtitleSource(
        registry,
        const AssetRef(WorkRef('sample.one', 'work'), 'video'),
        'videoSubtitles',
      );
      const SubtitleTrack track = (id: 'zh', language: 'zh', label: '中文');

      Widget buildWidget(bool controlsVisible) => MaterialApp(
        home: Scaffold(
          body: GallerySubtitles(
            source: source,
            player: player,
            language: 'zh',
            track: track,
            controlsVisible: controlsVisible,
          ),
        ),
      );

      await tester.pumpWidget(buildWidget(true));
      await tester.pumpAndSettle();
      expect(find.text('测试字幕'), findsOneWidget);
      var padding = tester.widget<AnimatedPadding>(
        find.byType(AnimatedPadding),
      );
      expect((padding.padding as EdgeInsets).bottom, greaterThan(40));

      await tester.pumpWidget(buildWidget(false));
      await tester.pumpAndSettle();
      padding = tester.widget<AnimatedPadding>(find.byType(AnimatedPadding));
      expect((padding.padding as EdgeInsets).bottom, lessThan(24));

      await tester.pumpWidget(const SizedBox());
      player.dispose();
    },
  );
}

class _UndoSegmentRegistry extends FixtureRegistry {
  _UndoSegmentRegistry(super.store);

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> input, {
    dynamic cancellation,
  }) async => {
    'assetId': input['assetId'],
    'segments': [
      {'startMs': 3000, 'endMs': 7000, 'kind': 'skip'},
      {'startMs': 12000, 'endMs': 12000, 'kind': 'point'},
    ],
  };
}

class _SubtitleRegistry extends FixtureRegistry {
  _SubtitleRegistry(super.store);

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> input, {
    dynamic cancellation,
  }) async => {
    'assetId': input['assetId'],
    if (input['trackId'] != null) 'trackId': input['trackId'],
    'tracks': [
      {'id': 'zh', 'language': 'zh', 'label': '中文'},
    ],
    'cues': [
      {'startMs': 1000, 'endMs': 5000, 'text': '测试字幕'},
    ],
  };
}
