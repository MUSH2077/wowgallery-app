import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:random_access_source/random_access_source.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'video_save_iso_file.dart';
import 'video_save_iso_structure.dart';
import 'video_save_native_inspection.dart';
import 'video_save_object_probe.dart';
import 'video_save_owned_file.dart';
import 'video_save_packet_evidence.dart';
import 'video_save_packet_report.dart';
import 'video_save_staging_budget.dart';
import 'video_save_workspace.dart';

class VideoSaveInputException implements Exception {
  const VideoSaveInputException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveInputException($code)';
}

/// Sealed structure/configuration and bounded producer metadata only. Packets
/// have not been consumed. This is neither clear-media nor complete-save proof.
class VideoSaveInputReady {
  const VideoSaveInputReady._(
    this._owner,
    this.owned,
    this.track,
    this.nativeMetadata,
    this.tracks,
  );
  final VideoSaveInputInspection _owner;
  final VideoSaveOwnedFile owned;
  final VideoSaveIsoInspectedTrack track;
  final VideoSaveNativeMetadata nativeMetadata;
  final List<VideoSaveIsoInspectedTrack> tracks;
  SourceMediaFormat get selected => _owner.selected;
  VideoSaveStreamRole get role => _owner.role;
  VideoSaveObject? get sourceObject => _owner.expected;

  /// The fixed bounded native producer deliberately does not emit side data.
  /// Its omission is never a claim that encryption/HDR side data is absent.
  bool get packetSideDataObserved => false;
  void checkCurrent() => _owner._check();
}

/// Complete one-use input association only. The caller still needs output
/// packet/metadata comparison, source conditions, duration and publication proof.
class VideoSaveInputObservation {
  const VideoSaveInputObservation._(this._ready, this.packets);
  final VideoSaveInputReady _ready;
  VideoSaveInputReady get readiness => _ready;
  final VideoSavePacketEvidence packets;
  VideoSaveOwnedFile get owned => _ready.owned;
  VideoSaveIsoInspectedTrack get track => _ready.track;
  List<VideoSaveIsoInspectedTrack> get tracks => _ready.tracks;
  VideoSaveNativeMetadata get nativeMetadata => _ready.nativeMetadata;
  SourceMediaFormat get selected => _ready.selected;
  VideoSaveStreamRole get role => _ready.role;
  VideoSaveObject? get sourceObject => _ready.sourceObject;
  bool get packetSideDataObserved => _ready.packetSideDataObserved;
  void checkCurrent() => _ready.checkCurrent();
}

/// A host-owned lifecycle. Keep the workspace lease and prevent input writers.
/// Start returns before native submission, retaining an owner on every failure.
class VideoSaveInputInspection {
  VideoSaveInputInspection._({
    required this.staging,
    required this.file,
    required this.expected,
    required this.maxBytes,
    required this.selected,
    required this.role,
    required this.initializationRange,
    required this.indexRange,
    required this.budget,
    required this.checkCurrent,
    required this.executor,
    this.workspaceOwner,
  }) {
    ready = _prepare();
    ready.ignore();
  }

  static VideoSaveInputInspection start({
    required Directory staging,
    required File file,
    required VideoSaveObject expected,
    required SourceMediaFormat selected,
    required VideoSaveStreamRole role,
    required String initializationRange,
    required String indexRange,
    required VideoSaveStagingBudget budget,
    required void Function() checkCurrent,
    VideoSaveProbeExecutor? executor,
    VideoSaveNativeInspectionOwner? workspaceOwner,
  }) => VideoSaveInputInspection._(
    staging: staging,
    file: file,
    expected: expected,
    maxBytes: expected.length,
    selected: selected,
    role: role,
    initializationRange: initializationRange,
    indexRange: indexRange,
    budget: budget,
    checkCurrent: checkCurrent,
    executor: executor,
    workspaceOwner: workspaceOwner,
  );

