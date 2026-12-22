import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_android/src/messages.g.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/android_video_startup.dart';
import 'package:wowgallery/plugins/playback_session.dart';
import 'package:wowgallery/plugins/video_playback.dart';

class NativePlayer extends VideoPlayerInstanceApi {
  final events = StreamController<PlatformVideoEvent>();
  final seeks = <int>[];
  int position = 0;
  int duration = 20000;
  bool initialized = false;
  Object? seekFailure;
  int? failureSeekNumber;
  bool endedAsZeroSize = false;
  bool zeroSizeOnInitialize = false;
  void initializeEvent() {
    if (initialized) return;
    initialized = true;
    events.add(
      InitializationEvent(
        duration: duration,
        width: zeroSizeOnInitialize ? 0 : 1920,
        height: zeroSizeOnInitialize ? 0 : 1080,
        rotationCorrection: 0,
      ),
    );
  }

  @override
  Future<void> seekTo(int value) async {
    seeks.add(value);
    if (seekFailure != null &&
        (failureSeekNumber == null || seeks.length == failureSeekNumber)) {
      throw seekFailure!;
    }
    position = value;
    if (value >= duration) {
      if (endedAsZeroSize) {
        zeroSizeOnInitialize = true;
        initializeEvent();
      } else {
        events.add(
          PlaybackStateChangeEvent(state: PlatformPlaybackState.ended),
        );
      }
    } else {
      initializeEvent();
    }
  }

  @override
  Future<void> setLooping(bool looping) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setPlaybackSpeed(double speed) async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> play() async {}
  @override
  Future<int> getCurrentPosition() async => position;
  @override
  Future<int> getBufferedPosition() async => position;
}

class NativeApi extends AndroidVideoPlayerApi {
  final players = <int, NativePlayer>{1: NativePlayer()};
  NativePlayer get native => players[1]!;
  final locators = <String>[];
  Completer<void>? creationGate;
  Completer<void>? disposalGate;
  final disposing = Completer<void>();
  bool initializeOnCreate = false, replacementZeroSize = false;
  final created = Completer<void>();
  int creations = 0, disposals = 0;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<TexturePlayerIds> createForTextureView(CreationOptions options) async {
    creations++;
    final id = creations;
    locators.add(options.uri);
    final player = players.putIfAbsent(id, NativePlayer.new);
    if (!created.isCompleted) created.complete();
    await creationGate?.future;
    if (initializeOnCreate || id > 1) {
      if (id > 1) player.zeroSizeOnInitialize = replacementZeroSize;
      scheduleMicrotask(player.initializeEvent);
    }
    return TexturePlayerIds(playerId: id, textureId: id + 6);
  }

  @override
  Future<void> dispose(int playerId) async {
    disposals++;
    if (!disposing.isCompleted) disposing.complete();
    await disposalGate?.future;
  }
}

const local = 'http://127.0.0.1:4321/opaque';

class AuthorizedHandle implements VideoTransportHandle {
  @override
  final uri = Uri.parse(local);
  @override
  bool isClosed = false;
  @override
  bool get seekable => true;
  @override
  String? get errorMessage => null;
  @override
  Future<void> close() async {
    isClosed = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('HDR uses the native surface view while SDR keeps the texture path', () {
    final hdr = NativeVideoEngine(Uri.parse(local), useHdrSurface: true);
    final sdr = NativeVideoEngine(Uri.parse(local));
    expect(hdr.player.viewType, VideoViewType.platformView);
    expect(sdr.player.viewType, VideoViewType.textureView);
  });
  late NativeApi api;
  late AndroidVideoStartup platform;
  setUp(() {
    api = NativeApi();
    platform = AndroidVideoStartup.test(
      pluginApi: api,
      playerApiProvider: (id) => api.players[id]!,
      videoEventStreamProvider: (id) =>
          api.players[int.parse(id)]!.events.stream,
    );
    final original = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() {
      VideoPlayerPlatform.instance = original;
    });
  });

