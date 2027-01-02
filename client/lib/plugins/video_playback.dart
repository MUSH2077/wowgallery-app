import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:video_player/video_player.dart';
import 'playback_engine/dual_video_engine_router.dart';
import 'playback_engine/mpv_video_engine.dart';
import 'playback_session.dart';
import 'plugin_runtime.dart';
import 'video_playback_trace.dart';
import 'android_video_startup.dart';

/// One foreground engine. The native implementation never receives credentials.
abstract interface class VideoEngine implements Listenable {
  VideoPlayerValue get value;
  Widget get view;
  Future<void> initialize();
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> speed(double value);
  Future<void> volume(double value);
  Future<void> looping(bool value);
  Future<void> release();
}

abstract interface class VideoEngineStartup {
  void setInitialPosition(Duration position);
}

class NativeVideoEngine implements VideoEngine, VideoEngineStartup {
  NativeVideoEngine(
    Uri uri, {
    this.useHdrSurface = false,
    this.diagnostics,
    this.allowPictureInPicture = false,
  }) : _uri = uri,
       player = _createPlayer(uri, useHdrSurface, allowPictureInPicture);
  static VideoPlayerController _createPlayer(
    Uri uri,
    bool useHdrSurface,
    bool allowPictureInPicture,
  ) => VideoPlayerController.networkUrl(
    uri,
    viewType: useHdrSurface
        ? VideoViewType.platformView
        : VideoViewType.textureView,
    // The host owns focus so transient loss cannot automatically resume sound.
    videoPlayerOptions: VideoPlayerOptions(
      mixWithOthers: true,
      // The route owner pauses on background, except while Android owns PiP.
      allowBackgroundPlayback: allowPictureInPicture,
      // Keep a bounded recent window for backward seeks; engine release
      // drops it together with the account-scoped transport.
      backBufferDurationMs: 20000,
    ),
  );
  final Uri _uri;
  final bool useHdrSurface;
  final bool allowPictureInPicture;
  final VideoPlaybackTrace? diagnostics;
  VideoPlayerController player;
  final _listeners = <VoidCallback>[];
  bool _released = false;
  Duration _initialPosition = Duration.zero;
  VideoStartupTicket? _startup;
  bool _renderedFirstFrame = false;
  int _surfaceFrameRevision = 0;
  bool get hasPresentedFirstFrame =>
      _startup?.tracksFirstFrame != true || _renderedFirstFrame;

  /// Updated in playback profiling when Media3 renders to a new output.
  int get surfaceFrameRevision => _surfaceFrameRevision;
  void markCoverFadeCompleted() => diagnostics?.mark('cover_fade_completed');

  void _reserveStartup(Duration position) {
    _renderedFirstFrame = false;
    _startup = reserveVideoStartup(
      _uri,
      position,
      onTiming: VideoPlaybackTrace.enabled
          ? (timing) => diagnostics?.mark(
              'native_first_frame',
              decoderDurationMs: timing.decoderDurationMs,
              decoderToRenderMs: timing.decoderToRenderMs,
            )
          : null,
      onSurfaceFrame: VideoPlaybackTrace.enabled
          ? () {
              if (_released) return;
              _surfaceFrameRevision++;
              diagnostics?.mark('native_surface_frame');
            }
          : null,
      onFirstFrame: () {
        if (_released || _renderedFirstFrame) return;
        _renderedFirstFrame = true;
        for (final listener in _listeners.toList()) {
          listener();
        }
      },
      diagnostics: diagnostics,
    );
  }

  @override
  void setInitialPosition(Duration position) => _initialPosition = position;
  @override
  VideoPlayerValue get value => player.value;
  @override
  Widget get view => VideoPlayer(player);
  @override
  void addListener(VoidCallback listener) {
    _listeners.add(listener);
    player.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
    player.removeListener(listener);
  }