  /// Host-owned MP4 output observation, without source-object fingerprints.
  /// Inspects the entire file and only selects one unique video/audio track for
  /// packet association. The caller must compare every output track against
  /// its sealed input; this factory provides no source or publication grant.
  static VideoSaveInputInspection startOutput({
    required Directory staging,
    required File file,
    required int maxBytes,
    required SourceMediaFormat selected,
    required VideoSaveStreamRole role,
    required VideoSaveStagingBudget budget,
    required void Function() checkCurrent,
    VideoSaveProbeExecutor? executor,
    VideoSaveNativeInspectionOwner? workspaceOwner,
  }) => VideoSaveInputInspection._(
    staging: staging,
    file: file,
    expected: null,
    maxBytes: maxBytes,
    selected: selected,
    role: role,
    initializationRange: null,
    indexRange: null,
    budget: budget,
    checkCurrent: checkCurrent,
    executor: executor,
    workspaceOwner: workspaceOwner,
  );

  final Directory staging;
  final File file;
  final VideoSaveObject? expected;
  final int maxBytes;
  final SourceMediaFormat selected;
  final VideoSaveStreamRole role;
  final String? initializationRange, indexRange;
  final VideoSaveStagingBudget budget;
  final void Function() checkCurrent;
  final VideoSaveProbeExecutor? executor;
  final VideoSaveNativeInspectionOwner? workspaceOwner;
  late final Future<VideoSaveInputReady> ready;
  final _prepared = Completer<void>();
  VideoSaveOwnedFile? _owned;
  VideoSaveNativeInspection? _native;
  VideoSaveNativeReport? _report;
  VideoSaveStagingReservation? _reservation;
  FileRASource? _source;
  StreamIterator<VideoSavePacket>? _packets;
  Future<VideoSaveInputObservation>? _verification;
  Future<void>? _closing;
  bool _verifyStarted = false, _cancelled = false, _closed = false;

  Directory? get recoveryDirectory => _native?.recoveryDirectory;
  bool get nativeOutcomeUnknown => _native?.nativeOutcomeUnknown ?? false;

  void _check() {
    checkCurrent();
    if (_closed || _cancelled) throw const VideoSaveInputException('closed');
  }

  Never _fail(String code) => throw VideoSaveInputException(code);

  Future<void> _closeSource() async {
    final source = _source;
    if (source == null) return;
    await source.close();
    if (identical(_source, source)) _source = null;
  }

  Future<VideoSaveIsoFileInspection> _iso({
    FutureOr<void> Function(VideoSaveIsoSample)? onSample,
  }) async {
    _check();
    final source = _source = await FileRASource.loadFile(
      File(_owned!.filePath),
    );
    try {
      _check();
      final reader = await VideoSaveIsoBoxReader.open(
        source,
        checkCurrent: _check,
      );
      _check();
      return await VideoSaveIsoFileInspection.read(reader, onSample: onSample);
    } finally {
      await _closeSource();
    }
  }

  (int, int) _range(String range) {
    final match = RegExp(
      r'^(0|[1-9][0-9]{0,15})-(0|[1-9][0-9]{0,15})$',
    ).firstMatch(range);
    if (match == null) _fail('range');
    final start = int.parse(match[1]!), end = int.parse(match[2]!);
    if (start > end || end >= expected!.length || end > 9007199254740991) {
      _fail('range');
    }
    return (start, end);
  }

  Future<void> _fingerprints() async {
    final initial = _range(initializationRange!), index = _range(indexRange!);
    final length = index.$2 + 1;
    if (initial.$1 != 0 ||
        index.$1 <= initial.$2 ||
        length > VideoSaveObjectProbe.maxMetadataBytes) {
      _fail('range');
    }
    _check();
    final source = _source = await FileRASource.loadFile(
      File(_owned!.filePath),
    );
    try {
      _check();
      final bytes = BytesBuilder();
      while (bytes.length < length) {
        _check();
        final remaining = length - bytes.length;
        final chunk = await source.read(
          remaining < 64 * 1024 ? remaining : 64 * 1024,
        );
        _check();
        if (chunk.isEmpty || chunk.length > remaining) _fail('object_changed');
        bytes.add(chunk);
      }
      final prefix = bytes.takeBytes();
      if (sha256
                  .convert(
                    Uint8List.sublistView(prefix, initial.$1, initial.$2 + 1),
                  )
                  .toString() !=
              expected!.initializationSha256 ||
          sha256
                  .convert(
                    Uint8List.sublistView(prefix, index.$1, index.$2 + 1),
                  )
                  .toString() !=
              expected!.indexSha256) {
        _fail('object_changed');
      }
      _check();
    } finally {
      await _closeSource();
    }
  }