  test(
    'initialized video retains the cover until its own Media3 frame',
    () async {
      final frames = StreamController<Object?>.broadcast();
      addTearDown(frames.close);
      final api = NativeApi()..initializeOnCreate = true;
      VideoPlayerPlatform.instance = AndroidVideoStartup.test(
        pluginApi: api,
        playerApiProvider: (id) => api.players[id]!,
        videoEventStreamProvider: (id) =>
            api.players[int.parse(id)]!.events.stream,
        firstFrames: (_) => frames.stream,
      );
      final controller = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, _) async => AuthorizedHandle(),
      );
      addTearDown(controller.dispose);
      await controller.prepare();
      expect(controller.videoSizeReady, isTrue);
      expect(controller.firstFrameReady, isFalse);
      final ready = Completer<void>();
      controller.addListener(() {
        if (controller.firstFrameReady && !ready.isCompleted) ready.complete();
      });
      frames.add(true);
      await ready.future.timeout(const Duration(seconds: 2));
      await controller.stop();
      expect(controller.firstFrameReady, isFalse);
    },
  );

  test(
    'an actual end-position zero-size initialization restarts once on the same handle',
    () async {
      api.native.endedAsZeroSize = true;
      final engine = NativeVideoEngine(Uri.parse(local))
        ..setInitialPosition(const Duration(seconds: 30));
      await engine.initialize();
      expect(engine.value.size.width, greaterThan(0));
      expect(api.creations, 2);
      expect(api.disposals, 1);
      expect(api.locators, [local, local]);
      await engine.release();
      expect(api.disposals, 2);
    },
  );

  test(
    'an overestimated hint recovers using the same authorized resource once',
    () async {
      api.native.endedAsZeroSize = true;
      var opens = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        resume: const Duration(seconds: 30),
        durationHint: const Duration(seconds: 60),
        open: (_, __) async {
          opens++;
          return AuthorizedHandle();
        },
      );
      addTearDown(player.dispose);
      await player.prepare();
      expect(player.error, isNull);
      expect(player.value!.size.width, greaterThan(0));
      expect(player.value!.position, Duration.zero);
      expect(api.creations, 2);
      expect(api.locators, [local, local]);
      expect(opens, 1);
      await player.stop();
      expect(api.disposals, 2);
    },
  );

  test(
    'a zero-size replacement remains a decoding failure without another attempt',
    () async {
      api.native.endedAsZeroSize = true;
      api.replacementZeroSize = true;
      var opens = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        resume: const Duration(seconds: 30),
        durationHint: const Duration(seconds: 60),
        open: (_, __) async {
          opens++;
          return AuthorizedHandle();
        },
      );
      addTearDown(player.dispose);
      await player.prepare();
      expect(player.error, isNotNull);
      expect(api.creations, 2);
      expect(api.disposals, 2);
      expect(opens, 1);
    },
  );

  test(
    'cancellation during end-position disposal prevents recreation',
    () async {
      api.native.endedAsZeroSize = true;
      api.disposalGate = Completer();
      final engine = NativeVideoEngine(Uri.parse(local))
        ..setInitialPosition(const Duration(seconds: 30));
      final opening = engine.initialize();
      await api.disposing.future;
      await engine.release();
      api.disposalGate!.complete();
      await opening;
      expect(api.creations, 1);
      expect(api.disposals, 1);
    },
  );

  test('a native seek error is not retried by end-position recovery', () async {
    api.native.seekFailure = PlatformException(code: 'network_or_permission');
    final engine = NativeVideoEngine(Uri.parse(local))
      ..setInitialPosition(const Duration(seconds: 30));
    await expectLater(engine.initialize(), throwsA(isA<PlatformException>()));
    await engine.release();
    expect(api.creations, 1);
    expect(api.disposals, 1);
  });

  test(
    'seek is applied before initialized and the normal sync does not seek twice',
    () async {
      final ticket = platform.reserve(
        Uri.parse(local),
        const Duration(seconds: 9),
      )!;
      final controller = VideoPlayerController.networkUrl(Uri.parse(local));
      addTearDown(() async {
        ticket.cancel();
        await controller.dispose();
      });
      await controller.initialize();
      expect(api.native.seeks, [9000]);
      await controller.seekTo(const Duration(seconds: 9));
      expect(api.native.seeks, [9000]);
      expect(controller.value.position, const Duration(seconds: 9));
      await controller.seekTo(const Duration(seconds: 9));
      expect(api.native.seeks, [
        9000,
        9000,
      ], reason: 'only initialization sync can be coalesced');
      expect(api.creations, 1);
    },
  );

  test(
    'outdated progress beyond the duration recovers once without recreating',
    () async {
      final ticket = platform.reserve(
        Uri.parse(local),
        const Duration(seconds: 30),
      )!;
      final controller = VideoPlayerController.networkUrl(Uri.parse(local));
      addTearDown(() async {
        ticket.cancel();
        await controller.dispose();
      });
      await controller.initialize();
      expect(api.native.seeks, [30000, 0]);
      expect(controller.value.isInitialized, isTrue);
      expect(controller.value.isCompleted, isFalse);
      expect(api.creations, 1);
      await controller.seekTo(Duration.zero);
      expect(api.native.position, 0);
    },
  );

  test(
    'cancellation while create is pending does not apply a stale seek',
    () async {
      api.creationGate = Completer();
      final ticket = platform.reserve(
        Uri.parse(local),
        const Duration(seconds: 9),
      )!;
      final controller = VideoPlayerController.networkUrl(Uri.parse(local));
      final opening = controller.initialize();
      await api.created.future;
      ticket.cancel();
      api.creationGate!.complete();
      api.native.initializeEvent();
      await opening;
      expect(api.native.seeks, isEmpty);
      await controller.dispose();
      expect(api.disposals, 1);
    },
  );

  test(
    'early native seek errors reach initialization and the created engine is released',
    () async {
      api.native.seekFailure = PlatformException(code: 'seek_failed');
      final ticket = platform.reserve(
        Uri.parse(local),
        const Duration(seconds: 9),
      )!;
      final controller = VideoPlayerController.networkUrl(Uri.parse(local));
      await expectLater(
        controller.initialize(),
        throwsA(isA<PlatformException>()),
      );
      ticket.cancel();
      await controller.dispose();
      expect(api.disposals, 1);
    },
  );

  test(
    'failed stale-progress recovery ends initialization and releases the engine',
    () async {
      api.native.seekFailure = PlatformException(code: 'reset_failed');
      api.native.failureSeekNumber = 2;
      final ticket = platform.reserve(
        Uri.parse(local),
        const Duration(seconds: 30),
      )!;
      final controller = VideoPlayerController.networkUrl(Uri.parse(local));
      await expectLater(
        controller.initialize().timeout(const Duration(seconds: 2)),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'reset_failed',
          ),
        ),
      );
      ticket.cancel();
      await controller.dispose();
      expect(api.native.seeks, [30000, 0]);
      expect(api.creations, 1);
      expect(api.disposals, 1);
    },
  );

  test(
    'only exact authorized local handle identities may reserve startup',
    () async {
      for (final address in [
        'https://example.test/file',
        'http://localhost:4321/opaque',
        '$local?x=1',
        '$local#x',
      ]) {
        expect(
          platform.reserve(Uri.parse(address), const Duration(seconds: 9)),
          isNull,
        );
      }
      expect(platform.reserve(Uri.parse(local), Duration.zero), isNull);
      final ticket = platform.reserve(
        Uri.parse(local),
        const Duration(seconds: 9),
      )!;
      final controller = VideoPlayerController.networkUrl(
        Uri.parse('$local-other'),
      );
      final opening = controller.initialize();
      await api.created.future;
      api.native.initializeEvent();
      await opening;
      expect(api.native.seeks, isEmpty);
      ticket.cancel();
      await controller.dispose();
    },
  );
  test(
    'a canceled old reservation cannot remove a newer intent for the handle',
    () async {
      final old = platform.reserve(
        Uri.parse(local),
        const Duration(seconds: 7),
      )!;
      final current = platform.reserve(
        Uri.parse(local),
        const Duration(seconds: 9),
      )!;
      old.cancel();
      final controller = VideoPlayerController.networkUrl(Uri.parse(local));
      await controller.initialize();
      expect(api.native.seeks, [9000]);
      current.cancel();
      await controller.dispose();
    },
  );
}
