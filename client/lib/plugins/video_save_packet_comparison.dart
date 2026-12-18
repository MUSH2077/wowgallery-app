import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'video_save_packet_evidence.dart';
import 'video_save_packet_report.dart';
import 'video_save_matroska.dart';

/// Raw block/default-duration declarations from a whole-file sample walk. This
/// is timing context only; it neither seals a file nor associates packet bytes.
class VideoSaveMatroskaPacketTiming {
  VideoSaveMatroskaPacketTiming._(this.sample, this.track);
  factory VideoSaveMatroskaPacketTiming.fromSample(
    VideoSaveMatroskaSample sample,
    VideoSaveMatroskaTrack track,
  ) {
    if (sample.trackNumber != track.number ||
        sample.timestampScaleNanoseconds != 1000000 ||
        (sample.discardPaddingNanoseconds ?? BigInt.zero) != BigInt.zero ||
        (track.trackFields['CodecDelay'] ?? 0) != 0 ||
        (track.trackFields['SeekPreRoll'] ?? 0) != 0) {
      throw const VideoSavePacketException('packet_timing_context');
    }
    return VideoSaveMatroskaPacketTiming._(sample, track);
  }
  final VideoSaveMatroskaSample sample;
  final VideoSaveMatroskaTrack track;
}

/// Packet identity and clock comparison only. The caller must independently
/// bind both producers to sealed owned files, consume their complete EOF, and
/// validate container/configuration, duration, permission and publication.
class VideoSavePacketComparisonEvidence {
  const VideoSavePacketComparisonEvidence._(
    this.input,
    this.output,
    this.unknownOutputDts,
    this.matroskaPresentationEndMilliseconds,
  );
  final VideoSavePacketEvidence input, output;
  // Matroska stores presentation times and decode order, rather than an
  // independent video DTS field. An absent demuxer DTS is not invented here.
  final int unknownOutputDts;

  /// Present only when every MKV packet used raw block/default timing. The
  /// fixed writer takes max(rescaled PTS + rescaled original packet duration),
  /// before a demuxer floors an omitted block's DefaultDuration.
  final int? matroskaPresentationEndMilliseconds;
}

/// Constant-memory stream-copy comparison, with no inferred timestamp offset.
/// MP4 clocks must be rationally equal. Matroska PTS uses exact nearest,
/// ties-away-from-zero millisecond conversion. Complete-copy callers supply raw
/// block timing as well: omitted durations bind the source's nanosecond floor
/// to DefaultDuration and the demuxer's millisecond floor. FLAC without either
/// duration field uses the source frame's exact millisecond floor. Legacy context-free
/// calls retain the earlier nearest-only comparison and produce no writer-end
/// evidence. See docs/video_save_packet_clocks.md.
class VideoSavePacketComparison {
  VideoSavePacketComparison({
    required this.expectedPackets,
    required this.inputStreamIndex,
    required this.outputStreamIndex,
    required this.inputTimeBaseNumerator,
    required this.inputTimeBaseDenominator,
    required this.outputTimeBaseNumerator,
    required this.outputTimeBaseDenominator,
    required this.container,
    required this.kind,
    required this.checkCurrent,
  }) {
    if (expectedPackets < 1 ||
        expectedPackets > 1048575 ||
        inputStreamIndex < 0 ||
        inputStreamIndex > 1024 ||
        outputStreamIndex < 0 ||
        outputStreamIndex > 1024 ||
        ![
          inputTimeBaseNumerator,
          inputTimeBaseDenominator,
          outputTimeBaseNumerator,
          outputTimeBaseDenominator,
        ].every((value) => value >= 1 && value <= 2147483647) ||
        !{'mp4', 'mkv'}.contains(container) ||
        !{SourceMediaKind.video, SourceMediaKind.audio}.contains(kind) ||
        container == 'mkv' &&
            (outputTimeBaseNumerator != 1 ||
                outputTimeBaseDenominator != 1000)) {
      throw const VideoSavePacketException('comparison_parameters');
    }
    _input = VideoSavePacketAccumulator(
      expectedPackets: expectedPackets,
      streamIndex: inputStreamIndex,
      checkCurrent: checkCurrent,
    );
    _output = VideoSavePacketAccumulator(
      expectedPackets: expectedPackets,
      streamIndex: outputStreamIndex,
      checkCurrent: checkCurrent,
    );
  }

  final int expectedPackets, inputStreamIndex, outputStreamIndex;
  final int inputTimeBaseNumerator, inputTimeBaseDenominator;
  final int outputTimeBaseNumerator, outputTimeBaseDenominator;
  final String container;
  final SourceMediaKind kind;
  final void Function() checkCurrent;
  late final VideoSavePacketAccumulator _input, _output;
  int _count = 0, _unknownOutputDts = 0;
  bool _closed = false;
  bool? _rawMatroskaTiming;
  BigInt _matroskaEnd = BigInt.zero;

  void _check() {
    if (_closed) throw const VideoSavePacketException('closed');
    try {
      checkCurrent();
    } catch (_) {
      _closed = true;
      rethrow;
    }
  }

  Never _fail(String code) {
    _closed = true;
    throw VideoSavePacketException(code);
  }