  Future<VideoSaveInputReady> _prepare() async {
    try {
      _check();
      if (maxBytes < 1 || maxBytes > 9007199254740991) {
        _fail('output_limit');
      }
      if (selected.kind !=
              (role == VideoSaveStreamRole.video
                  ? SourceMediaKind.video
                  : SourceMediaKind.audio) ||
          selected.mimeType != null &&
              selected.mimeType != '${role.name}/mp4') {
        _fail('selection_changed');
      }
      _owned = await VideoSaveOwnedFile.seal(
        staging: staging,
        file: file,
        maxBytes: maxBytes,
        checkCurrent: _check,
      );
      _check();
      if (expected != null) {
        if (_owned!.length != expected!.length) _fail('object_changed');
        await _fingerprints();
      }
      _check();
      final iso = await _iso();
      _check();
      if (expected != null && iso.tracks.length != 1 ||
          iso.tracks.isEmpty ||
          iso.tracks.length > 2 ||
          expected == null &&
              iso.tracks.where((t) => t.kind == SourceMediaKind.video).length !=
                  1 ||
          iso.tracks.where((t) => t.kind == SourceMediaKind.audio).length > 1) {
        _fail('unsupported_track');
      }
      final matching = iso.tracks
          .where((t) => t.kind == selected.kind)
          .toList();
      if (matching.length != 1) _fail('unsupported_track');
      final track = matching.single;
      _selection(track);
      final bytes = VideoSaveNativeInspection.stagingBudgetFor(
        track.sampleCount,
      );
      _reservation = await budget.reserve(
        bytes,
        checkCurrent: _check,
        stagingDirectory: staging,
      );
      _check();
      await _reservation!.write(bytes, () async {
        _check();
        final native = _native = VideoSaveNativeInspection.start(
          staging: staging,
          file: File(_owned!.filePath),
          role: role,
          expectedPackets: track.sampleCount,
          maxReportBytes: VideoSaveNativeInspection.reportBudgetFor(
            track.sampleCount,
          ),
          checkCurrent: _check,
          executor: executor,
          workspaceOwner: workspaceOwner,
        );
        _report = await native.result;
        _check();
      });
      _check();
      if (expected == null &&
          (_report!.metadata.totalStreams == null ||
              _report!.metadata.formatName != 'mov,mp4,m4a,3gp,3g2,mj2')) {
        _fail('metadata_unknown');
      }
      if (_report!.metadata.totalStreams != null &&
          _report!.metadata.totalStreams != iso.tracks.length) {
        _fail('metadata_mismatch');
      }
      _metadata(track, _report!.metadata);
      _check();
      return VideoSaveInputReady._(
        this,
        _owned!,
        track,
        _report!.metadata,
        List.unmodifiable(iso.tracks),
      );
    } on FileSystemException {
      _check();
      _fail('unavailable');
    } finally {
      _prepared.complete();
    }
  }

  void _selection(VideoSaveIsoInspectedTrack track) {
    final codecs = selected.codecs;
    if (track.kind != selected.kind || codecs == null) {
      _fail('selection_changed');
    }
    final video = track.videoConfiguration;
    // RFC 6381 preserves the case of the sample entry. The AVC suffix
    // represents three bytes, so uppercase hex digits identify the same AVC.
    final identity = codecs.startsWith('avc1.') || codecs.startsWith('avc3.')
        ? codecs.toLowerCase()
        : codecs;
    if (identity != track.codecs && identity != video?.baseCodecIdentity) {
      _fail('selection_changed');
    }
    if (selected.width != null && selected.width != track.width ||
        selected.height != null && selected.height != track.height ||
        selected.sampleRate != null &&
            selected.sampleRate != track.sampleRate ||
        selected.channels != null && selected.channels != track.channels) {
      _fail('selection_changed');
    }
    if (track.eac3Configuration?.requiresExternalMixing ?? false) {
      _fail('unsupported_configuration');
    }
    final transfer = video?.colorFields?['transfer'];
    // CICP 2 is explicitly unspecified. Missing/unspecified color is not
    // invented as either SDR or HDR; only concrete contradictions fail here.
    if (transfer != null &&
        transfer != 2 &&
        (selected.hdrType == 'hdr10' && transfer != 16 ||
            selected.hdrType == 'hlg' && transfer != 18 ||
            selected.hdrType == 'sdr' && (transfer == 16 || transfer == 18))) {
      _fail('selection_changed');
    }
  }

