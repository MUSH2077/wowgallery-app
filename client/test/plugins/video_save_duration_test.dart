import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/video_save_duration.dart';

SourceMediaDurationObservation observation(
  int value, {
  bool asset = false,
  bool seconds = false,
}) => SourceMediaDurationObservation.fromJson({
  'value': value,
  'unit': seconds ? 'seconds' : 'milliseconds',
  'source': asset ? 'selectedAsset' : 'playbackResponse',
  'quantization': 'wholeUnitUnknownRounding',
});

void main() {
  const openEndedAudio = (ticks: 6324214, scale: 44100);
  for (final (directory, playback, movie, accepted) in [
    (144, 143406, 143407, true),
    (144, 143406, null, false),
    (144, 143406, 143406, false),
    (144, 143405, 143407, false),
    (144, 143407, 143407, false),
    (145, 143406, 143407, false),
    (143, 143406, 143407, false),
  ]) {
    test(
      'fractional audio end with source statements $directory/$playback/$movie',
      () {
        VideoSaveDurationMatch match() => VideoSaveDurationPolicy.match(
          asset: observation(directory, asset: true, seconds: true),
          playback: observation(playback),
          selectedDuration: Duration(milliseconds: playback),
          presentations: [(ticks: 143405, scale: 1000), openEndedAudio],
          openEndedDurationMilliseconds: {
            if (movie != null) openEndedAudio: movie,
          },
        );

        if (accepted) {
          final result = match();
          expect(result.presentationTicks, openEndedAudio.ticks);
          expect(result.presentationTimescale, openEndedAudio.scale);
        } else {
          expect(match, throwsA(isA<VideoSaveDurationException>()));
        }
      },
    );
  }
  test(
    'large rational cross products do not overflow or truncate presentation ordering',
    () {
      const milliseconds = 9007199254740000;
      final result = VideoSaveDurationPolicy.match(
        asset: observation(milliseconds ~/ 1000, asset: true, seconds: true),
        playback: observation(milliseconds),
        selectedDuration: const Duration(milliseconds: milliseconds),
        presentations: [
          (ticks: milliseconds, scale: 1000),
          (ticks: milliseconds, scale: 4294967295),
        ],
      );
      expect(result.presentationTimescale, 1000);
    },
  );
  for (final values in [
    [
      (ticks: 32000, scale: 1000),
      (ticks: 32000, scale: 1000),
      (ticks: 32000, scale: 1000),
    ],
    [(ticks: 9007199254740992, scale: 1000)],
    [(ticks: 32000, scale: 4294967296)],
  ]) {
    test(
      'unsupported track cardinality or integer domain cannot supply duration proof: $values',
      () {
        expect(
          () => VideoSaveDurationPolicy.match(
            asset: observation(32, asset: true, seconds: true),
            playback: observation(32000),
            selectedDuration: const Duration(seconds: 32),
            presentations: values,
          ),
          throwsA(isA<VideoSaveDurationException>()),
        );
      },
    );
  }
  test(
    'independent duration statements must agree with the longest complete presentation',
    () {
      final result = VideoSaveDurationPolicy.match(
        asset: observation(32, asset: true, seconds: true),
        playback: observation(32000),
        selectedDuration: const Duration(seconds: 32),
        presentations: [
          (ticks: 512000, scale: 16000),
          (ticks: 31 * 48000, scale: 48000),
        ],
      );
      expect(result.presentationTicks, 512000);
      expect(result.presentationTimescale, 16000);
      expect(result.coarseAssetObservation, isTrue);
    },
  );
  test(
    'the coarse directory check is one exact seconds bucket, not a general clock tolerance',
    () {
      final result = VideoSaveDurationPolicy.match(
        asset: observation(32, asset: true, seconds: true),
        playback: observation(32999),
        selectedDuration: const Duration(milliseconds: 32999),
        presentations: [(ticks: 32999, scale: 1000)],
      );
      expect(result.coarseAssetObservation, isTrue);
      expect(result.asset.value, 32);
      expect(result.playback.value, 32999);
    },
  );
  test(
    'millisecond asset disagreements remain unknown for complete-saving purposes',
    () {
      expect(
        () => VideoSaveDurationPolicy.match(
          asset: observation(1401511, asset: true),
          playback: observation(1401651),
          selectedDuration: const Duration(milliseconds: 1401651),
          presentations: [(ticks: 1401651, scale: 1000)],
        ),
        throwsA(isA<VideoSaveDurationException>()),
      );
    },
  );
  for (final mutation in [
    'asset-missing',
    'playback-missing',
    'wrong-provenance',
    'coarse-playback',
    'directory-bucket',
    'playback-short',
    'playback-long',
    'selection',
    'empty',
    'zero-scale',
    'zero-duration',
  ]) {
    test('duration $mutation cannot establish temporal consistency', () {
      expect(
        () => VideoSaveDurationPolicy.match(
          asset: mutation == 'asset-missing'
              ? null
              : observation(
                  mutation == 'directory-bucket' ? 31 : 32,
                  asset: mutation != 'wrong-provenance',
                  seconds: true,
                ),
          playback: mutation == 'playback-missing'
              ? null
              : observation(
                  mutation == 'playback-short'
                      ? 31999
                      : mutation == 'playback-long'
                      ? 32001
                      : 32000,
                  seconds: mutation == 'coarse-playback',
                ),
          selectedDuration: Duration(
            milliseconds: mutation == 'selection' ? 31999 : 32000,
          ),
          presentations: mutation == 'empty'
              ? []
              : [
                  (
                    ticks: mutation == 'zero-duration' ? 0 : 32000,
                    scale: mutation == 'zero-scale' ? 0 : 1000,
                  ),
                ],
        ),
        throwsA(isA<VideoSaveDurationException>()),
      );
    });
  }
  test('an equal millisecond directory observation remains exact', () {
    final result = VideoSaveDurationPolicy.match(
      asset: observation(32000, asset: true),
      playback: observation(32000),
      selectedDuration: const Duration(seconds: 32),
      presentations: [(ticks: 1536000, scale: 48000)],
    );
    expect(result.coarseAssetObservation, isFalse);
  });
  test(
    'presentation comparison uses exact rational products without truncation',
    () {
      expect(
        () => VideoSaveDurationPolicy.match(
          asset: observation(32, asset: true, seconds: true),
          playback: observation(32000),
          selectedDuration: const Duration(seconds: 32),
          presentations: [(ticks: 512001, scale: 16000)],
        ),
        throwsA(isA<VideoSaveDurationException>()),
      );
    },
  );
}