  @override
  Future<void> initialize() async {
    _reserveStartup(_initialPosition);
    try {
      diagnostics?.mark('initialize_begin');
      await player.initialize();
      diagnostics?.mark('initialize_returned');
      final value = player.value;
      if (!_released &&
          _startup != null &&
          value.duration > Duration.zero &&
          _initialPosition >= value.duration &&
          (value.size.width <= 0 || value.size.height <= 0)) {
        // Android may report READY with no decoded size when the initial seek
        // reaches the end. Its initialization event is one-shot. Recreate once
        // from zero using the same revocable handle; never re-resolve or retry
        // a network, permission or decoder error. The outer size check remains.
        _startup?.cancel();
        _startup = null;
        await player.dispose();
        if (_released) return;
        player = _createPlayer(_uri, useHdrSurface, allowPictureInPicture);
        for (final listener in _listeners) {
          player.addListener(listener);
        }
        _reserveStartup(Duration.zero);
        await player.initialize();
      }
    } catch (_) {
      _startup?.cancel();
      rethrow;
    }
  }

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> seek(Duration position) => player.seekTo(position);
  @override
  Future<void> speed(double value) => player.setPlaybackSpeed(value);
  @override
  Future<void> volume(double value) => player.setVolume(value);
  @override
  Future<void> looping(bool value) => player.setLooping(value);
  @override
  Future<void> release() {
    if (_released) return Future.value();
    _released = true;
    _startup?.cancel();
    return player.dispose();
  }
}

/// Fixed diagnostic labels only; never pass source content or platform errors.
enum VideoStopReason {
  requested,
  disposed,
  inactive,
  accountChanged,
  routeHidden,
  background,
  platformPause,
  engineError,
  transportClosed,
}

String _failureKind(Object error) => switch (error) {
  PlatformException() => 'platform',
  PluginExecutionException() => 'plugin',
  TimeoutException() => 'timeout',
  StateError() => 'state',
  _ => 'other',
};

bool _isDecoderInitializationError(PlatformException error) {
  final message = error.message ?? '';
  return const [
    'DecoderInitializationException',
    'MediaCodecVideoDecoderException',
    'Decoder init failed',
    'ERROR_CODE_DECODING_FAILED',
    'ERROR_CODE_DECODER_INIT_FAILED',
    'ERROR_CODE_DECODING_FORMAT_UNSUPPORTED',
  ].any(message.contains);
}

String? _failureCause(Object error) {
  if (error is! PlatformException) return null;
  // Classify locally, without recording messages, codes, details or stack traces.
  final text = '${error.stacktrace ?? ''}\n${error.message ?? ''}';
  for (final entry in const {
    'java.lang.SecurityException': 'security',
    'java.lang.IllegalStateException': 'illegal_state',
    'java.lang.IllegalArgumentException': 'illegal_argument',
  }.entries) {
    if (text.contains(entry.key)) return entry.value;
  }
  return null;
}

class VideoPlaybackPool {
  Future<void> _pending = Future.value();
  VideoPlaybackController? _active;

  /// Passive preloading must not evict an explicitly retained audio session.
  VideoPlaybackController? retained;
  Future<void> run(Future<void> Function() job) {
    final next = _pending.then((_) => job());
    _pending = next.catchError((Object _) {});
    return next;
  }

  Future<void> activate(VideoPlaybackController next) async {
    if (_active != next) await _active?._release(reason: 'pool_replaced');
    _active = next;
  }
}

class VideoPlaybackController extends ChangeNotifier {
  VideoPlaybackController({
    required this.pool,
    required this.reference,
    required this.open,
    VideoEngine Function(Uri)? engineFactory,
    VideoEngine Function(Uri)? engine,
    this.loop = false,
    this.previewLimit,
    this.repeatPreview = false,
    this.muted = true,
    this.rate = 1,
    this.resume = Duration.zero,
    this.durationHint,
    this.onPosition,
    this.focus,
    this.onPlaying,
    this.allowPictureInPicture = false,
    this.enginePreference = VideoEnginePreference.auto,
    this.mimeTypeHint,
    this.subtitleFormatsHint = const [],
    this.allowMpvFallback = true,
  }) : engineFactory = engineFactory ?? NativeVideoEngine.new,
       _engineFactory = engine ?? engineFactory;
  final VideoPlaybackPool pool;
  final AssetRef reference;
  final Future<VideoTransportHandle> Function(AssetRef, PluginCancellation)
  open;
  final VideoEngine Function(Uri) engineFactory;
  final VideoEngine Function(Uri)? _engineFactory;
  final bool loop;
  final bool allowPictureInPicture;
  final VideoEnginePreference enginePreference;
  final String? mimeTypeHint;
  final List<String> subtitleFormatsHint;
  final bool allowMpvFallback;
  VideoBackendKind _activeBackend = VideoBackendKind.nativeMedia3OrAvPlayer;
  bool _didFallbackToMpv = false;
  VideoBackendKind get activeBackend => _activeBackend;
  bool get didFallbackToMpv => _didFallbackToMpv;

