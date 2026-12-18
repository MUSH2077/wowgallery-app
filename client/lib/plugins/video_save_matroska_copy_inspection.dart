import 'dart:async';
import 'dart:typed_data';

import 'video_save_input_inspection.dart';
import 'video_save_matroska.dart';
import 'video_save_matroska_output_inspection.dart';
import 'video_save_native_inspection.dart';
import 'video_save_owned_file.dart';
import 'video_save_packet_comparison.dart';
import 'video_save_packet_report.dart';

class VideoSaveMatroskaCopyException implements Exception {
  const VideoSaveMatroskaCopyException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveMatroskaCopyException($code)';
}

class VideoSaveMatroskaCopiedTrack {
  const VideoSaveMatroskaCopiedTrack._(
    this.input,
    this.output,
    this.comparison,
  );
  final VideoSaveInputObservation input;
  final VideoSaveMatroskaOutputTrackObservation output;
  final VideoSavePacketComparisonEvidence comparison;
}

/// Complete input/output packet, configuration and writer-clock association.
/// This does not establish source permission, source duration, native mux exit,
/// bounded output ownership, seek-index correctness or publication permission.
class VideoSaveMatroskaCopyObservation {
  VideoSaveMatroskaCopyObservation._(
    this._owner,
    this._output,
    this.rawMkv,
    Iterable<VideoSaveMatroskaCopiedTrack> tracks,
    this.durationEndMilliseconds,
  ) : tracks = List.unmodifiable(tracks);
  final VideoSaveMatroskaOutputObservation _output;
  final VideoSaveMatroskaCopyInspection _owner;
  VideoSaveOwnedFile get output => _output.owned;
  final VideoSaveMatroskaInspection rawMkv;
  final List<VideoSaveMatroskaCopiedTrack> tracks;
  final int durationEndMilliseconds;
  void checkCurrent() {
    try {
      _owner._check();
      _output.checkCurrent();
      for (final track in tracks) {
        track.input.checkCurrent();
      }
    } catch (error, stack) {
      _owner._abort(error, stack);
      rethrow;
    }
  }
}

/// Owns the supplied original and output inspectors' one-use verification and
/// close lifetimes. All media files survive errors, cancellation and close.
class VideoSaveMatroskaCopyInspection {
  VideoSaveMatroskaCopyInspection._(
    Iterable<VideoSaveInputInspection> inputs,
    this.output,
    this.checkCurrent,
  ) {
    for (final input in inputs) {
      _inputs.add(input);
      if (_inputs.length > 2) break;
    }
    result = _run();
    result.ignore();
  }
  static VideoSaveMatroskaCopyInspection start({
    required Iterable<VideoSaveInputInspection> inputs,
    required VideoSaveMatroskaOutputInspection output,
    required void Function() checkCurrent,
  }) => VideoSaveMatroskaCopyInspection._(inputs, output, checkCurrent);

  final _inputs = <VideoSaveInputInspection>[];
  final VideoSaveMatroskaOutputInspection output;
  final void Function() checkCurrent;
  late final Future<VideoSaveMatroskaCopyObservation> result;
  final _joins = <VideoSaveStreamRole, _Join>{};
  final _finished = Completer<void>();
  Future<void>? _closing;
  Object? _failure;
  StackTrace? _stack;
  bool _closed = false;
  bool get nativeOutcomeUnknown =>
      output.nativeOutcomeUnknown ||
      _inputs.any((input) => input.nativeOutcomeUnknown);

  void _check() {
    if (_failure != null) Error.throwWithStackTrace(_failure!, _stack!);
    try {
      if (_closed) throw const VideoSaveMatroskaCopyException('closed');
      checkCurrent();
    } catch (error, stack) {
      _abort(error, stack);
      rethrow;
    }
  }

  void _abort(Object error, StackTrace stack) {
    _failure ??= error;
    _stack ??= stack;
    for (final join in _joins.values) {
      join.abort(_failure!, _stack!);
    }
  }

