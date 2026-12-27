import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';
import 'package:wowgallery/features/playback/engine/dual_video_engine_router.dart';
import 'package:wowgallery/features/playback/engine/mpv_video_engine.dart';
import 'package:wowgallery/plugins/video_playback.dart';

typedef VideoEngineFactory =
    VideoEngine Function(Uri uri, VideoBackendKind backend);

/// Manages active [VideoEngine] lifecycle with seamless fallback to trimmed
/// `libmpv` if the primary native engine fails to initialize or decode (T-14).
class DualEnginePlaybackSession extends ChangeNotifier {
  DualEnginePlaybackSession({required this.router, required this.factory});

  final DualVideoEngineRouter router;
  final VideoEngineFactory factory;

  VideoEngine? _engine;
  VideoBackendKind? _activeBackend;
  bool _didFallback = false;
  Duration _lastPosition = Duration.zero;
  Object? _lastError;

  VideoEngine? get engine => _engine;
  VideoBackendKind? get activeBackend => _activeBackend;
  bool get didFallback => _didFallback;
  Duration get lastPosition => _lastPosition;
  Object? get lastError => _lastError;

  Widget? get view => _engine?.view;
  VideoPlayerValue? get value => _engine?.value;

  Future<VideoBackendKind> open(
    VideoRoutingContext ctx, {
    Duration initialPosition = Duration.zero,
  }) async {
    await release();
    _lastPosition = initialPosition;
    _didFallback = false;
    _lastError = null;

    final primary = router.selectBackend(ctx);
    try {
      await _startEngine(ctx.uri, primary, initialPosition);
      return primary;
    } catch (error) {
      _lastError = error;
      if (primary == VideoBackendKind.nativeMedia3OrAvPlayer &&
          router.mpvAvailable &&
          ctx.preference != VideoEnginePreference.forceNative) {
        _didFallback = true;
        await _releaseEngineOnly();
        await _startEngine(ctx.uri, VideoBackendKind.trimmedMpv, _lastPosition);
        return VideoBackendKind.trimmedMpv;
      }
      rethrow;
    }
  }

  /// Switches backend mid-playback while preserving the current timestamp.
  Future<void> switchBackend(Uri uri, VideoBackendKind target) async {
    final pos = _engine?.value.position ?? _lastPosition;
    _lastPosition = pos;
    await _releaseEngineOnly();
    await _startEngine(uri, target, pos);
  }

  Future<void> _startEngine(
    Uri uri,
    VideoBackendKind backend,
    Duration position,
  ) async {
    final instance = factory(uri, backend);
    if (instance is VideoEngineStartup && position > Duration.zero) {
      (instance as VideoEngineStartup).setInitialPosition(position);
    }
    _engine = instance;
    _activeBackend = backend;
    try {
      await instance.initialize();
      if (position > Duration.zero) {
        await instance.seek(position);
      }
      notifyListeners();
    } catch (_) {
      await _releaseEngineOnly();
      rethrow;
    }
  }

  Future<void> _releaseEngineOnly() async {
    final current = _engine;
    _engine = null;
    if (current != null) {
      await current.release();
    }
  }

  Future<void> release() async {
    await _releaseEngineOnly();
    _activeBackend = null;
    notifyListeners();
  }

  @override
  void dispose() {
    release();
    super.dispose();
  }
}

/// Factory connecting [DualVideoEngineRouter] to concrete platform engines.
VideoEngine createDualVideoEngine(Uri uri, VideoBackendKind backend) {
  return switch (backend) {
    VideoBackendKind.nativeMedia3OrAvPlayer => NativeVideoEngine(uri),
    VideoBackendKind.trimmedMpv => MpvVideoEngine(uri),
  };
}