  /// Opt-in silent, bounded, non-recording card preview. Formal playback is unchanged.
  final Duration? previewLimit;
  final bool repeatPreview;
  final Future<void> Function(Duration)? onPosition;
  final Future<bool> Function()? focus;
  final void Function(bool)? onPlaying;
  bool manualPlayback = false;
  bool muted, loading = false, _disposed = false;
  bool _wantPlay = false;
  bool _usable = false;
  bool _savePosition = false;
  bool _previewOnly = false;
  bool _offeredPreview = false;
  Future<void>? _previewRewind;
  bool _finishingPreview = false;
  bool _playAfterLoad = false;
  Future<void>? _loadingTask;
  String? _loadingVariant;
  int _commands = 0;
  int? _pendingPlayCommand;
  double rate;
  double volume = 1;
  Duration resume;
  int _seekRevision = 0;
  int _seeksInFlight = 0;

  /// Overlay timelines rebase across seeks, including short forward seeks.
  int get seekRevision => _seekRevision;
  bool get seeking => _seeksInFlight > 0;

  /// Source metadata is an optimization hint, never proof of decoded duration.
  final Duration? durationHint;
  String? variantId, lastGoodVariant;
  Object? _error;
  Object? get errorObject => _error;
  String? get error => _error is PluginExecutionException
      ? (_error as PluginExecutionException).message
      : _error as String?;
  set error(String? value) => _error = value;
  VideoEngine? engine;
  VideoTransportHandle? _transport;
  PluginCancellation? _token;
  Timer? _watch;
  int _generation = 0;
  int _readyGeneration = -1;
  final _trace = VideoPlaybackTrace('control');
  VideoPlayerValue? get value => engine?.value;
  bool get windowCompatible => firstFrameReady && !loop;

  /// The current host play intent, which can remain set while native buffers.
  bool get playbackRequested => _wantPlay;
  bool get videoSizeReady {
    final current = value;
    return !loading &&
        current != null &&
        current.isInitialized &&
        current.size.width > 0 &&
        current.size.height > 0;
  }

  /// Mount the native view once its size is ready. A platform surface must be
  /// mounted under the cover before Media3 can present its first frame.
  bool get firstFrameReady {
    final current = engine;
    return videoSizeReady &&
        (current is! NativeVideoEngine || current.hasPresentedFirstFrame);
  }

  /// An initialized bounded preview can lend its decoder while the first
  /// frame or the last native play command is still settling.
  bool get canLendPreparedPreview =>
      previewLimit != null &&
      !_disposed &&
      _usable &&
      _readyGeneration == _generation &&
      !seeking &&
      videoSizeReady &&
      error == null &&
      _transport is PreviewBufferTransport &&
      _transport?.isClosed == false &&
      identical(pool._active, this);

  /// Keeps the current preview frame and transport available for a route loan.
  /// The caller becomes responsible for releasing the offered controller.
  bool offerPreparedPreview() {
    if (_offeredPreview || !canLendPreparedPreview) return false;
    _offeredPreview = true;
    return true;
  }

