import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Dimensions refer to the displayed video, never the poster or device.
enum VideoOrientation { unknown, portrait, square, landscape }

VideoOrientation videoOrientation(Map<String, dynamic> asset) {
  final w = asset['width'], h = asset['height'];
  if (w is! num ||
      h is! num ||
      !w.isFinite ||
      !h.isFinite ||
      w <= 0 ||
      h <= 0 ||
      w > 32768 ||
      h > 32768 ||
      w != w.truncate() ||
      h != h.truncate() ||
      (asset['rotate'] != null && asset['rotate'] != 0)) {
    return VideoOrientation.unknown;
  }
  return h > w
      ? VideoOrientation.portrait
      : w > h
      ? VideoOrientation.landscape
      : VideoOrientation.square;
}

bool videoFeedCandidate(SourceWork work, {required bool portraitOnly}) {
  if (work.type != 'video' || work.assets.isEmpty) return false;
  final media = SourceMediaItem.fromJson(work.assets.first);
  return media.kind == SourceMediaKind.video &&
      !media.loop &&
      (media.playbackUnavailableReason ?? '').isEmpty &&
      (!portraitOnly ||
          videoOrientation(media.data) == VideoOrientation.portrait);
}