  void _metadata(
    VideoSaveIsoInspectedTrack track,
    VideoSaveNativeMetadata metadata,
  ) {
    if (metadata.role != role ||
        metadata.codecName != track.expectedNativeCodec) {
      _fail('metadata_mismatch');
    }
    final tag =
        track.videoConfiguration?.sampleEntryType ??
        (track.aacConfiguration != null
            ? 'mp4a'
            : track.flacConfiguration != null
            ? 'fLaC'
            : 'ec-3');
    var code = 0;
    for (var i = 0; i < 4; i++) {
      code |= tag.codeUnitAt(i) << (i * 8);
    }
    if (int.parse(metadata.codecTag.substring(2), radix: 16) != code) {
      _fail('metadata_mismatch');
    }
    if (role == VideoSaveStreamRole.video) {
      if (metadata.width == null || metadata.height == null) {
        _fail('metadata_unknown');
      }
      if (metadata.width != track.width || metadata.height != track.height) {
        _fail('metadata_mismatch');
      }
    } else {
      if (track.sampleRate == null ||
          track.channels == null ||
          metadata.sampleRate == null ||
          metadata.channels == null) {
        _fail('metadata_unknown');
      }
      if (track.sampleRate != metadata.sampleRate ||
          track.channels != metadata.channels) {
        _fail('metadata_mismatch');
      }
    }
    final hash =
        track.videoConfiguration?.configurationSha256 ??
        track.aacConfiguration?.configurationSha256 ??
        track.flacConfiguration?.nativeExtradataSha256;
    if (hash != null) {
      if (metadata.extraDataSize == null ||
          metadata.extraDataSize! < 1 ||
          metadata.reportedExtraDataSha256 == null) {
        _fail('metadata_unknown');
      }
      if (metadata.reportedExtraDataSha256 != hash ||
          track.flacConfiguration != null && metadata.extraDataSize != 34) {
        _fail('metadata_mismatch');
      }
    } else if (track.eac3Configuration == null ||
        metadata.extraDataSize != null && metadata.extraDataSize != 0 ||
        metadata.reportedExtraDataSha256 != null) {
      // dec3 is not FFmpeg MOV extradata. Keep absent size unknown; do not
      // fabricate a hash comparison against that unrelated container payload.
      _fail('metadata_mismatch');
    }
  }

  Future<VideoSaveInputObservation> verify({
    FutureOr<void> Function(VideoSavePacket)? onPacket,
  }) {
    if (_verifyStarted) {
      return Future.error(const VideoSaveInputException('verify_already_used'));
    }
    _verifyStarted = true;
    final verification = _verification = _verify(onPacket);
    verification.ignore();
    return verification;
  }

  bool _clock(
    int native,
    int iso,
    VideoSaveNativeMetadata metadata,
    int scale,
  ) =>
      BigInt.from(native) *
          BigInt.from(metadata.timeBaseNumerator) *
          BigInt.from(scale) ==
      BigInt.from(iso) * BigInt.from(metadata.timeBaseDenominator);

  Future<void> _closePackets() async {
    final packets = _packets;
    if (packets == null) return;
    await packets.cancel();
    if (identical(_packets, packets)) _packets = null;
  }