  Future<VideoSaveMatroskaCopyObservation> _run() async {
    try {
      _check();
      if (_inputs.isEmpty ||
          _inputs.length > 2 ||
          _inputs.toSet().length != _inputs.length) {
        throw const VideoSaveMatroskaCopyException('tracks');
      }
      final originals = <VideoSaveStreamRole, VideoSaveInputReady>{};
      final sources = <VideoSaveStreamRole, VideoSaveInputInspection>{};
      for (final input in _inputs) {
        final ready = await input.ready;
        _check();
        if (originals.containsKey(ready.role)) {
          throw const VideoSaveMatroskaCopyException('tracks');
        }
        originals[ready.role] = ready;
        sources[ready.role] = input;
      }
      final prepared = await output.ready;
      _check();
      if (!originals.containsKey(VideoSaveStreamRole.video) ||
          prepared.tracks.length != originals.length ||
          originals.entries.any(
            (entry) =>
                !identical(prepared.tracks[entry.key]?.source, entry.value),
          )) {
        throw const VideoSaveMatroskaCopyException('tracks');
      }
      for (final entry in originals.entries) {
        final source = entry.value.nativeMetadata;
        final target = prepared.tracks[entry.key]!.nativeMetadata;
        _joins[entry.key] = _Join(
          VideoSavePacketComparison(
            expectedPackets: entry.value.track.sampleCount,
            inputStreamIndex: source.streamIndex,
            outputStreamIndex: target.streamIndex,
            inputTimeBaseNumerator: source.timeBaseNumerator,
            inputTimeBaseDenominator: source.timeBaseDenominator,
            outputTimeBaseNumerator: target.timeBaseNumerator,
            outputTimeBaseDenominator: target.timeBaseDenominator,
            container: 'mkv',
            kind: entry.value.track.kind,
            checkCurrent: _check,
          ),
          _check,
        );
      }
      final inputObservations =
          <VideoSaveStreamRole, VideoSaveInputObservation>{};
      VideoSaveMatroskaOutputObservation? outputObservation;
      Future<void> inputSide(VideoSaveStreamRole role) async {
        try {
          inputObservations[role] = await sources[role]!.verify(
            onPacket: (packet) => _joins[role]!.add(0, packet),
          );
          _joins[role]!.end(0);
        } catch (error, stack) {
          _abort(error, stack);
          rethrow;
        }
      }

      Future<void> outputSide() async {
        try {
          outputObservation = await output.verify(
            onPacket: (role, packet, sample) {
              final timing = VideoSaveMatroskaPacketTiming.fromSample(
                sample,
                prepared.tracks[role]!.rawTrack,
              );
              return _joins[role]!.add(1, packet, timing);
            },
          );
          for (final join in _joins.values) {
            join.end(1);
          }
        } catch (error, stack) {
          _abort(error, stack);
          rethrow;
        }
      }

      // One pending source packet per role and one pending whole-file output
      // callback. Interleaving is driven by actual track numbers, not a fixed
      // audio/video order. Any failure wakes every peer before joining them.
      await Future.wait([
        for (final role in originals.keys) inputSide(role),
        outputSide(),
      ]);
      _check();
      final tracks = <VideoSaveMatroskaCopiedTrack>[];
      var duration = 0;
      for (final role in originals.keys) {
        final comparison = _joins[role]!.comparison.finish();
        final end = comparison.matroskaPresentationEndMilliseconds;
        if (end == null || end < 1) {
          throw const VideoSaveMatroskaCopyException('duration_unknown');
        }
        if (end > duration) duration = end;
        tracks.add(
          VideoSaveMatroskaCopiedTrack._(
            inputObservations[role]!,
            outputObservation!.tracks[role]!,
            comparison,
          ),
        );
      }
      final declared = prepared.rawMkv.segmentFloatFields['Duration'];
      final bits = ByteData(8)..setFloat64(0, duration.toDouble());
      final expectedBits =
          BigInt.from(bits.getUint32(0)) << 32 | BigInt.from(bits.getUint32(4));
      if (prepared.rawMkv.segmentFields['TimestampScale'] != 1000000 ||
          declared == null ||
          declared.width != 8 ||
          declared.rawBits != expectedBits) {
        throw const VideoSaveMatroskaCopyException(
          'duration_changed_or_unknown',
        );
      }
      for (final original in originals.values) {
        await original.owned.verify();
        _check();
      }
      await prepared.owned.verify();
      _check();
      return VideoSaveMatroskaCopyObservation._(
        this,
        outputObservation!,
        prepared.rawMkv,
        tracks,
        duration,
      );
    } catch (error, stack) {
      _abort(error, stack);
      rethrow;
    } finally {
      _finished.complete();
    }
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    _abort(const VideoSaveMatroskaCopyException('closed'), StackTrace.current);
    final closing = Future.wait([
      for (final input in _inputs) input.close(),
      output.close(),
    ]);
    closing.ignore();
    await _finished.future;
    // Unknown native outcomes retain their reports, files and reservations.
    await closing;
  }
}

class _Join {
  _Join(this.comparison, this.checkCurrent);
  final VideoSavePacketComparison comparison;
  final void Function() checkCurrent;
  final _packets = <VideoSavePacket?>[null, null];
  final _acks = <Completer<void>?>[null, null];
  final _ended = [false, false];
  VideoSaveMatroskaPacketTiming? _timing;
  Object? _error;
  StackTrace? _stack;
  void _check() {
    checkCurrent();
    if (_error != null) Error.throwWithStackTrace(_error!, _stack!);
  }

  Future<void> add(
    int side,
    VideoSavePacket packet, [
    VideoSaveMatroskaPacketTiming? timing,
  ]) {
    try {
      _check();
      if (_ended.contains(true) ||
          _acks[side] != null ||
          side == 1 && timing == null) {
        throw const VideoSaveMatroskaCopyException('packet_count');
      }
      final ack = _acks[side] = Completer<void>();
      ack.future.ignore();
      _packets[side] = packet;
      if (side == 1) _timing = timing;
      if (_acks[1 - side] != null) {
        comparison.add(_packets[0]!, _packets[1]!, matroskaTiming: _timing);
        final peers = List<Completer<void>?>.of(_acks);
        for (var i = 0; i < 2; i++) {
          _acks[i] = null;
          _packets[i] = null;
        }
        _timing = null;
        for (final peer in peers) {
          peer!.complete();
        }
      }
      return ack.future;
    } catch (error, stack) {
      abort(error, stack);
      return Future.error(error, stack);
    }
  }

  void end(int side) {
    _check();
    _ended[side] = true;
    if (_acks.any((ack) => ack != null)) {
      throw const VideoSaveMatroskaCopyException('packet_count');
    }
  }

  void abort(Object error, StackTrace stack) {
    _error ??= error;
    _stack ??= stack;
    for (var i = 0; i < 2; i++) {
      _acks[i]?.completeError(_error!, _stack!);
      _acks[i] = null;
      _packets[i] = null;
    }
    _timing = null;
  }
}