  /// Takes the prepared engine once. The foreground route must verify that
  /// its freshly accepted asset and selected streams match. The destination's
  /// settings apply at the current frame, and buffering stays capped until play.
  Future<bool> adoptPreparedPreview(
    VideoPlaybackController source, {
    required bool Function() current,
  }) async {
    if (!identical(pool, source.pool) ||
        previewLimit != null ||
        reference.work.instanceId != source.reference.work.instanceId ||
        reference.work.id != source.reference.work.id ||
        reference.id != source.reference.id ||
        reference.quality != source.reference.quality ||
        engine != null ||
        loading ||
        !source.canLendPreparedPreview ||
        !current()) {
      return false;
    }
    final generation = _generation;
    // A loop already in progress can use the playback pool on a Range-less
    // stream. Wait outside that queue, then recheck the owner and session.
    if (source._previewRewind case final rewind?) await rewind;
    var adopted = false;
    await pool.run(() async {
      bool eligible() =>
          !_disposed &&
          generation == _generation &&
          engine == null &&
          current() &&
          source.canLendPreparedPreview;
      if (!eligible()) return;
      try {
        await source.pause();
        if (!eligible()) return;
        final prepared = source.engine!;
        await prepared.volume(muted || loop ? 0 : volume);
        await prepared.speed(rate);
        await prepared.looping(loop);
        if (!eligible()) return;
        source._watch?.cancel();
        source._watch = null;
        source._usable = false;
        prepared.removeListener(source._changed);
        engine = prepared;
        resume = prepared.value.position;
        _transport = source._transport;
        _token = source._token;
        source.engine = null;
        source._transport = null;
        source._token = null;
        pool._active = this;
        _usable = true;
        _previewOnly = true;
        _readyGeneration = _generation;
        lastGoodVariant = variantId;
        prepared.addListener(_changed);
        _watchTransport();
        adopted = true;
        _trace.mark('preview_adopted');
      } on Object {
        // The ordinary detail open remains available after a native failure.
        return;
      }
    });
    return adopted;
  }

