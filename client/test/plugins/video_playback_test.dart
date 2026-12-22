import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:video_player/video_player.dart';
import 'package:wowgallery/plugins/playback_session.dart';
import 'package:wowgallery/plugins/video_playback.dart';

class Transport implements VideoTransportHandle {
  @override
  final uri = Uri.parse('http://127.0.0.1:1234/opaque');
  @override
  bool isClosed = false;
  @override
  bool? seekable = true;
  @override
  String? errorMessage;
  @override
  Future<void> close() async {
    isClosed = true;
  }
}

class BoundedTransport extends Transport implements PreviewBufferTransport {
  bool preloading = false;
  @override
  void setPreloading(bool value) => preloading = value;
}

class StartupEngine extends Engine implements VideoEngineStartup {
  StartupEngine(super.log);
  final positions = <Duration>[];
  @override
  void setInitialPosition(Duration position) => positions.add(position);
}

class FailingFirstPlayEngine extends Engine {
  FailingFirstPlayEngine(super.log);
  @override
  Future<void> play() async => throw StateError('play rejected');
}

class Engine extends ChangeNotifier implements VideoEngine {
  Engine(this.log);
  final List<String> log;
  int playCount = 0;
  @override
  VideoPlayerValue value = VideoPlayerValue(
    duration: const Duration(seconds: 20),
  );
  @override
  Widget get view => const SizedBox();
  @override
  Future<void> initialize() async {
    value = value.copyWith(isInitialized: true, size: const Size(1920, 1080));
  }

  @override
  Future<void> play() async {
    playCount++;
    value = value.copyWith(isPlaying: true);
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    value = value.copyWith(isPlaying: false);
    notifyListeners();
  }

  @override
  Future<void> seek(Duration position) async {
    value = value.copyWith(position: position);
  }

  @override
  Future<void> speed(double v) async {
    value = value.copyWith(playbackSpeed: v);
  }

  @override
  Future<void> volume(double v) async {
    value = value.copyWith(volume: v);
  }

  @override
  Future<void> looping(bool v) async {}
  @override
  Future<void> release() async {
    log.add('release');
    super.dispose();
  }
}

