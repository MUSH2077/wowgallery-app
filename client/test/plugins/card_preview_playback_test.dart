import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/video_playback.dart';
import 'video_playback_test.dart' show Engine, BoundedTransport, Transport;

class LatePauseEngine extends Engine {
  LatePauseEngine() : super([]);
  final paused = Completer<void>();
  int pauses = 0;
  @override
  Future<void> pause() {
    if (pauses++ == 0) return paused.future;
    return super.pause();
  }
}

void main() {
  test(
    'repeating the bounded preview seeks to zero on the same engine',
    () async {
      final transport = BoundedTransport();
      final engine = Engine([]);
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: const AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, _) async => transport,
        engine: (_) => engine,
        previewLimit: const Duration(seconds: 5),
        repeatPreview: true,
      );
      addTearDown(player.dispose);
      await player.start();
      engine.value = engine.value.copyWith(
        position: const Duration(seconds: 5),
      );
      engine.notifyListeners();
      await Future<void>.delayed(Duration.zero);
      expect(engine.value.position, Duration.zero);
      expect(engine.playCount, 2);
      expect(engine.value.volume, 0);
      expect(transport.preloading, isTrue);
      await player.stop();
      expect(transport.isClosed, isTrue);
    },
  );

  test(
    'short preview stays silent and bounded, holds at actual five seconds and never records',
    () async {
      final transport = BoundedTransport();
      final engine = Engine([]);
      var saved = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async => transport,
        engine: (_) => engine,
        previewLimit: const Duration(seconds: 5),
        muted: false,
        rate: 2,
        loop: true,
        resume: const Duration(seconds: 12),
        onPosition: (_) async => saved++,
      );
      await player.start();
      expect(transport.preloading, isTrue);
      expect(engine.value.volume, 0);
      expect(engine.value.playbackSpeed, 1);
      expect(engine.value.position, Duration.zero);
      await player.setMuted(false);
      await player.setVolume(1);
      await player.setSpeed(2);
      expect(engine.value.volume, 0);
      expect(engine.value.playbackSpeed, 1);
      // Wall time/buffering is not the clip clock: only engine position ends it.
      engine.value = engine.value.copyWith(
        position: const Duration(seconds: 4),
      );
      engine.notifyListeners();
      expect(engine.value.isPlaying, isTrue);
      engine.value = engine.value.copyWith(
        position: const Duration(milliseconds: 5300),
      );
      engine.notifyListeners();
      await Future<void>.delayed(Duration.zero);
      expect(engine.value.isPlaying, isFalse);
      expect(engine.value.position, const Duration(seconds: 5));
      expect(player.engine, same(engine));
      expect(transport.preloading, isTrue);
      await player.seek(Duration.zero);
      await player.start();
      expect(engine.value.isPlaying, isTrue);
      expect(transport.preloading, isTrue);
      await player.stop();
      expect(transport.isClosed, isTrue);
      expect(saved, 0);
      player.dispose();
    },
  );

  test(
    'short EOF pauses and shared pool replaces the previous foreground player',
    () async {
      final pool = VideoPlaybackPool();
      final old = BoundedTransport(), next = BoundedTransport();
      final engine = Engine([]);
      final first = VideoPlaybackController(
        pool: pool,
        reference: AssetRef(WorkRef('s', 'w'), 'v'),
        open: (_, __) async => old,
        engine: (_) => engine,
        previewLimit: const Duration(seconds: 5),
      );
      await first.start();
      engine.value = engine.value.copyWith(
        position: const Duration(seconds: 2),
        isCompleted: true,
      );
      engine.notifyListeners();
      await Future<void>.delayed(Duration.zero);
      expect(engine.value.isPlaying, isFalse);
      final second = VideoPlaybackController(
        pool: pool,
        reference: AssetRef(WorkRef('s', 'other'), 'v'),
        open: (_, __) async => next,
        engine: (_) => Engine([]),
      );
      await second.prepare();
      expect(old.isClosed, isTrue);
      expect(first.engine, isNull);
      await second.stop();
      first.dispose();
      second.dispose();
    },
  );

  test(
    'unbounded transport is refused and closed before a preview engine plays',
    () async {
      final transport = Transport();
      var engines = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('s', 'w'), 'v'),
        previewLimit: const Duration(seconds: 5),
        open: (_, __) async => transport,
        engine: (_) {
          engines++;
          return Engine([]);
        },
      );
      await player.start();
      expect(engines, 0);
      expect(transport.isClosed, isTrue);
      expect(player.errorObject, isNotNull);
      player.dispose();
    },
  );

  test(
    'close during preparation cancels and late handle cannot create an engine',
    () async {
      final ready = Completer<BoundedTransport>();
      final entered = Completer<void>();
      var engines = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('s', 'w'), 'v'),
        previewLimit: const Duration(seconds: 5),
        open: (_, cancel) {
          entered.complete();
          return ready.future;
        },
        engine: (_) {
          engines++;
          return Engine([]);
        },
      );
      final opening = player.start();
      await entered.future;
      final closing = player.stop();
      final late = BoundedTransport();
      ready.complete(late);
      await opening;
      await closing;
      await Future<void>.delayed(Duration.zero);
      expect(late.isClosed, isTrue);
      expect(engines, 0);
      player.dispose();
    },
  );
  test(
    'late old boundary pause failure cannot stop a new playback generation',
    () async {
      final old = LatePauseEngine(), next = Engine([]);
      var count = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('s', 'w'), 'v'),
        previewLimit: const Duration(seconds: 5),
        open: (_, __) async => BoundedTransport(),
        engine: (_) => count++ == 0 ? old : next,
      );
      await player.start();
      old.value = old.value.copyWith(
        position: const Duration(milliseconds: 5300),
      );
      old.notifyListeners();
      await player.stop();
      await player.start();
      expect(player.engine, same(next));
      old.paused.completeError(StateError('synthetic late pause failure'));
      await Future<void>.delayed(Duration.zero);
      expect(player.engine, same(next));
      expect(next.value.isPlaying, isTrue);
      expect(player.errorObject, isNull);
      await player.stop();
      player.dispose();
    },
  );
}