  void _clock(int? input, int? output) {
    if (input == null || output == null) _fail('packet_clock_unknown');
    // BigInt avoids overflowing signed 64-bit products even though each
    // original field is individually within the SDK's exact integer bounds.
    final numerator =
        BigInt.from(input) *
        BigInt.from(inputTimeBaseNumerator) *
        BigInt.from(outputTimeBaseDenominator);
    final denominator =
        BigInt.from(inputTimeBaseDenominator) *
        BigInt.from(outputTimeBaseNumerator);
    if (container == 'mp4') {
      if (numerator != BigInt.from(output) * denominator) {
        _fail('packet_clock_changed');
      }
    } else {
      final magnitude = numerator.abs();
      final rounded =
          (magnitude * BigInt.two + denominator) ~/ (denominator * BigInt.two);
      final expected = numerator.isNegative ? -rounded : rounded;
      if (BigInt.from(output) != expected) _fail('packet_clock_changed');
    }
  }

  void add(
    VideoSavePacket input,
    VideoSavePacket output, {
    VideoSaveMatroskaPacketTiming? matroskaTiming,
  }) {
    try {
      _check();
      if (container != 'mkv' && matroskaTiming != null ||
          _rawMatroskaTiming != null &&
              _rawMatroskaTiming != (matroskaTiming != null)) {
        _fail('packet_timing_context');
      }
      if (container == 'mkv') _rawMatroskaTiming = matroskaTiming != null;
      if (_count >= expectedPackets ||
          input.streamIndex != inputStreamIndex ||
          output.streamIndex != outputStreamIndex) {
        _fail('packet_count_or_stream');
      }
      if (input.isCorrupt ||
          output.isCorrupt ||
          input.sizeBytes != output.sizeBytes ||
          input.reportedPayloadSha256 != output.reportedPayloadSha256 ||
          input.flags != output.flags) {
        _fail('packet_identity_changed');
      }
      if (input.durationTicks == null ||
          input.durationTicks! <= 0 ||
          output.durationTicks == null ||
          output.durationTicks! <= 0) {
        _fail('packet_clock_unknown');
      }
      _clock(input.ptsTicks, output.ptsTicks);
      if (container == 'mkv' &&
          kind == SourceMediaKind.video &&
          output.dtsTicks == null) {
        if (input.dtsTicks == null) _fail('packet_clock_unknown');
        _unknownOutputDts++;
      } else {
        _clock(input.dtsTicks, output.dtsTicks);
      }
      if (matroskaTiming == null) {
        _clock(input.durationTicks, output.durationTicks);
      } else {
        final sample = matroskaTiming.sample;
        if (input.isDiscarded ||
            output.isDiscarded ||
            sample.frameSize != output.sizeBytes ||
            sample.keyframe != output.isKeyFrame ||
            sample.presentationTimestampTicks !=
                BigInt.from(output.ptsTicks!)) {
          _fail('packet_timing_context');
        }
        final explicit = sample.blockDurationTicks;
        if (explicit != null) {
          if (explicit != output.durationTicks) _fail('packet_clock_changed');
          _clock(input.durationTicks, output.durationTicks);
        } else {
          final defaultNs = matroskaTiming.track.trackFields['DefaultDuration'];
          final sourceNs =
              BigInt.from(input.durationTicks!) *
              BigInt.from(inputTimeBaseNumerator) *
              BigInt.from(1000000000) ~/
              BigInt.from(inputTimeBaseDenominator);
          if (defaultNs == null &&
              kind == SourceMediaKind.audio &&
              matroskaTiming.track.codecId == 'A_FLAC') {
            // FFmpeg's FLAC parser supplies samples per frame, and demux.c
            // truncates the derived duration to whole output clock ticks.
            if (BigInt.from(output.durationTicks!) !=
                sourceNs ~/ BigInt.from(1000000)) {
              _fail('packet_clock_changed');
            }
          } else if (defaultNs == null ||
              defaultNs < 1000000 ||
              sourceNs != BigInt.from(defaultNs) ||
              output.durationTicks != defaultNs ~/ 1000000) {
            _fail('packet_clock_changed');
          }
        }
        BigInt nearest(int value) {
          final n =
              BigInt.from(value) *
              BigInt.from(inputTimeBaseNumerator) *
              BigInt.from(1000);
          final d = BigInt.from(inputTimeBaseDenominator);
          final rounded = (n.abs() * BigInt.two + d) ~/ (d * BigInt.two);
          return n.isNegative ? -rounded : rounded;
        }

        final end = nearest(input.ptsTicks!) + nearest(input.durationTicks!);
        if (end > BigInt.from(9007199254740991)) _fail('packet_clock_changed');
        if (end > _matroskaEnd) _matroskaEnd = end;
      }
      _input.add(input);
      _output.add(output);
      _count++;
      _check();
    } catch (_) {
      _closed = true;
      rethrow;
    }
  }

  VideoSavePacketComparisonEvidence finish() {
    try {
      _check();
      if (_count != expectedPackets) _fail('packet_count_or_stream');
      final input = _input.finish(), output = _output.finish();
      if (input.payloadBytes != output.payloadBytes ||
          input.payloadSequenceSha256 != output.payloadSequenceSha256) {
        _fail('packet_identity_changed');
      }
      _check();
      _closed = true;
      return VideoSavePacketComparisonEvidence._(
        input,
        output,
        _unknownOutputDts,
        _rawMatroskaTiming == true ? _matroskaEnd.toInt() : null,
      );
    } catch (_) {
      _closed = true;
      rethrow;
    }
  }
}