void main() {
  test('detail takes the bounded preview decoder and transport once', () async {
    final pool = VideoPlaybackPool();
    final native = Engine(<String>[]);
    final transport = BoundedTransport();
    const reference = AssetRef(WorkRef('sample.one', 'work'), 'video');
    final preview = VideoPlaybackController(
      pool: pool,
      reference: reference,
      open: (_, _) async => transport,
      engine: (_) => native,
      previewLimit: const Duration(seconds: 5),
    );
    final detail = VideoPlaybackController(
      pool: pool,
      reference: reference,
      open: (_, _) async => throw StateError('already authorized'),
      rate: 1.5,
      resume: const Duration(seconds: 10),
    );
    addTearDown(detail.dispose);
    await preview.start();
    await preview.seek(const Duration(seconds: 2));
    expect(transport.preloading, isTrue);
    expect(
      await detail.adoptPreparedPreview(preview, current: () => false),
      isFalse,
    );
    expect(preview.engine, same(native));
    expect(
      await detail.adoptPreparedPreview(preview, current: () => true),
      isTrue,
    );
    expect(detail.engine, same(native));
    expect(detail.value?.playbackSpeed, 1.5);
    expect(detail.value?.position, const Duration(seconds: 2));
    expect(detail.value?.isPlaying, isFalse);
    preview.dispose();
    await pool.run(() async {});
    expect(transport.isClosed, isFalse);
    expect(transport.preloading, isTrue);
    await detail.start();
    expect(transport.preloading, isFalse);
    await detail.stop();
    expect(transport.isClosed, isTrue);
    expect(native.log, ['release']);
  });

  test(
    'seek clamps to decoded duration and preserves paused playback',
    () async {
      final engine = RecordingSeekEngine();
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: const AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async => Transport(),
        engine: (_) => engine,
      );
      addTearDown(player.dispose);
      await player.prepare();
      await player.seek(const Duration(seconds: -10));
      await player.seek(const Duration(seconds: 90));
      expect(engine.targets, [Duration.zero, const Duration(seconds: 20)]);
      expect(player.value!.isPlaying, isFalse);
    },
  );

  test('seek cannot bypass unsupported Range or a closed transport', () async {
    final transport = Transport()..seekable = false;
    final engine = RecordingSeekEngine();
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: const AssetRef(WorkRef('sample.one', 'work'), 'video'),
      open: (_, __) async => transport,
      engine: (_) => engine,
    );
    addTearDown(player.dispose);
    await player.prepare();
    await player.seek(const Duration(seconds: 10));
    transport.seekable = true;
    await transport.close();
    await player.seek(const Duration(seconds: 10));
    expect(engine.targets, isEmpty);
  });

  test('preview seek stays within both preview and decoded limits', () async {
    final engine = RecordingSeekEngine();
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: const AssetRef(WorkRef('sample.one', 'work'), 'video'),
      previewLimit: const Duration(seconds: 3),
      open: (_, __) async => BoundedTransport(),
      engine: (_) => engine,
    );
    addTearDown(player.dispose);
    await player.prepare();
    await player.seek(const Duration(seconds: 10));
    engine.value = engine.value.copyWith(duration: const Duration(seconds: 2));
    await player.seek(const Duration(seconds: 10));
    expect(engine.targets, [
      const Duration(seconds: 3),
      const Duration(seconds: 2),
    ]);
  });

  test(
    'late seek completion cannot mark a new unplayed session for history',
    () async {
      final gate = Completer<void>();
      final old = RecordingSeekEngine(gate: gate);
      final next = RecordingSeekEngine();
      final saved = <Duration>[];
      var opens = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: const AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async => Transport(),
        engine: (_) => opens++ == 0 ? old : next,
        onPosition: (position) async => saved.add(position),
      );
      addTearDown(player.dispose);
      await player.prepare();
      final seeking = player.seek(const Duration(seconds: 10));
      expect(old.targets, [const Duration(seconds: 10)]);
      await player.stop();
      await player.prepare();
      gate.complete();
      await seeking;
      expect(player.engine, same(next));
      expect(player.value!.position, Duration.zero);
      await player.stop();
      expect(saved, isEmpty);
    },
  );

  for (final preview in [false, true]) {
    for (final seekable in [false, true]) {
      test(
        'initial seek respects preview and transport support (preview=$preview seekable=$seekable)',
        () async {
          final engine = StartupEngine(<String>[]);
          final transport = BoundedTransport()..seekable = seekable;
          final player = VideoPlaybackController(
            pool: VideoPlaybackPool(),
            reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
            resume: const Duration(seconds: 9),
            durationHint: const Duration(seconds: 20),
            previewLimit: preview ? const Duration(seconds: 3) : null,
            open: (_, __) async => transport,
            engine: (_) => engine,
          );
          addTearDown(player.dispose);
          await player.prepare();
          expect(
            engine.positions,
            !preview && seekable ? [const Duration(seconds: 9)] : isEmpty,
          );
        },
      );
    }
  }
  for (final hint in <Duration?>[
    null,
    Duration.zero,
    const Duration(seconds: 8),
    const Duration(seconds: 9),
    const Duration(seconds: 10),
  ]) {
    test(
      'unknown or near-end duration hint retains normal startup ($hint)',
      () async {
        final engine = StartupEngine(<String>[]);
        var opens = 0;
        final player = VideoPlaybackController(
          pool: VideoPlaybackPool(),
          reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
          resume: const Duration(seconds: 9),
          durationHint: hint,
          open: (_, __) async {
            opens++;
            return Transport();
          },
          engine: (_) => engine,
        );
        addTearDown(player.dispose);
        await player.prepare();
        expect(engine.positions, isEmpty);
        expect(player.error, isNull);
        expect(player.value!.position, const Duration(seconds: 9));
        expect(opens, 1);
      },
    );
  }
  test(
    'selecting the pending version shares its load and playback intent',
    () async {
      final entered = Completer<void>(), gate = Completer<void>();
      var opens = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async {
          opens++;
          return Transport();
        },
        engine: (_) => PreparingEngine(<String>[], entered, gate),
      );
      addTearDown(player.dispose);
      player.variantId = 'original';
      final starting = player.start();
      await entered.future;
      final selecting = player.switchVersion('original');
      gate.complete();
      await Future.wait([starting, selecting]);
      expect(opens, 1);
      expect(player.value!.isPlaying, isTrue);
    },
  );

  test(
    'a closed current transport is reopened instead of reusing stale state',
    () async {
      final transports = <Transport>[];
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async {
          final transport = Transport();
          transports.add(transport);
          return transport;
        },
        engine: (_) => Engine(<String>[]),
      );
      addTearDown(player.dispose);
      player.variantId = 'original';
      await player.prepare();
      await transports.single.close();
      await player.switchVersion('original');
      expect(transports, hasLength(2));
      expect(transports.last.isClosed, isFalse);
    },
  );

  test(
    'selecting the current ready version preserves engine and buffer',
    () async {
      var opens = 0;
      final engines = <Engine>[];
      final transport = Transport();
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async {
          opens++;
          return transport;
        },
        engine: (_) {
          final engine = Engine(<String>[]);
          engines.add(engine);
          return engine;
        },
      );
      addTearDown(player.dispose);
      player.variantId = 'original';
      await player.start();
      await player.seek(const Duration(seconds: 7));
      await player.switchVersion('original');
      expect(opens, 1, reason: 'the selected version is already buffered');
      expect(identical(player.engine, engines.first), isTrue);
      expect(transport.isClosed, isFalse);
      expect(player.value!.position, const Duration(seconds: 7));
      expect(player.value!.isPlaying, isTrue);
    },
  );

  test(
    'player gain survives mute and version changes without changing defaults',
    () async {
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async => Transport(),
        engine: (_) => Engine(<String>[]),
      );
      await player.prepare();
      await player.setVolume(.35);
      expect(player.muted, isFalse);
      expect(player.value!.volume, .35);
      await player.setMuted(true);
      expect(player.value!.volume, 0);
      await player.setMuted(false);
      expect(player.value!.volume, .35);
      await player.switchVersion('other');
      expect(player.value!.volume, .35);
      player.dispose();
    },
  );
  test('playing a completed video restarts from the beginning', () async {
    final engines = <Engine>[], transports = <Transport>[];
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
      open: (_, __) async {
        final transport = Transport();
        transports.add(transport);
        return transport;
      },
      engine: (_) {
        final engine = Engine(<String>[]);
        engines.add(engine);
        return engine;
      },
    );
    await player.prepare();
    final engine = engines.single;
    engine.value = engine.value.copyWith(
      position: const Duration(seconds: 20),
      isCompleted: true,
    );
    await player.start();
    expect(transports, hasLength(2));
    expect(transports.first.isClosed, isTrue);
    expect(player.value!.position, Duration.zero);
    expect(player.value!.isPlaying, isTrue);
    player.dispose();
  });

  for (final duringPreparation in [false, true]) {
    test(
      'denied focus keeps an unplayed session bounded and releasable (early=$duringPreparation)',
      () async {
        final entered = Completer<void>(), gate = Completer<void>();
        final transport = BoundedTransport();
        final engine = PreparingEngine(<String>[], entered, gate);
        final player = VideoPlaybackController(
          pool: VideoPlaybackPool(),
          reference: AssetRef(WorkRef('x', 'post'), 'video'),
          open: (_, __) async => transport,
          engine: (_) => engine,
          focus: () async => false,
        );
        final loading = duringPreparation ? player.prepare() : player.start();
        await entered.future;
        final earlyPlay = duringPreparation ? player.start() : null;
        gate.complete();
        await loading;
        await earlyPlay;
        expect(engine.playCount, 0);
        expect(transport.preloading, isTrue);
        await player.pause();
        expect(transport.isClosed, isTrue);
        expect(player.engine, isNull);
        player.dispose();
      },
    );
  }

  test(
    'first play rejection retains the preview budget until release',
    () async {
      final transport = BoundedTransport();
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('x', 'post'), 'video'),
        open: (_, __) async => transport,
        engine: (_) => FailingFirstPlayEngine(<String>[]),
        focus: () async => true,
      );
      await player.prepare();
      await expectLater(player.start(), throwsStateError);
      expect(transport.preloading, isTrue);
      await player.pause();
      expect(transport.isClosed, isTrue);
      player.dispose();
    },
  );

  test(
    'pending focus stays bounded and background cancels the unplayed session',
    () async {
      final entered = Completer<void>(), focus = Completer<bool>();
      final transport = BoundedTransport();
      final engine = Engine(<String>[]);
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('x', 'post'), 'video'),
        open: (_, __) async => transport,
        engine: (_) => engine,
        focus: () {
          entered.complete();
          return focus.future;
        },
      );
      final starting = player.start();
      await entered.future;
      expect(transport.preloading, isTrue);
      final pausing = player.pause();
      focus.complete(true);
      await starting;
      await pausing;
      expect(engine.playCount, 0);
      expect(transport.isClosed, isTrue);
      player.dispose();
    },
  );

  test(
    'preparing and closing never plays, takes focus or saves progress',
    () async {
      final engine = Engine(<String>[]), saved = <Duration>[];
      var opens = 0, focuses = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('x', 'post'), 'video'),
        open: (ref, cancel) async {
          opens++;
          expect(ref.variantId, '4k');
          return Transport();
        },
        engine: (_) => engine,
        resume: const Duration(milliseconds: 5500),
        focus: () async {
          focuses++;
          return true;
        },
        onPosition: (value) async => saved.add(value),
      )..variantId = '4k';
      await player.prepare();
      await player.prepare();
      expect(opens, 1);
      expect(engine.value.position, const Duration(milliseconds: 5500));
      expect(engine.value.isPlaying, isFalse);
      await player.stop();
      expect(saved, isEmpty);
      expect(focuses, 0);
      expect(engine.playCount, 0);
      player.dispose();
    },
  );
  test(
    'play during preparation joins the selected load exactly once',
    () async {
      final entered = Completer<void>(), gate = Completer<void>();
      final engine = PreparingEngine(<String>[], entered, gate);
      var opens = 0, focuses = 0;
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('x', 'post'), 'video'),
        open: (_, cancel) async {
          opens++;
          return Transport();
        },
        engine: (_) => engine,
        resume: const Duration(milliseconds: 5500),
        focus: () async {
          focuses++;
          return true;
        },
      );
      final preparing = player.prepare();
      await entered.future;
      final first = player.start(), second = player.start();
      gate.complete();
      await Future.wait([preparing, first, second]);
      expect(opens, 1);
      expect(engine.playCount, 1);
      expect(focuses, 1);
      expect(engine.value.position, const Duration(milliseconds: 5500));
      await player.stop();
      player.dispose();
    },
  );
  for (final play in [false, true]) {
    test(
      'cancelled preparation can immediately restart (play=$play)',
      () async {
        final entered = Completer<void>(), gate = Completer<void>();
        final engines = <Engine>[];
        var opens = 0;
        final player = VideoPlaybackController(
          pool: VideoPlaybackPool(),
          reference: AssetRef(WorkRef('x', 'post'), 'video'),
          open: (_, cancel) async {
            opens++;
            return Transport();
          },
          engine: (_) {
            final engine = engines.isEmpty
                ? PreparingEngine(<String>[], entered, gate)
                : Engine(<String>[]);
            engines.add(engine);
            return engine;
          },
        );
        final first = player.prepare();
        await entered.future;
        final stopping = player.stop();
        final restarting = play ? player.start() : player.prepare();
        gate.complete();
        await Future.wait([first, stopping, restarting]);
        expect(opens, 2);
        expect(player.value?.isInitialized, isTrue);
        expect(player.value?.isPlaying, play);
        expect(engines.last.playCount, play ? 1 : 0);
        await player.stop();
        player.dispose();
      },
    );
  }
  test(
    'repeated play while focus is pending does not cancel the first click',
    () async {
      final entered = Completer<void>(), gate = Completer<bool>();
      final engine = Engine(<String>[]);
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('x', 'post'), 'video'),
        open: (_, cancel) async => Transport(),
        engine: (_) => engine,
        focus: () {
          entered.complete();
          return gate.future;
        },
      );
      await player.prepare();
      final first = player.toggle();
      await entered.future;
      await player.toggle();
      gate.complete(true);
      await first;
      expect(engine.playCount, 1);
      await player.stop();
      player.dispose();
    },
  );
  test('denied focus clears intent and never starts the engine', () async {
    final engine = Engine(<String>[]), states = <bool>[];
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('a', 'b'), 'c'),
      open: (_, cancel) async => Transport(),
      engine: (_) => engine,
      focus: () async => false,
      onPlaying: states.add,
    );
    await player.start();
    expect(engine.playCount, 0);
    expect(player.error, contains('音频焦点'));
    engine.notifyListeners();
    expect(states.last, isFalse);
    player.dispose();
  });

  test(
    'native events during focus acquisition retain playback intent',
    () async {
      final engine = Engine(<String>[]), states = <bool>[];
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('a', 'b'), 'c'),
        open: (_, cancel) async => Transport(),
        engine: (_) => engine,
        focus: () async {
          engine.notifyListeners();
          await Future<void>.delayed(Duration.zero);
          return true;
        },
        onPlaying: states.add,
      );
      await player.start();
      expect(states, isNotEmpty);
      expect(states.every((playing) => playing), isTrue);
      player.dispose();
    },
  );

  test('native starting events do not abandon granted audio focus', () async {
    final log = <String>[], states = <bool>[];
    final engine = StartingEngine(log);
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('a', 'b'), 'c'),
      open: (_, cancel) async => Transport(),
      engine: (_) => engine,
      focus: () async => true,
      onPlaying: states.add,
    );
    await player.start();
    expect(engine.value.isPlaying, isTrue);
    expect(states, isNotEmpty);
    expect(states.every((playing) => playing), isTrue);
    await player.pause();
    expect(states.last, isFalse);
    player.dispose();
  });

  test('buffering retains audio focus and completion releases it', () async {
    final engine = Engine(<String>[]), states = <bool>[];
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('a', 'b'), 'c'),
      open: (_, cancel) async => Transport(),
      engine: (_) => engine,
      focus: () async => true,
      onPlaying: states.add,
    );
    await player.start();
    engine.value = engine.value.copyWith(isPlaying: false, isBuffering: false);
    engine.notifyListeners();
    expect(states.last, isTrue);
    expect(player.playbackRequested, isTrue);
    engine.value = engine.value.copyWith(position: engine.value.duration);
    engine.notifyListeners();
    expect(states.last, isFalse);
    expect(player.playbackRequested, isFalse);
    player.dispose();
  });

  test('explicit completion releases focus even without duration', () async {
    final engine = Engine(<String>[]), states = <bool>[];
    engine.value = engine.value.copyWith(duration: Duration.zero);
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('a', 'b'), 'c'),
      open: (_, cancel) async => Transport(),
      engine: (_) => engine,
      focus: () async => true,
      onPlaying: states.add,
    );
    await player.start();
    expect(states.last, isTrue);
    engine.value = engine.value.copyWith(isPlaying: false, isCompleted: true);
    engine.notifyListeners();
    expect(states.last, isFalse);
    player.dispose();
  });

  test('replay ignores a stale completed state while play settles', () async {
    final engine = StartingEngine(<String>[]), states = <bool>[];
    engine.value = engine.value.copyWith(
      duration: Duration.zero,
      isCompleted: true,
    );
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('a', 'b'), 'c'),
      open: (_, cancel) async => Transport(),
      engine: (_) => engine,
      focus: () async => true,
      onPlaying: states.add,
    );
    await player.start();
    expect(engine.value.isPlaying, isTrue);
    expect(states.every((playing) => playing), isTrue);
    player.dispose();
  });

  test(
    'resume command failure releases focus without a native error event',
    () async {
      final engine = FailingResumeEngine(<String>[]), states = <bool>[];
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('a', 'b'), 'c'),
        open: (_, cancel) async => Transport(),
        engine: (_) => engine,
        focus: () async => true,
        onPlaying: states.add,
      );
      await player.start();
      await player.pause();
      states.clear();
      await expectLater(player.toggle(), throwsStateError);
      expect(states.last, isFalse);
      expect(engine.value.isPlaying, isFalse);
      engine.notifyListeners();
      expect(states.last, isFalse);
      player.dispose();
    },
  );

  test(
    'page removal cancels a pending focus grant without starting playback',
    () async {
      final entered = Completer<void>(),
          gate = Completer<bool>(),
          log = <String>[];
      final engine = Engine(log);
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('a', 'b'), 'c'),
        open: (_, cancel) async => Transport(),
        engine: (_) => engine,
        focus: () {
          entered.complete();
          return gate.future;
        },
      );
      final start = player.start();
      await entered.future;
      final stop = player.stop();
      gate.complete(true);
      await start;
      await stop;
      expect(engine.value.position, Duration.zero);
      expect(engine.playCount, 0);
      player.dispose();
    },
  );
  test('background pause wins over a late audio focus grant', () async {
    final gate = Completer<bool>(),
        entered = Completer<void>(),
        log = <String>[];
    final player = VideoPlaybackController(
      pool: VideoPlaybackPool(),
      reference: AssetRef(WorkRef('a', 'b'), 'c'),
      open: (_, cancel) async => Transport(),
      engine: (_) => Engine(log),
      focus: () {
        entered.complete();
        return gate.future;
      },
    );
    final start = player.start();
    await entered.future;
    final pause = player.pause();
    gate.complete(true);
    await start;
    await pause;
    expect(player.value?.isPlaying ?? false, isFalse);
    player.dispose();
  });
  test(
    'cancelled initialization cannot play; a zero-size video is rejected',
    () async {
      final gate = Completer<void>(), log = <String>[];
      final transport = Transport(), engine = DelayedEngine(log, gate);
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('a', 'b'), 'c'),
        open: (_, cancel) async => transport,
        engine: (_) => engine,
      );
      final loading = player.start();
      await Future<void>.delayed(Duration.zero);
      await player.stop();
      gate.complete();
      await loading;
      expect(transport.isClosed, isTrue);
      expect(engine.value.isPlaying, isFalse);
      expect(player.engine, isNull);
      player.dispose();
      final invalid = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('a', 'b'), 'c'),
        open: (_, cancel) async => Transport(),
        engine: (_) => ZeroEngine(log),
      );
      await invalid.start();
      expect(invalid.engine, isNull);
      expect(invalid.error, contains('视频画面'));
      invalid.dispose();
    },
  );
  test(
    'only one video owns playback and version changes preserve paused position',
    () async {
      final pool = VideoPlaybackPool(), log = <String>[];
      final sessions = <Transport>[];
      VideoPlaybackController create() => VideoPlaybackController(
        pool: pool,
        reference: AssetRef(WorkRef('source', '1'), 'media'),
        open: (ref, cancel) async {
          log.add('open');
          final s = Transport();
          sessions.add(s);
          return s;
        },
        engine: (_) => Engine(log),
      );
      final first = create(), second = create();
      expect(log, isEmpty);
      await first.start();
      await first.seek(const Duration(seconds: 8));
      await first.pause();
      await first.switchVersion('low');
      expect(first.value!.position.inSeconds, 8);
      expect(first.value!.isPlaying, isFalse);
      expect(log.take(3), ['open', 'release', 'open']);
      await second.start();
      expect(first.engine, isNull);
      expect(sessions.take(2).every((s) => s.isClosed), isTrue);
      await second.stop();
      expect(sessions.every((s) => s.isClosed), isTrue);
      first.dispose();
      second.dispose();
    },
  );
  test(
    'failed version retains the last good position for explicit recovery',
    () async {
      final log = <String>[];
      var variant = '';
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('a', 'b'), 'c'),
        open: (ref, cancel) async {
          variant = ref.variantId ?? '';
          return Transport();
        },
        engine: (_) => variant == 'broken' ? ZeroEngine(log) : Engine(log),
      );
      await player.switchVersion('good');
      await player.seek(const Duration(seconds: 8));
      await player.switchVersion('broken');
      expect(player.error, isNotNull);
      await player.switchVersion('good');
      expect(player.value!.position.inSeconds, 8);
      expect(player.value!.isPlaying, isFalse);
      player.dispose();
    },
  );
}

