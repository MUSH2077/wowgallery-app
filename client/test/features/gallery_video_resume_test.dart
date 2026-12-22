import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:wowgallery/features/source_host/gallery_video.dart';
import 'package:wowgallery/plugins/playback_session.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/video_state.dart';
import 'gallery_video_controls_test.dart' show VideoFixture;
import 'source_host_test.dart' show fixture;

class ResumeFixture extends VideoFixture {
  ResumeFixture(super.store);
  @override
  Future<String?> knownInteractionAccount(String id, String credential) async =>
      credential == 'userId' ? 'verified-account' : null;
  @override
  Future<PlaybackSession> openPlayback(
    AssetRef ref, {
    String? variantId,
    PluginCancellation? cancellation,
  }) => PlaybackSession.open(
    http: Dio(),
    resourceUri: Uri.parse('https://media.example/video'),
    mimeType: 'video/mp4',
    headers: const {},
    authorize: () async {},
    isCurrent: () => true,
    checkUri: (_) {},
  );
}

class ResumePlatform extends VideoPlayerPlatform {
  final seeks = <Duration>[];
  @override
  Future<void> init() async {}
  @override
  Future<void> setMixWithOthers(bool value) async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Stream<VideoEvent> videoEventsFor(int id) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 22),
      size: const Size(3840, 2160),
    ),
  );
  @override
  Future<void> setLooping(int id, bool value) async {}
  @override
  Future<void> setVolume(int id, double value) async {}
  @override
  Future<void> setPlaybackSpeed(int id, double value) async {}
  @override
  Future<void> pause(int id) async {}
  @override
  Future<void> seekTo(int id, Duration value) async {
    seeks.add(value);
  }

  @override
  Future<void> dispose(int id) async {}
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();
}

void main() {
  testWidgets(
    'preview resumes using a verified identity absent from credentials',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final original = (await fixture()).store;
      final store = SourceStore(
        original.preferences,
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      );
      for (final instance in original.instances) {
        await store.save(instance);
      }
      final registry = ResumeFixture(store), platform = ResumePlatform();
      final previous = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      final state = VideoState(store.preferences);
      await state.saveProgress(
        'sample.one',
        'verified-account',
        'work',
        'video',
        const Duration(milliseconds: 5500),
      );
      final asset = <String, dynamic>{
        'id': 'video',
        'mediaKind': 'video',
        'mimeType': 'video/mp4',
        'variants': [
          {
            'id': '4k',
            'mimeType': 'video/mp4',
            'purposes': ['playback'],
          },
        ],
      };
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'assets': [asset],
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryVideo(registry, work, asset, active: true),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      expect(platform.seeks, [const Duration(milliseconds: 5500)]);
      expect(tester.widget<Slider>(find.byType(Slider)).value, 5500);
      expect(find.byTooltip('播放'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      expect(
        state.progress('sample.one', 'verified-account', 'work', 'video'),
        const Duration(milliseconds: 5500),
      );
    },
  );
}