  void _watchTransport() {
    _watch = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_transport?.isClosed == true) {
        error = _transport?.errorMessage ?? '播放权限或来源已变化，请重新打开';
        unawaited(stop(reason: VideoStopReason.transportClosed));
      }
    });
  }

  bool get showProgress =>
      error == null &&
      (loading ||
          playbackRequested && !completed && value?.isBuffering == true);

  bool get seekable => _transport?.seekable != false;
  int? get automaticMp4Height => _transport is PlaybackSession
      ? (_transport as PlaybackSession).automaticMp4Height
      : null;
  bool get completed {
    final current = value;
    return current != null &&
        (previewLimit != null || !loop) &&
        !current.isPlaying &&
        (current.isCompleted ||
            current.duration > Duration.zero &&
                current.position >= current.duration);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _changed() {
    final value = engine?.value;
    if (value?.hasError == true) {
      error = _transport?.errorMessage ?? '视频解码失败，请重试或选择其他可用版本';
      unawaited(stop(reason: VideoStopReason.engineError));
    }
    final previewEnded =
        previewLimit != null &&
        !_offeredPreview &&
        value != null &&
        !value.hasError &&
        _wantPlay &&
        !_finishingPreview &&
        _pendingPlayCommand == null &&
        (value.position >= previewLimit! ||
            value.isCompleted &&
                (value.isPlaying ||
                    repeatPreview && value.position > Duration.zero));
    if (previewEnded) {
      unawaited(_previewRewind = _finishPreview());
    } else if (value != null &&
        (previewLimit != null || !loop) &&
        _pendingPlayCommand == null &&
        (value.isCompleted ||
            (value.duration > Duration.zero &&
                value.position >= value.duration)) &&
        !value.isPlaying) {
      _wantPlay = false;
    }
    // Native not-playing events also occur while a play command starts or
    // buffers. Keep the granted focus until pause, completion, error or release.
    onPlaying?.call(_wantPlay && value?.hasError != true);
    _notify();
  }

  Future<void> _finishPreview() async {
    _finishingPreview = true;
    final current = engine;
    final generation = _generation;
    final command = _commands + 1;
    bool active() =>
        current == engine &&
        generation == _generation &&
        command == _commands &&
        !_disposed;
    try {
      await pause();
      if (current != null && active() && !_offeredPreview) {
        if (repeatPreview) {
          // Range-less bounded sessions cannot reuse the clip through a seek.
          if (!seekable) {
            await _load(variantId, play: true, restart: true);
            return;
          }
          await current.seek(Duration.zero);
          if (!active()) return;
          _wantPlay = true;
          await current.play();
          return;
        }
        final duration = current.value.duration;
        final end = duration > Duration.zero && duration < previewLimit!
            ? duration
            : previewLimit!;
        if (current.value.position > end) await current.seek(end);
      }
    } catch (error) {
      if (!active()) return;
      _error = error is PluginExecutionException
          ? error
          : const PluginExecutionException('短片预览播放失败，请重试', code: 'decode');
      try {
        await stop();
      } catch (_) {
        /* Preserve the playback failure. */
      }
    } finally {
      if (active()) {
        _finishingPreview = false;
        _notify();
      }
    }
  }

  /// Resolve and buffer the selected version without playing or taking focus.
  Future<void> prepare() {
    if (_disposed || _usable && _readyGeneration == _generation) {
      return Future.value();
    }
    return _loadingTask ?? _load(variantId, play: false);
  }

  Future<void> start() {
    if (_disposed) return Future.value();
    if (_loadingTask != null) {
      _playAfterLoad = true;
      return _loadingTask!;
    }
    if (completed) return _load(variantId, play: true, restart: true);
    if (_usable && _readyGeneration == _generation) {
      return value?.isPlaying == true ? Future.value() : toggle();
    }
    return _load(variantId, play: true);
  }

  Future<void> switchVersion(String id, {bool? play}) {
    if (_loadingTask != null && _loadingVariant == id) return _loadingTask!;
    if (id == variantId &&
        error == null &&
        _transport?.isClosed == false &&
        _usable &&
        _readyGeneration == _generation) {
      return Future.value();
    }
    return _load(id, play: play ?? (value?.isPlaying == true));
  }

  Future<void> _load(String? id, {required bool play, bool restart = false}) {
    if (_disposed) return Future.value();
    final trace = VideoPlaybackTrace('load');
    trace.mark('owner', count: _trace.id);
    final generation = ++_generation;
    _loadingVariant = id;
    _playAfterLoad = play;
    _token?.cancel();
    final task = pool.run(() async {
      trace.mark('queue_ready');
      if (_disposed || generation != _generation) return;
      if (pool.retained != null && pool.retained != this && !manualPlayback) {
        return;
      }
      await pool.activate(this);
      if (engine != null) resume = engine!.value.position;
      await _release(reason: 'load_replaced');
      trace.mark('released');
      if (_disposed || generation != _generation) return;
      if (restart) resume = Duration.zero;
      final token = _token = PluginCancellation();
      loading = true;
      error = null;
      variantId = id;
      _notify();
      var stage = 'open';
      Future<DashRecovery?> initializeTransport(
        Future<VideoTransportHandle> opening,
      ) async {
        stage = 'open';
        opening.then((session) {
          if (token.isCancelled) unawaited(session.close());
        }, onError: (Object _) {});
        _transport = await token.wait(opening);
        trace.mark(
          'transport_ready',
          request: _transport is PlaybackSession
              ? (_transport as PlaybackSession).diagnosticId
              : null,
        );
        token.check();
        // Until play is accepted, focus may still be denied or cancelled.
        // Keep every unplayed session bounded and eligible for release.
        _previewOnly = true;
        if (previewLimit != null && _transport is! PreviewBufferTransport) {
          throw const PluginExecutionException(
            '此传输不支持受控短片预览',
            code: 'unsupported',
          );
        }
        if (_transport case final PreviewBufferTransport transport) {
          transport.setPreloading(true);
        }
        final surface = _transport is VideoSurfaceTransport
            ? _transport as VideoSurfaceTransport
            : null;
        // Unknown DASH range still needs the conservative surface. Only a
        // confirmed HDR track is excluded from the bounded card preview.
        if (surface?.hasKnownHdr == true && previewLimit != null) {
          throw const PluginExecutionException(
            'HDR 视频请进入播放页观看',
            code: 'unsupported',
          );
        }
        _didFallbackToMpv = false;
        final router = DualVideoEngineRouter(mpvAvailable: allowMpvFallback);
        final preferredBackend = _engineFactory != null
            ? VideoBackendKind.nativeMedia3OrAvPlayer
            : router.selectBackend(
                VideoRoutingContext(
                  uri: _transport!.uri,
                  mimeType: automaticMp4Height != null
                      ? 'video/mp4'
                      : mimeTypeHint,
                  subtitleFormats: subtitleFormatsHint,
                  preference: enginePreference,
                ),
              );

        final transport = _transport;
        final blocked = previewLimit == null && transport is PlaybackSession
            ? transport.blockedDashStartup
            : null;
        Future<DashRecovery?> initEngine(VideoBackendKind backend) async {
          _activeBackend = backend;
          final mpvVideoUri =
              backend == VideoBackendKind.trimmedMpv &&
                  transport is PlaybackSession &&
                  transport.dashVideoUri != null
              ? transport.dashVideoUri!
              : _transport!.uri;
          final mpvAudioUri =
              backend == VideoBackendKind.trimmedMpv &&
                  transport is PlaybackSession &&
                  transport.dashVideoUri != null
              ? transport.dashAudioUri
              : null;
          final created = engine = _engineFactory != null
              ? _engineFactory(_transport!.uri)
              : backend == VideoBackendKind.trimmedMpv
              ? MpvVideoEngine(mpvVideoUri, externalAudioUri: mpvAudioUri)
              : NativeVideoEngine(
                  _transport!.uri,
                  useHdrSurface: surface?.useHdrSurface ?? false,
                  diagnostics: trace,
                  allowPictureInPicture: allowPictureInPicture,
                );
          if (created case final VideoEngineStartup startup
              when previewLimit == null &&
                  resume > Duration.zero &&
                  seekable &&
                  durationHint != null &&
                  resume + const Duration(seconds: 1) < durationHint!) {
            startup.setInitialPosition(resume);
          }
          stage = 'initialize';
          final initializing = created.initialize().timeout(
            const Duration(seconds: 45),
          );
          if (blocked == null) {
            await token.wait(initializing);
          } else {
            // A local 502 would otherwise make each backend retry the same
            // rejected URLs. Stop before decoder fallback, keeping resume.
            final recover = await token.wait(
              Future.any<DashRecovery?>([
                initializing.then<DashRecovery?>((_) => null),
                blocked,
              ]),
            );
            if (recover != null) return recover;
          }
          trace.mark('initialized');
          stage = 'configure';
          token.check();
          final size = engine!.value.size;
          if (size.width <= 0 || size.height <= 0) {
            throw const PluginExecutionException(
              '没有可解码的视频画面，请重试或选择其他版本',
              code: 'decode',
            );
          }
          return null;
        }

        try {
          return await initEngine(preferredBackend);
        } catch (primaryError, primaryStack) {
          final noPicture =
              primaryError is PluginExecutionException &&
              primaryError.code == 'decode';
          final canFallback =
              _engineFactory == null &&
              allowMpvFallback &&
              previewLimit == null &&
              preferredBackend == VideoBackendKind.nativeMedia3OrAvPlayer &&
              enginePreference != VideoEnginePreference.forceNative &&
              !token.isCancelled &&
              (primaryError is PlatformException || noPicture);
          if (!canFallback) rethrow;
          final failed = engine;
          engine = null;
          if (failed != null) {
            try {
              await failed.release();
            } catch (_) {}
          }
          // Stop or a newer selection can arrive while native disposal awaits.
          token.check();
          _didFallbackToMpv = true;
          trace.mark('fallback_to_mpv');
          try {
            return await initEngine(VideoBackendKind.trimmedMpv);
          } catch (fallbackError) {
            // A missing fallback backend must not hide either kind of native
            // decode failure. Once media open starts its own error wins.
            final fallback = engine;
            if (stage == 'initialize' &&
                fallback is MpvVideoEngine &&
                !fallback.openingAttempted &&
                !token.isCancelled &&
                _transport?.errorMessage == null &&
                fallbackError is! PluginExecutionException &&
                fallbackError is! TimeoutException &&
                (noPicture ||
                    (primaryError is PlatformException &&
                        _isDecoderInitializationError(primaryError)))) {
              Error.throwWithStackTrace(primaryError, primaryStack);
            }
            rethrow;
          }
        }
      }

      try {
        final recover = await initializeTransport(
          open(
            AssetRef(
              reference.work,
              reference.id,
              quality: reference.quality,
              variantId: id,
            ),
            token,
          ),
        );
        if (recover != null) {
          trace.mark('dash_redirect_recovery');
          await _release(reason: 'dash_redirects_exhausted');
          token.check();
          await initializeTransport(recover());
        }
        await engine!.volume(
          previewLimit != null || muted || loop ? 0 : volume,
        );
        await engine!.speed(previewLimit == null ? rate : 1);
        await engine!.looping(previewLimit == null && loop);
        if (previewLimit == null && resume > Duration.zero && seekable) {
          trace.mark('resume_seek');
          final end = engine!.value.duration;
          await engine!.seek(resume < end ? resume : Duration.zero);
        }
        token.check();
        lastGoodVariant = id;
        trace.mark('configured');
        _usable = true;
        _readyGeneration = generation;
        engine!.addListener(_changed);
        loading = false;
        _watchTransport();
        stage = 'start';
        if (_playAfterLoad) await toggle();
        trace.mark('ready');
      } catch (e) {
        trace.mark(
          'failed',
          kind: _failureKind(e),
          cause: _failureCause(e),
          stage: stage,
          count: token.isCancelled ? 1 : 0,
        );
        if (!token.isCancelled) {
          _error = e is PluginExecutionException
              ? e
              : stage == 'initialize' &&
                    e is PlatformException &&
                    _transport?.errorMessage == null &&
                    _isDecoderInitializationError(e)
              ? const PluginExecutionException(
                  '没有可解码的视频画面，请重试或选择其他版本',
                  code: 'decode',
                )
              : _transport?.errorMessage ?? '视频加载失败，请重试';
        }
        await _release(reason: 'load_failed');
      } finally {
        trace.mark('finished');
        loading = false;
        _notify();
      }
    });
    _loadingTask = task;
    void completed() {
      if (identical(_loadingTask, task)) _loadingTask = null;
    }

    unawaited(
      task.then((_) => completed(), onError: (Object _) => completed()),
    );
    return task;
  }

  Future<void> toggle() async {
    final current = engine;
    if (current == null ||
        loading ||
        _disposed ||
        _pendingPlayCommand != null) {
      return;
    }
    final command = ++_commands;
    if (current.value.isPlaying) {
      await pause();
      return;
    }
    _wantPlay = true;
    _pendingPlayCommand = command;
    var stage = 'focus';
    try {
      _trace.mark('focus_begin', request: command);
      if (focus != null && !await (_token?.wait(focus!()) ?? focus!())) {
        _trace.mark('focus_denied', request: command);
        if (command != _commands) return;
        _wantPlay = false;
        onPlaying?.call(false);
        error = '当前无法获得音频焦点，请稍后播放';
        _notify();
        return;
      }
      _trace.mark('focus_granted', request: command);
      if (current != engine || _disposed || command != _commands) return;
      if ((previewLimit != null || !loop) &&
          (current.value.isCompleted ||
              current.value.duration > Duration.zero &&
                  current.value.position >= current.value.duration)) {
        stage = 'seek_restart';
        await current.seek(Duration.zero);
        if (current != engine || _disposed || command != _commands) return;
      }
      stage = 'play';
      _trace.mark('play_begin', request: command);
      await current.play();
      _trace.mark('play_accepted', request: command);
      if (current == engine && command == _commands) {
        if (previewLimit == null) {
          _previewOnly = false;
          if (_transport case final PreviewBufferTransport transport) {
            transport.setPreloading(false);
          }
          _savePosition = true;
        }
      }
    } catch (e) {
      _trace.mark(
        'command_failed',
        request: command,
        stage: stage,
        kind: _failureKind(e),
        cause: _failureCause(e),
      );
      if (current == engine && command == _commands) {
        _wantPlay = false;
        onPlaying?.call(false);
        try {
          await current.pause();
        } catch (_) {
          // Cleanup must not replace the original playback command failure.
        }
      }
      rethrow;
    } finally {
      if (_pendingPlayCommand == command) _pendingPlayCommand = null;
    }
    if (current == engine && !_disposed && command == _commands) _changed();
  }

  Future<void> pause({
    VideoStopReason reason = VideoStopReason.requested,
  }) async {
    _trace.mark('pause', kind: reason.name, count: _generation);
    ++_commands;
    _pendingPlayCommand = null;
    _wantPlay = false;
    _playAfterLoad = false;
    if (loading || _previewOnly && previewLimit == null) {
      await stop(reason: reason);
      return;
    }
    await engine?.pause();
    onPlaying?.call(false);
    _notify();
  }

  Future<void> seek(Duration position) async {
    final current = engine;
    final generation = _generation;
    if (!_disposed &&
        !loading &&
        _usable &&
        error == null &&
        _transport?.isClosed == false &&
        seekable &&
        current != null &&
        current.value.isInitialized &&
        current.value.duration > Duration.zero) {
      if (previewLimit != null) {
        ++_commands;
        _finishingPreview = false;
      }
      if (_previewOnly && previewLimit == null) {
        if (_transport case final PreviewBufferTransport transport) {
          transport.setPreloading(true);
        }
      }
      final duration = current.value.duration;
      final end = previewLimit != null && previewLimit! < duration
          ? previewLimit!
          : duration;
      final target = position < Duration.zero
          ? Duration.zero
          : position > end
          ? end
          : position;
      _seekRevision++;
      _seeksInFlight++;
      _notify();
      try {
        await current.seek(target);
        if (!_disposed && current == engine && generation == _generation) {
          _savePosition = previewLimit == null;
        }
      } finally {
        _seeksInFlight--;
        _notify();
      }
    }
  }

  Future<void> setSpeed(double value) async {
    if (previewLimit != null) return;
    rate = value;
    await engine?.speed(value);
    _notify();
  }

  Future<void> setMuted(bool value) async {
    if (previewLimit != null) return;
    muted = value;
    if (!value && volume == 0) volume = 1;
    await engine?.volume(value || loop ? 0 : volume);
    _notify();
  }

  /// Per-player gain, independent of the system media volume and defaults.
  Future<void> setVolume(double value) async {
    if (!value.isFinite || previewLimit != null) return;
    volume = value.clamp(0, 1);
    muted = volume == 0;
    await engine?.volume(muted || loop ? 0 : volume);
    _notify();
  }

  Future<void> _release({required String reason}) async {
    _trace.mark('release', kind: reason, count: _generation);
    ++_commands;
    _pendingPlayCommand = null;
    _wantPlay = false;
    _previewOnly = false;
    _finishingPreview = false;
    _watch?.cancel();
    _watch = null;
    final old = engine, transport = _transport;
    engine = null;
    _transport = null;
    if (old != null) {
      final usable = _usable;
      final savePosition = _savePosition;
      _usable = false;
      _savePosition = false;
      if (usable) resume = old.value.position;
      old.removeListener(_changed);
      try {
        try {
          await old.pause();
        } finally {
          await old.release();
        }
      } finally {
        await transport?.close();
        onPlaying?.call(false);
      }
      if (usable && savePosition) {
        try {
          await onPosition?.call(resume);
        } catch (_) {
          error = '播放进度保存失败，请检查设备存储';
        }
      }
    } else {
      await transport?.close();
    }
    _notify();
  }

  Future<void> stop({VideoStopReason reason = VideoStopReason.requested}) {
    _trace.mark('stop', kind: reason.name, count: _generation);
    _playAfterLoad = false;
    ++_commands;
    ++_generation;
    // Old completion must not absorb a new preview or play command. The pool
    // still serializes its cancellation and release before the next load.
    _loadingTask = null;
    _token?.cancel();
    return pool.run(() => _release(reason: 'stopped'));
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop(reason: VideoStopReason.disposed));
    super.dispose();
  }
}
