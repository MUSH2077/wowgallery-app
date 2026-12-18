import 'package:source_plugin_sdk/source_plugin_sdk.dart';

class VideoSaveDurationException implements Exception {
  const VideoSaveDurationException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveDurationException($code)';
}

/// Temporal consistency observations only. This does not establish source
/// permission, nonpreview content, complete samples or absence of encryption.
class VideoSaveDurationMatch {
  const VideoSaveDurationMatch._(
    this.asset,
    this.playback,
    this.presentationTicks,
    this.presentationTimescale,
  );
  final SourceMediaDurationObservation asset, playback;
  final int presentationTicks, presentationTimescale;
  bool get coarseAssetObservation =>
      asset.unit == SourceMediaDurationUnit.seconds;
}

/// Validates the independent source observations against the sample timeline.
/// The open-ended audio case also ties the millisecond boundary to the
/// validated container declarations. The observations retain their raw values.
class VideoSaveDurationPolicy {
  static VideoSaveDurationMatch match({
    required SourceMediaDurationObservation? asset,
    required SourceMediaDurationObservation? playback,
    required Duration selectedDuration,
    required Iterable<({int ticks, int scale})> presentations,
    Map<({int ticks, int scale}), int> openEndedDurationMilliseconds = const {},
  }) {
    if (asset == null || playback == null) {
      throw const VideoSaveDurationException('duration_unknown');
    }
    if (asset.source != SourceMediaDurationSource.selectedAsset ||
        playback.source != SourceMediaDurationSource.playbackResponse ||
        playback.unit != SourceMediaDurationUnit.milliseconds) {
      throw const VideoSaveDurationException('duration_unsupported');
    }
    if (BigInt.from(selectedDuration.inMicroseconds) !=
        BigInt.from(playback.value) * BigInt.from(1000)) {
      throw const VideoSaveDurationException('duration_changed');
    }
    ({int ticks, int scale})? longest;
    var count = 0;
    for (final value in presentations) {
      if (++count > 2 ||
          value.ticks < 1 ||
          value.ticks > 9007199254740991 ||
          value.scale < 1 ||
          value.scale > 4294967295) {
        throw const VideoSaveDurationException('duration_unsupported');
      }
      if (longest == null ||
          BigInt.from(value.ticks) * BigInt.from(longest.scale) >
              BigInt.from(longest.ticks) * BigInt.from(value.scale)) {
        longest = value;
      }
    }
    if (longest == null) {
      throw const VideoSaveDurationException('duration_unknown');
    }
    final milliseconds = BigInt.from(longest.ticks) * BigInt.from(1000);
    final scale = BigInt.from(longest.scale);
    final directoryValue = asset.unit == SourceMediaDurationUnit.milliseconds
        ? playback.value
        : playback.value ~/ 1000;
    final exact =
        milliseconds == BigInt.from(playback.value) * scale &&
        asset.value == directoryValue;
    // The open-ended track supplies a second millisecond boundary from its
    // container. The exact sample end must fall between the two observations.
    final roundedOpenEnded =
        asset.unit == SourceMediaDurationUnit.seconds &&
        openEndedDurationMilliseconds[longest] == playback.value + 1 &&
        milliseconds ~/ scale == BigInt.from(playback.value) &&
        milliseconds.remainder(scale) != BigInt.zero &&
        (BigInt.from(longest.ticks) + scale - BigInt.one) ~/ scale ==
            BigInt.from(asset.value);
    if (!exact && !roundedOpenEnded) {
      throw const VideoSaveDurationException('duration_changed');
    }
    return VideoSaveDurationMatch._(
      asset,
      playback,
      longest.ticks,
      longest.scale,
    );
  }
}
