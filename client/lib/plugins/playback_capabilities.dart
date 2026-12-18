import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'source_operation_policy.dart';
import 'source_media_policy.dart';

/// Optional controls bind to declared operations, not to their spelling.
/// This is presentation metadata; the registry still authorizes every call.
enum VideoFeature { formats, save, danmaku, subtitles, segments, episodes }

class PlaybackCapabilities {
  const PlaybackCapabilities(this.description);
  final SourceDescription? description;

  bool get supported => description?.playback.supported == true;

  String? operation(VideoFeature feature) {
    final d = description;
    if (d == null || (!supported && feature != VideoFeature.episodes)) {
      return null;
    }
    if (feature == VideoFeature.save &&
        !SourceMediaPolicy(d).allows('video', SourceMediaUse.download)) {
      return null;
    }
    final playback = d.playback;
    final name = switch (feature) {
      VideoFeature.formats => playback.formatsOperation,
      VideoFeature.save => playback.prepareSaveOperation,
      VideoFeature.danmaku => playback.danmakuOperation,
      VideoFeature.subtitles => playback.subtitlesOperation,
      VideoFeature.segments => playback.communitySegmentsOperation,
      VideoFeature.episodes => playback.episodeDirectoryOperation,
    };
    if (name == null || !d.capabilities.supports(name)) return null;
    // Track and directory reads may start automatically. An alias must not
    // dispatch an authentication, upload, or declared mutation.
    if (feature != VideoFeature.save && requiresIsolatedExecution(d, name)) {
      return null;
    }
    return name;
  }

  bool has(VideoFeature feature) => operation(feature) != null;

  // Only offer the save workflow when it can load the work again and
  // inspect a freshly selected format. This does not grant file access.
  bool get offersSave =>
      has(VideoFeature.formats) &&
      has(VideoFeature.save) &&
      description!.capabilities.supports('getWork');

  String? forAsset(VideoFeature feature, Map<String, dynamic> asset) {
    if (feature == VideoFeature.danmaku && asset['danmaku'] != true) {
      return null;
    }
    if (feature == VideoFeature.segments &&
        asset['communitySegments'] != true) {
      return null;
    }
    return operation(feature);
  }
}