  Future<VideoSaveInputObservation> _verify(
    FutureOr<void> Function(VideoSavePacket)? onPacket,
  ) async {
    late final VideoSaveInputObservation observation;
    try {
      _check();
      final prepared = await ready;
      _check();
      await prepared.owned.verify();
      _check();
      final report = _report!;
      final packets = _packets = StreamIterator(report.packets());
      final accumulator = VideoSavePacketAccumulator(
        expectedPackets: prepared.track.sampleCount,
        streamIndex: prepared.nativeMetadata.streamIndex,
        checkCurrent: _check,
      );
      final second = await _iso(
        onSample: (sample) async {
          _check();
          if (sample.trackId != prepared.track.id) return;
          final more = await packets.moveNext();
          _check();
          if (!more) _fail('packet_count');
          final packet = packets.current;
          if (packet.isCorrupt) _fail('packet_corrupt');
          if (packet.positionBytes == null ||
              packet.dtsTicks == null ||
              packet.ptsTicks == null ||
              packet.durationTicks == null) {
            _fail('packet_unknown');
          }
          if (packet.positionBytes != sample.offset ||
              packet.sizeBytes != sample.size ||
              packet.isKeyFrame != sample.isSync ||
              !_clock(
                packet.dtsTicks!,
                sample.dts,
                prepared.nativeMetadata,
                prepared.track.timescale,
              ) ||
              !_clock(
                packet.ptsTicks!,
                sample.pts,
                prepared.nativeMetadata,
                prepared.track.timescale,
              ) ||
              !_clock(
                packet.durationTicks!,
                sample.duration,
                prepared.nativeMetadata,
                prepared.track.timescale,
              )) {
            _fail('packet_mismatch');
          }
          final actualPayload = await prepared.owned.payloadSha256(
            sample.offset,
            sample.size,
          );
          _check();
          if (actualPayload != packet.reportedPayloadSha256) {
            _fail('packet_payload_mismatch');
          }
          accumulator.add(packet);
          if (onPacket != null) {
            _check();
            await onPacket(packet);
            _check();
          }
        },
      );
      _check();
      if (second.tracks.length != prepared.tracks.length ||
          Iterable.generate(
            second.tracks.length,
          ).any((i) => !_sameTrack(prepared.tracks[i], second.tracks[i]))) {
        _fail('object_changed');
      }
      if (await packets.moveNext()) _fail('packet_count');
      _check();
      if (!report.packetsVerified) _fail('packets_unverified');
      final evidence = accumulator.finish();
      if (evidence.payloadBytes != prepared.track.payloadBytes) {
        _fail('packet_mismatch');
      }
      await prepared.owned.verify();
      _check();
      observation = VideoSaveInputObservation._(prepared, evidence);
    } on FileSystemException {
      _check();
      _fail('unavailable');
    } finally {
      await _closePackets();
      await _closeSource();
    }
    _check();
    return observation;
  }

  bool _sameTrack(
    VideoSaveIsoInspectedTrack first,
    VideoSaveIsoInspectedTrack second,
  ) =>
      first.id == second.id &&
      first.kind == second.kind &&
      first.codecs == second.codecs &&
      first.width == second.width &&
      first.height == second.height &&
      first.sampleRate == second.sampleRate &&
      first.channels == second.channels &&
      first.timescale == second.timescale &&
      first.sampleCount == second.sampleCount &&
      first.durationTicks == second.durationTicks &&
      first.payloadBytes == second.payloadBytes &&
      first.presentationStartTicks == second.presentationStartTicks &&
      first.presentationDurationTicks == second.presentationDurationTicks &&
      first.presentationTimescale == second.presentationTimescale &&
      first.roundedOpenEndedDurationMilliseconds ==
          second.roundedOpenEndedDurationMilliseconds &&
      first.mediaOffsetTicks == second.mediaOffsetTicks &&
      first.recoveryRuns.length == second.recoveryRuns.length &&
      first.recoveryRuns.entries.every((entry) {
        final other = second.recoveryRuns[entry.key];
        return other != null &&
            other.length == entry.value.length &&
            Iterable.generate(
              other.length,
            ).every((i) => entry.value[i] == other[i]);
      }) &&
      first.configurationHashes.length == second.configurationHashes.length &&
      first.configurationHashes.entries.every(
        (entry) => second.configurationHashes[entry.key] == entry.value,
      );

  /// Close the caller's output iterator as well when its awaited callback is
  /// blocked. No report/budget cleanup may outrun outstanding packet readers.
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _cancelled = true;
    final cancellation = _native?.cancel();
    cancellation?.ignore();
    await _prepared.future;
    try {
      await _verification;
    } catch (_) {
      /* original caller retains failure */
    }
    await cancellation;
    await _closePackets();
    await _closeSource();
    // Unknown native completion throws and retains both directory/reservation.
    await _native?.close();
    await _reservation?.release();
    _closed = true;
  }
}
