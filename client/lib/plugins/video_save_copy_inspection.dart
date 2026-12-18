import 'dart:async';
import 'dart:io';

import 'package:random_access_source/random_access_source.dart';

import 'video_save_input_inspection.dart';
import 'video_save_iso_file.dart';
import 'video_save_iso_structure.dart';
import 'video_save_native_inspection.dart';
import 'video_save_owned_file.dart';
import 'video_save_packet_comparison.dart';
import 'video_save_packet_report.dart';
import 'video_save_staging_budget.dart';
import 'video_save_workspace.dart';

class VideoSaveCopyException implements Exception {
  const VideoSaveCopyException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveCopyException($code)';
}

class VideoSaveCopiedTrack {
  const VideoSaveCopiedTrack._(this.input, this.output, this.comparison);
  final VideoSaveInputObservation input, output;
  final VideoSavePacketComparisonEvidence comparison;
}

/// Complete packet/configuration association of settled owned MP4 files only.
/// Source permissions, duration statements, native output allocation and
/// publication remain independent requirements. Keep this owner open, and keep
/// the workspace lease/no-writer exclusion, until publication has settled.
class VideoSaveCopyObservation {
  const VideoSaveCopyObservation._(this.output, this.tracks);
  final VideoSaveOwnedFile output;
  final List<VideoSaveCopiedTrack> tracks;
}

/// Takes ownership of the supplied inspectors' one-use verification lifecycle;
/// close settles all readers/producers but never deletes any media input/output.
class VideoSaveCopyInspection {
  VideoSaveCopyInspection._({
    required this.staging,
    required this.file,
    required this.maxBytes,
    required Iterable<VideoSaveInputInspection> inputs,
    required this.budget,
    required this.checkCurrent,
    required this.executor,
    this.workspaceOwner,
  }) : inputs = List.unmodifiable(inputs) {
    result = _run();
    result.ignore();
  }

  static VideoSaveCopyInspection startMp4({
    required Directory staging,
    required File file,
    required int maxBytes,
    required Iterable<VideoSaveInputInspection> inputs,
    required VideoSaveStagingBudget budget,
    required void Function() checkCurrent,
    VideoSaveProbeExecutor? executor,
    VideoSaveNativeInspectionOwner? workspaceOwner,
  }) => VideoSaveCopyInspection._(
    staging: staging,
    file: file,
    maxBytes: maxBytes,
    inputs: inputs,
    budget: budget,
    checkCurrent: checkCurrent,
    executor: executor,
    workspaceOwner: workspaceOwner,
  );

