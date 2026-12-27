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
