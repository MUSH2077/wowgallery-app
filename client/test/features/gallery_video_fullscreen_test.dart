import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/gallery_video.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'gallery_video_resume_test.dart' show ResumeFixture, ResumePlatform;
import 'source_host_test.dart' show fixture;
import 'gallery_video_detail_handoff_test.dart'
    show HandoffRegistry, HandoffPlatform, controls;
import 'gallery_inline_video_test.dart'
    show videoAsset, settleVideo, closeVideo;

void main() {
  for (final mode in ['automatic', 'manual', 'account-change']) {
    testWidgets('fullscreen viewer part completion: $mode', (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = HandoffRegistry((await fixture()).store);
      final previous = VideoPlayerPlatform.instance;
      final platform = HandoffPlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'viewer-parts',
        'assets': [
          for (final id in ['first', 'second']) {...videoAsset(), 'id': id},
        ],
        'playbackSequence': {
          'assetIds': ['first', 'second'],
          'autoAdvance': mode != 'manual',
        },
      });
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((ref) async => registry),
            ],
            child: MaterialApp(home: SourceMediaViewer(registry, work, 0)),
          ),
        );
        await settleVideo(tester);
        await tester.tap(find.byTooltip('播放'));
        await settleVideo(tester);
        await controls(tester).setMuted(false);
        await controls(tester).setVolume(.35);
        await controls(tester).setSpeed(1.5);
        await tester.tap(find.byTooltip('全屏播放'));
        await tester.pumpAndSettle();
        expect(platform.playing, {1});
        if (mode == 'account-change') registry.epoch++;
        platform.finish(1);
        await settleVideo(tester);
        await settleVideo(tester);
        if (mode != 'automatic') {
          expect(registry.opened.map((ref) => ref.id), ['first']);
          expect(platform.playing, isEmpty);
          return;
        }
        expect(registry.opened.map((ref) => ref.id), ['first', 'second']);
        expect(platform.playing, {2});
        expect(platform.gains[2], .35);
        expect(platform.speeds[2], 1.5);
        final active = tester
            .widgetList<GalleryVideo>(find.byType(GalleryVideo))
            .singleWhere((video) => video.active);
        expect(active.asset['id'], 'second');
        expect(active.fullscreen, isTrue);
        platform.finish(2);
        await settleVideo(tester);
        expect(registry.opened.map((ref) => ref.id), ['first', 'second']);
        expect(platform.created, 2);
        expect(platform.playing, isEmpty);
        active.onHorizontalSwipe!(-1);
        await settleVideo(tester);
        await settleVideo(tester);
        expect(platform.playing, isEmpty);
        expect(
          tester
              .widgetList<GalleryVideo>(find.byType(GalleryVideo))
              .singleWhere((video) => video.active)
              .asset['id'],
          'first',
        );
      } finally {
        await closeVideo(tester);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump();
        expect(registry.sessions.every((session) => session.isClosed), isTrue);
      }
    });
  }

  testWidgets(
    'fullscreen waits for decoded dimensions and uses the portrait frame',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = ResumeFixture((await fixture()).store);
      final previous = VideoPlayerPlatform.instance;
      final platform = DelayedDimensionsPlatform();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      final asset = <String, dynamic>{
        'id': 'video',
        'mediaKind': 'video',
        'mimeType': 'video/mp4',
        'variants': [
          {
            'id': 'original',
            'mimeType': 'video/mp4',
            'purposes': ['playback'],
          },
        ],
      };
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'assets': [asset],
      });
      final ratios = <double>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryVideo(
              registry,
              work,
              asset,
              active: true,
              onFullscreen: ratios.add,
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.fullscreen),
            )
            .onPressed,
        isNull,
      );
      await tester.runAsync(() async {
        platform.events.add(
          VideoEvent(
            eventType: VideoEventType.initialized,
            duration: const Duration(seconds: 20),
            size: const Size(360, 640),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byTooltip('全屏播放'));
      await tester.pump();
      expect(ratios, [.5625]);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      unawaited(platform.events.close());
      await tester.pump();
    },
  );
  testWidgets(
    'locked fullscreen keeps the selected attachment and back exits fullscreen',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = ResumeFixture((await fixture()).store);
      final previous = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = ResumePlatform();
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'title': 'Two videos',
        'assets': [
          for (final id in ['first', 'second'])
            {
              'id': id,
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
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(home: SourceMediaViewer(registry, work, 0)),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('全屏播放'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('锁定控制'));
      await tester.pump();
      await tester.dragFrom(const Offset(700, 250), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('解锁控制'));
      await tester.pump();
      await tester.tap(find.byTooltip('播放选项'));
      await tester.pumpAndSettle();
      expect(find.text('1/2'), findsOneWidget);
      expect(find.text('2/2'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('全屏播放'), findsOneWidget);
      expect(find.byTooltip('关闭查看器'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
    },
  );
}

class DelayedDimensionsPlatform extends ResumePlatform {
  final events = StreamController<VideoEvent>();
  @override
  Stream<VideoEvent> videoEventsFor(int id) => events.stream;
}