  /// Reopens the settled MP4 once for the runtime structural checks. Exact
  /// compressed-packet comparison is available through [startMp4] for QA.
  static Future<VideoSaveOwnedFile> inspectMp4Structure({
    required Directory staging,
    required File file,
    required int maxBytes,
    required List<VideoSaveInputReady> inputs,
    required void Function() checkCurrent,
  }) async {
    checkCurrent();
    final owned = await VideoSaveOwnedFile.seal(
      staging: staging,
      file: file,
      maxBytes: maxBytes,
      checkCurrent: checkCurrent,
    );
    final source = await FileRASource.loadFile(File(owned.filePath));
    try {
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: checkCurrent,
      );
      final output = await VideoSaveIsoFileInspection.readOwnedMp4MuxOutput(
        reader,
      );
      checkCurrent();
      final tracks = {for (final track in output.tracks) track.kind: track};
      if (tracks.length != output.tracks.length ||
          tracks.length != inputs.length) {
        throw const VideoSaveCopyException('tracks');
      }
      for (final input in inputs) {
        input.checkCurrent();
        final target = tracks[input.track.kind];
        if (target == null) throw const VideoSaveCopyException('tracks');
        _preservation(input.track, target);
      }
      return owned;
    } finally {
      await source.close();
    }
  }

  final Directory staging;
  final File file;
  final int maxBytes;
  final List<VideoSaveInputInspection> inputs;
  final VideoSaveStagingBudget budget;
  final void Function() checkCurrent;
  final VideoSaveProbeExecutor? executor;
  final VideoSaveNativeInspectionOwner? workspaceOwner;
  late final Future<VideoSaveCopyObservation> result;
  final _outputs = <VideoSaveInputInspection>[];
  final _finished = Completer<void>();
  _PacketJoin? _join;
  Future<void>? _closing;
  bool _cancelled = false;

  bool get nativeOutcomeUnknown =>
      [...inputs, ..._outputs].any((owner) => owner.nativeOutcomeUnknown);

  void _check() {
    checkCurrent();
    if (_cancelled) throw const VideoSaveCopyException('cancelled');
  }

  Never _fail(String code) => throw VideoSaveCopyException(code);

  Future<VideoSaveCopyObservation> _run() async {
    try {
      _check();
      if (inputs.isEmpty ||
          inputs.length > 2 ||
          inputs.toSet().length != inputs.length) {
        _fail('tracks');
      }
      final originals = <VideoSaveInputReady>[];
      for (final input in inputs) {
        originals.add(await input.ready);
        _check();
        originals.last.checkCurrent();
      }
      if (originals.where((o) => o.role == VideoSaveStreamRole.video).length !=
              1 ||
          originals.where((o) => o.role == VideoSaveStreamRole.audio).length >
              1) {
        _fail('tracks');
      }
      final copied = <VideoSaveInputReady>[];
      for (final original in originals) {
        _check();
        final owner = VideoSaveInputInspection.startOutput(
          staging: staging,
          file: file,
          maxBytes: maxBytes,
          selected: original.selected,
          role: original.role,
          budget: budget,
          checkCurrent: _check,
          executor: executor,
          workspaceOwner: workspaceOwner,
        );
        _outputs.add(owner);
        final output = await owner.ready;
        _check();
        if (output.tracks.length != originals.length ||
            copied.isNotEmpty &&
                (copied.first.owned.sha256 != output.owned.sha256 ||
                    copied.first.owned.length != output.owned.length)) {
          _fail('tracks_or_object_changed');
        }
        _preservation(original.track, output.track);
        copied.add(output);
      }
      final observations = <VideoSaveCopiedTrack>[];
      for (var i = 0; i < inputs.length; i++) {
        _check();
        final original = originals[i], output = copied[i];
        final comparison = VideoSavePacketComparison(
          expectedPackets: original.track.sampleCount,
          inputStreamIndex: original.nativeMetadata.streamIndex,
          outputStreamIndex: output.nativeMetadata.streamIndex,
          inputTimeBaseNumerator: original.nativeMetadata.timeBaseNumerator,
          inputTimeBaseDenominator: original.nativeMetadata.timeBaseDenominator,
          outputTimeBaseNumerator: output.nativeMetadata.timeBaseNumerator,
          outputTimeBaseDenominator: output.nativeMetadata.timeBaseDenominator,
          container: 'mp4',
          kind: original.track.kind,
          checkCurrent: _check,
        );
        final join = _join = _PacketJoin(comparison, _check);
        Future<VideoSaveInputObservation> verify(
          VideoSaveInputInspection owner,
          int side,
        ) async {
          try {
            final observation = await owner.verify(
              onPacket: (packet) => join.add(side, packet),
            );
            join.end(side);
            return observation;
          } catch (error, stack) {
            join.abort(error, stack);
            rethrow;
          }
        }

        // Each side has at most one outstanding packet. A failure/end/cancel
        // wakes its peer before either lifecycle is awaited or cleaned up.
        final pair = await Future.wait([
          verify(inputs[i], 0),
          verify(_outputs[i], 1),
        ]);
        _check();
        final evidence = comparison.finish();
        _join = null;
        observations.add(VideoSaveCopiedTrack._(pair[0], pair[1], evidence));
      }
      for (final original in originals) {
        await original.owned.verify();
        _check();
      }
      await copied.first.owned.verify();
      _check();
      return VideoSaveCopyObservation._(
        copied.first.owned,
        List.unmodifiable(observations),
      );
    } finally {
      _finished.complete();
    }
  }

  static bool _rational(int a, int ascale, int b, int bscale) =>
      BigInt.from(a) * BigInt.from(bscale) ==
      BigInt.from(b) * BigInt.from(ascale);

  static bool _sameConfiguration(
    Map<String, String> source,
    Map<String, String> target,
  ) {
    // The muxer recalculates the optional bitrate and buffer-size hints.
    bool hasSameEntries(Map<String, String> a, Map<String, String> b) => a
        .entries
        .every((entry) => entry.key == 'btrt' || b[entry.key] == entry.value);
    return hasSameEntries(source, target) && hasSameEntries(target, source);
  }

  static bool _sameRecovery(
    VideoSaveIsoInspectedTrack source,
    VideoSaveIsoInspectedTrack target,
  ) {
    final original = source.recoveryRuns, copied = target.recoveryRuns;
    // FFmpeg adds a one-packet AAC-LC preroll hint to an unannotated track.
    // An explicit source recovery table must still be preserved in full.
    final roll = copied['roll'];
    if (source.codecs == 'mp4a.40.2' &&
        original.isEmpty &&
        copied.length == 1 &&
        roll != null &&
        roll.length == 1 &&
        roll.single == (count: source.sampleCount, distance: -1)) {
      return true;
    }
    return original.length == copied.length &&
        original.entries.every((entry) {
          final other = copied[entry.key];
          return other != null &&
              other.length == entry.value.length &&
              Iterable.generate(
                other.length,
              ).every((i) => other[i] == entry.value[i]);
        });
  }

  static void _preservation(
    VideoSaveIsoInspectedTrack source,
    VideoSaveIsoInspectedTrack target,
  ) {
    if (source.kind != target.kind ||
        source.codecs != target.codecs ||
        source.width != target.width ||
        source.height != target.height ||
        source.sampleRate != target.sampleRate ||
        source.channels != target.channels ||
        source.sampleCount != target.sampleCount ||
        source.payloadBytes != target.payloadBytes ||
        !_rational(
          source.durationTicks,
          source.timescale,
          target.durationTicks,
          target.timescale,
        ) ||
        !_rational(
          source.presentationStartTicks,
          source.presentationTimescale,
          target.presentationStartTicks,
          target.presentationTimescale,
        ) ||
        !_rational(
          source.presentationDurationTicks,
          source.presentationTimescale,
          target.presentationDurationTicks,
          target.presentationTimescale,
        ) ||
        !_rational(
          source.mediaOffsetTicks,
          source.timescale,
          target.mediaOffsetTicks,
          target.timescale,
        ) ||
        !_sameConfiguration(
          source.configurationHashes,
          target.configurationHashes,
        ) ||
        !_sameRecovery(source, target)) {
      throw const VideoSaveCopyException('preservation_mismatch');
    }
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _cancelled = true;
    _join?.abort(const VideoSaveCopyException('cancelled'), StackTrace.current);
    final closing = Future.wait(
      [...inputs, ..._outputs].map((owner) => owner.close()),
    );
    closing.ignore();
    await _finished.future;
    // An unknown native exit throws and retains that owner's reservation/files.
    await closing;
  }
}

/// Single-packet rendezvous. No packet list or unbounded stream buffer exists.
class _PacketJoin {
  _PacketJoin(this.comparison, this.checkCurrent);
  final VideoSavePacketComparison comparison;
  final void Function() checkCurrent;
  final _packets = <VideoSavePacket?>[null, null];
  final _acks = <Completer<void>?>[null, null];
  final _ended = [false, false];
  Object? _error;
  StackTrace? _stack;

  void _check() {
    checkCurrent();
    if (_error != null) {
      Error.throwWithStackTrace(_error!, _stack!);
    }
  }

  Future<void> add(int side, VideoSavePacket packet) {
    try {
      _check();
      if (_ended.contains(true) || _acks[side] != null) {
        throw const VideoSaveCopyException('packet_count');
      }
      final ack = _acks[side] = Completer<void>();
      ack.future.ignore();
      _packets[side] = packet;
      if (_acks[1 - side] != null) {
        comparison.add(_packets[0]!, _packets[1]!);
        final peers = List<Completer<void>?>.of(_acks);
        for (var i = 0; i < 2; i++) {
          _acks[i] = null;
          _packets[i] = null;
        }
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
      throw const VideoSaveCopyException('packet_count');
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
  }
}