class RecordingSeekEngine extends Engine {
  RecordingSeekEngine({this.gate}) : super(<String>[]);
  final Completer<void>? gate;
  final targets = <Duration>[];
  @override
  Future<void> seek(Duration position) async {
    targets.add(position);
    if (gate != null) await gate!.future;
    await super.seek(position);
  }
}

class DelayedEngine extends Engine {
  DelayedEngine(super.log, this.gate);
  final Completer<void> gate;
  @override
  Future<void> initialize() => gate.future;
}

class PreparingEngine extends Engine {
  PreparingEngine(super.log, this.entered, this.gate);
  final Completer<void> entered, gate;
  @override
  Future<void> initialize() async {
    entered.complete();
    await gate.future;
    await super.initialize();
  }
}

class StartingEngine extends Engine {
  StartingEngine(super.log);
  @override
  Future<void> play() async {
    // Native engines can report not-playing before their play command settles.
    notifyListeners();
    await Future<void>.delayed(Duration.zero);
    await super.play();
  }
}

class FailingResumeEngine extends Engine {
  FailingResumeEngine(super.log);
  @override
  Future<void> play() async {
    final resumed = playCount > 0;
    await super.play();
    if (resumed) throw StateError('native play command partially failed');
  }
}

class ZeroEngine extends Engine {
  ZeroEngine(super.log);
  @override
  Future<void> initialize() async {
    value = value.copyWith(isInitialized: true);
  }
}
