import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import '../../../plugins/video_playback.dart';

enum VideoBackendKind { nativeMedia3OrAvPlayer, trimmedMpv }

enum VideoEnginePreference { auto, forceNative, forceMpv }

class VideoRoutingContext {
  const VideoRoutingContext({
    required this.uri,
    this.mimeType,
    this.subtitleFormats = const [],
    this.preference = VideoEnginePreference.auto,
  });

  final Uri uri;
  final String? mimeType;
  final List<String> subtitleFormats;
  final VideoEnginePreference preference;

  bool get hasStyledSubtitles => subtitleFormats.any((f) {
    final lower = f.toLowerCase();
    return lower == 'ass' || lower == 'ssa' || lower == 'pgs';
  });

  String get normalizedExtension {
    final path = uri.path.toLowerCase();
    final dot = path.lastIndexOf('.');
    return dot < 0 ? '' : path.substring(dot + 1);
  }
}

typedef VideoEngineFactory = VideoEngine Function(Uri uri, VideoBackendKind backend);

/// Intelligent dual-engine video router: defaults to Media3/AVPlayer fast path
/// for standard MP4/HLS/DASH and falls back to trimmed libmpv for MKV/FLV/ASS
/// or runtime decode failures while preserving playback position (T-14).
class DualVideoEngineRouter {
  const DualVideoEngineRouter({this.mpvAvailable = true});

  final bool mpvAvailable;

  static const Set<String> _mpvPreferredExtensions = {
    'mkv',
    'flv',
    'avi',
    'rmvb',
    'ts',
    'm2ts',
  };

  static const Set<String> _mpvPreferredMimeTypes = {
    'video/x-matroska',
    'video/x-flv',
    'video/x-msvideo',
  };

  VideoBackendKind selectBackend(VideoRoutingContext ctx) {
    if (!mpvAvailable) return VideoBackendKind.nativeMedia3OrAvPlayer;
    if (ctx.preference == VideoEnginePreference.forceNative) {
      return VideoBackendKind.nativeMedia3OrAvPlayer;
    }
    if (ctx.preference == VideoEnginePreference.forceMpv) {
      return VideoBackendKind.trimmedMpv;
    }
    if (ctx.hasStyledSubtitles) return VideoBackendKind.trimmedMpv;
    if (_mpvPreferredExtensions.contains(ctx.normalizedExtension)) {
      return VideoBackendKind.trimmedMpv;
    }
    final mime = ctx.mimeType?.toLowerCase();
    if (mime != null && _mpvPreferredMimeTypes.contains(mime)) {
      return VideoBackendKind.trimmedMpv;
    }
    return VideoBackendKind.nativeMedia3OrAvPlayer;
  }
}

/// Manages active [VideoEngine] lifecycle with seamless fallback to trimmed
/// `libmpv` if the primary native engine fails to initialize or decode (T-14).
class DualEnginePlaybackSession extends ChangeNotifier {
  DualEnginePlaybackSession({
    required this.router,
    required this.factory,
  });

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
        await _startEngine(
          ctx.uri,
          VideoBackendKind.trimmedMpv,
          _lastPosition,
        );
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
