import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:random_access_source/random_access_source.dart';

import 'video_save_input_inspection.dart';
import 'video_save_matroska.dart';
import 'video_save_native_inspection.dart';
import 'video_save_owned_file.dart';
import 'video_save_packet_evidence.dart';
import 'video_save_packet_report.dart';
import 'video_save_staging_budget.dart';
import 'video_save_workspace.dart';

class VideoSaveMatroskaOutputException implements Exception {
  const VideoSaveMatroskaOutputException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveMatroskaOutputException($code)';
}

class VideoSaveMatroskaOutputTrack {
  const VideoSaveMatroskaOutputTrack._(
    this.source,
    this.rawTrack,
    this.nativeMetadata,
  );
  final VideoSaveInputReady source;
  final VideoSaveMatroskaTrack rawTrack;
  final VideoSaveNativeMetadata nativeMetadata;
}

/// Sealed output metadata only. Reports have not yet been consumed/associated.
class VideoSaveMatroskaOutputReady {
  VideoSaveMatroskaOutputReady._(
    this._owner,
    this.owned,
    this.rawMkv,
    Map<VideoSaveStreamRole, VideoSaveMatroskaOutputTrack> tracks,
  ) : tracks = Map.unmodifiable(tracks);
  final VideoSaveMatroskaOutputInspection _owner;
  final VideoSaveOwnedFile owned;
  final VideoSaveMatroskaInspection rawMkv;
  final Map<VideoSaveStreamRole, VideoSaveMatroskaOutputTrack> tracks;
  void checkCurrent() => _owner._check();
}

class VideoSaveMatroskaOutputTrackObservation {
  const VideoSaveMatroskaOutputTrackObservation._(this.track, this.packets);
  final VideoSaveMatroskaOutputTrack track;
  final VideoSavePacketEvidence packets;
}

/// Output-internal association only. Original-to-output packet equivalence,
/// source conditions, duration, clear media and publication are caller duties.
class VideoSaveMatroskaOutputObservation {
  VideoSaveMatroskaOutputObservation._(
    this._ready,
    Map<VideoSaveStreamRole, VideoSaveMatroskaOutputTrackObservation> tracks,
  ) : tracks = Map.unmodifiable(tracks);
  final VideoSaveMatroskaOutputReady _ready;
  VideoSaveOwnedFile get owned => _ready.owned;
  final Map<VideoSaveStreamRole, VideoSaveMatroskaOutputTrackObservation>
  tracks;
  void checkCurrent() => _ready.checkCurrent();
}

/// Owns only output reports/readers/reservations. Never deletes media or adopts
/// the supplied input inspectors' verification/close lifetimes.
class VideoSaveMatroskaOutputInspection {
  VideoSaveMatroskaOutputInspection._({
    required this.staging,
    required this.file,
    required this.maxBytes,
    required Iterable<VideoSaveInputReady> inputs,
    required this.budget,
    required this.checkCurrent,
    required this.executor,
    this.workspaceOwner,
  }) {
    // Retain an owner even for malformed/excessive input lists. Never enumerate
    // an unbounded caller iterable while constructing an output lifecycle.
    for (final input in inputs) {
      _inputs.add(input);
      if (_inputs.length > 2) break;
    }
    ready = _prepare();
    ready.ignore();
  }

  static VideoSaveMatroskaOutputInspection start({
    required Directory staging,
    required File file,
    required int maxBytes,
    required Iterable<VideoSaveInputReady> inputs,
    required VideoSaveStagingBudget budget,
    required void Function() checkCurrent,
    VideoSaveProbeExecutor? executor,
    VideoSaveNativeInspectionOwner? workspaceOwner,
  }) => VideoSaveMatroskaOutputInspection._(
    staging: staging,
    file: file,
    maxBytes: maxBytes,
    inputs: inputs,
    budget: budget,
    checkCurrent: checkCurrent,
    executor: executor,
    workspaceOwner: workspaceOwner,
  );

  final Directory staging;
  final File file;
  final int maxBytes;
  final VideoSaveStagingBudget budget;
  final void Function() checkCurrent;
  final VideoSaveProbeExecutor? executor;
  final VideoSaveNativeInspectionOwner? workspaceOwner;
  final _inputs = <VideoSaveInputReady>[];
  late final Future<VideoSaveMatroskaOutputReady> ready;
  final _prepared = Completer<void>();
  final _native = <VideoSaveStreamRole, VideoSaveNativeInspection>{};
  final _reports = <VideoSaveStreamRole, VideoSaveNativeReport>{};
  final _reservations = <VideoSaveStreamRole, VideoSaveStagingReservation>{};
  final _packets = <VideoSaveStreamRole, StreamIterator<VideoSavePacket>>{};
  FileRASource? _source;
  VideoSaveOwnedFile? _owned;
  Future<VideoSaveMatroskaOutputObservation>? _verification;
  Future<void>? _closing;
  bool _verifyStarted = false, _cancelled = false, _closed = false;
  Object? _revoked;
  bool get nativeOutcomeUnknown =>
      _native.values.any((n) => n.nativeOutcomeUnknown);
  List<Directory> get recoveryDirectories => List.unmodifiable(
    _native.values.map((n) => n.recoveryDirectory).whereType<Directory>(),
  );

  Never _fail(String code) => throw VideoSaveMatroskaOutputException(code);
  void _check() {
    if (_revoked != null) throw _revoked!;
    try {
      if (_cancelled || _closed) _fail('closed');
      checkCurrent();
      for (final input in _inputs) {
        input.checkCurrent();
      }
    } catch (error) {
      _revoked = error;
      rethrow;
    }
  }

  Future<void> _closeSource() async {
    final source = _source;
    if (source == null) return;
    await source.close();
    if (identical(_source, source)) _source = null;
  }

  Future<VideoSaveMatroskaInspection> _raw({
    Future<void> Function(VideoSaveMatroskaSample)? onSample,
  }) async {
    _check();
    final source = _source = await FileRASource.loadFile(
      File(_owned!.filePath),
    );
    try {
      _check();
      if (onSample == null) {
        return await VideoSaveMatroskaInspection.read(
          source,
          checkCurrent: _check,
        );
      }
      final walked = await VideoSaveMatroskaInspection.walkSamples(
        source,
        checkCurrent: _check,
        onSample: onSample,
      );
      _check();
      return walked.inspection;
    } finally {
      await _closeSource();
    }
  }

  Future<VideoSaveMatroskaOutputReady> _prepare() async {
    try {
      _check();
      if (_inputs.isEmpty ||
          _inputs.length > 2 ||
          _inputs.toSet().length != _inputs.length ||
          _inputs.where((i) => i.role == VideoSaveStreamRole.video).length !=
              1 ||
          _inputs.where((i) => i.role == VideoSaveStreamRole.audio).length >
              1 ||
          _inputs.any((i) => i.tracks.length != 1)) {
        _fail('tracks');
      }
      if (_inputs.fold<int>(0, (n, i) => n + i.track.sampleCount) > 1048576) {
        _fail('sample_limit');
      }
      _owned = await VideoSaveOwnedFile.seal(
        staging: staging,
        file: file,
        maxBytes: maxBytes,
        checkCurrent: _check,
      );
      _check();
      final raw = await _raw();
      _check();
      if (raw.tracks.length != _inputs.length ||
          raw.tracks.where((t) => t.type == 1).length != 1 ||
          raw.tracks.where((t) => t.type == 2).length > 1) {
        _fail('tracks');
      }
      final tracks = <VideoSaveStreamRole, VideoSaveMatroskaOutputTrack>{};
      for (final input in _inputs) {
        _check();
        final role = input.role;
        final track = raw.tracks.singleWhere(
          (t) => t.type == (role == VideoSaveStreamRole.video ? 1 : 2),
        );
        _configuration(input, track);
        final bytes = VideoSaveNativeInspection.stagingBudgetFor(
          input.track.sampleCount,
        );
        final reservation = _reservations[role] = await budget.reserve(
          bytes,
          checkCurrent: _check,
          stagingDirectory: staging,
        );
        _check();
        await reservation.write(bytes, () async {
          _check();
          final native = _native[role] = VideoSaveNativeInspection.start(
            staging: staging,
            file: File(_owned!.filePath),
            role: role,
            expectedPackets: input.track.sampleCount,
            maxReportBytes: VideoSaveNativeInspection.reportBudgetFor(
              input.track.sampleCount,
            ),
            checkCurrent: _check,
            executor: executor,
            workspaceOwner: workspaceOwner,
          );
          _reports[role] = await native.result;
          _check();
        });
        _check();
        final metadata = _reports[role]!.metadata;
        _metadata(input, track, metadata);
        if (tracks.values.any(
          (t) => t.nativeMetadata.streamIndex == metadata.streamIndex,
        )) {
          _fail('tracks');
        }
        tracks[role] = VideoSaveMatroskaOutputTrack._(input, track, metadata);
      }
      return VideoSaveMatroskaOutputReady._(this, _owned!, raw, tracks);
    } on FileSystemException {
      _check();
      _fail('unavailable');
    } finally {
      _prepared.complete();
    }
  }

  void _configuration(VideoSaveInputReady source, VideoSaveMatroskaTrack raw) {
    final input = source.track;
    if (raw.trackFields['FlagLacing'] != 0 ||
        (raw.trackFields['CodecDelay'] ?? 0) != 0 ||
        (raw.trackFields['SeekPreRoll'] ?? 0) != 0 ||
        (raw.trackFields['MaxBlockAdditionID'] ?? 0) != 0 ||
        input.recoveryRuns.isNotEmpty) {
      _fail('unsupported_configuration');
    }
    final expectedCodec = switch (input.expectedNativeCodec) {
      'h264' => 'V_MPEG4/ISO/AVC',
      'hevc' => 'V_MPEGH/ISO/HEVC',
      'av1' => 'V_AV1',
      'aac' => 'A_AAC',
      'flac' => 'A_FLAC',
      'eac3' => 'A_EAC3',
      _ => '',
    };
    if (raw.codecId != expectedCodec) _fail('configuration_mismatch');
    final video = input.videoConfiguration;
    final hash =
        video?.configurationSha256 ??
        input.aacConfiguration?.configurationSha256;
    if (hash != null) {
      if (raw.codecPrivate?.sha256Hex != hash) _fail('configuration_mismatch');
    } else if (input.flacConfiguration != null) {
      final bytes = raw.codecPrivate?.bytes;
      if (bytes == null ||
          bytes.length != 42 ||
          jsonEncode(bytes.sublist(0, 8)) !=
              jsonEncode([0x66, 0x4c, 0x61, 0x43, 0x80, 0, 0, 34])) {
        _fail('unsupported_flac_metadata');
      }
      if (sha256.convert(bytes.sublist(8)).toString() !=
          input.flacConfiguration!.streamInfoSha256) {
        _fail('configuration_mismatch');
      }
    } else if (input.eac3Configuration == null || raw.codecPrivate != null) {
      _fail('configuration_mismatch');
    }
    if (video != null) {
      if (raw.videoFields['PixelWidth'] != input.width ||
          raw.videoFields['PixelHeight'] != input.height) {
        _fail('configuration_mismatch');
      }
      if (raw.videoFields.entries.any(
        (e) => e.key.startsWith('PixelCrop') && e.value != 0,
      )) {
        _fail('unsupported_geometry');
      }
      _colour(source, raw);
      _mastering(source, raw);
      _dolby(source, raw);
    } else {
      if (raw.audioFloatFields['SamplingFrequency']?.value !=
              input.sampleRate ||
          raw.audioFields['Channels'] != input.channels ||
          raw.audioFloatFields.containsKey('OutputSamplingFrequency') ||
          raw.audioFields['BitDepth'] !=
              input.flacConfiguration?.bitsPerSample) {
        _fail('configuration_mismatch');
      }
    }
  }

  void _colour(VideoSaveInputReady source, VideoSaveMatroskaTrack raw) {
    final declared = source.track.videoConfiguration!.colorFields;
    final native = source.nativeMetadata;
    final expected = <String, int>{};
    void cicp(
      String name,
      String field,
      String? observed,
      Map<String, int> vocabulary,
    ) {
      final value =
          declared?[field] ?? (observed == null ? null : vocabulary[observed]);
      if (observed != null && !vocabulary.containsKey(observed)) {
        _fail('unsupported_hdr_metadata');
      }
      // The fixed writer omits CICP's explicit UNSPECIFIED code, not a value
      // interpreted as SDR. The observed output field must remain absent.
      if (value != null && value != 2) expected[name] = value;
    }

    cicp('MatrixCoefficients', 'matrix', native.colorSpace, {
      'gbr': 0,
      'bt709': 1,
      'fcc': 4,
      'bt470bg': 5,
      'smpte170m': 6,
      'smpte240m': 7,
      'ycgco': 8,
      'bt2020nc': 9,
      'bt2020c': 10,
      'smpte2085': 11,
      'chroma-derived-nc': 12,
      'chroma-derived-c': 13,
      'ictcp': 14,
      'ipt-c2': 15,
    });
    cicp('TransferCharacteristics', 'transfer', native.colorTransfer, {
      'bt709': 1,
      'bt470m': 4,
      'bt470bg': 5,
      'smpte170m': 6,
      'smpte240m': 7,
      'linear': 8,
      'log100': 9,
      'log316': 10,
      'iec61966-2-4': 11,
      'bt1361e': 12,
      'iec61966-2-1': 13,
      'bt2020-10': 14,
      'bt2020-12': 15,
      'smpte2084': 16,
      'smpte428': 17,
      'arib-std-b67': 18,
    });
    cicp('Primaries', 'primaries', native.colorPrimaries, {
      'bt709': 1,
      'bt470m': 4,
      'bt470bg': 5,
      'smpte170m': 6,
      'smpte240m': 7,
      'film': 8,
      'bt2020': 9,
      'smpte428': 10,
      'smpte431': 11,
      'smpte432': 12,
      'ebu3213': 22,
    });
    final full = declared?['fullRange'];
    final range = full == null
        ? {'tv': 1, 'pc': 2}[native.colorRange]
        : full + 1;
    if (range != null) expected['Range'] = range;
    final location = native.chromaLocation;
    if (location != null) {
      final siting = const {
        'left': (1, 2),
        'center': (2, 2),
        'topleft': (1, 1),
        'top': (2, 1),
      }[location];
      if (siting == null) _fail('unsupported_hdr_metadata');
      expected['ChromaSitingHorz'] = siting.$1;
      expected['ChromaSitingVert'] = siting.$2;
    }
    final light = source.track.videoConfiguration!.contentLightFields;
    if (light != null) {
      expected['MaxCLL'] = light['maxContentLightLevel']!;
      expected['MaxFALL'] = light['maxFrameAverageLightLevel']!;
    }
    final actual = raw.colourFields ?? const <String, int>{};
    if (actual.length != expected.length ||
        expected.entries.any((e) => actual[e.key] != e.value)) {
      _fail('hdr_mismatch');
    }
  }

  void _mastering(VideoSaveInputReady source, VideoSaveMatroskaTrack raw) {
    final original = source.track.videoConfiguration!.masteringDisplayFields;
    final target = raw.masteringFields;
    if (original == null) {
      if (target != null) _fail('hdr_mismatch');
      return;
    }
    if (target == null || target.length != 10) _fail('hdr_mismatch');
    const coordinates = {
      'PrimaryRChromaticityX': 'primary0X',
      'PrimaryRChromaticityY': 'primary0Y',
      'PrimaryGChromaticityX': 'primary1X',
      'PrimaryGChromaticityY': 'primary1Y',
      'PrimaryBChromaticityX': 'primary2X',
      'PrimaryBChromaticityY': 'primary2Y',
      'WhitePointChromaticityX': 'whiteX',
      'WhitePointChromaticityY': 'whiteY',
      'LuminanceMax': 'maxLuminance',
      'LuminanceMin': 'minLuminance',
    };
    for (final entry in coordinates.entries) {
      final denominator =
          original[entry.value == 'maxLuminance' ||
                  entry.value == 'minLuminance'
              ? '${entry.value}Denominator'
              : 'chromaticityDenominator'];
      final numerator = original[entry.value];
      if (numerator == null || denominator == null || denominator < 1) {
        _fail('unsupported_hdr_metadata');
      }
      final bits = ByteData(8)..setFloat64(0, numerator / denominator);
      final observed = target[entry.key];
      if (observed == null ||
          observed.width != 8 ||
          observed.rawBits != BigInt.from(bits.getUint64(0))) {
        _fail('hdr_mismatch');
      }
    }
  }

  void _dolby(VideoSaveInputReady source, VideoSaveMatroskaTrack raw) {
    final video = source.track.videoConfiguration!,
        declared = video.dolbyVisionFields;
    final mappings = raw.blockAdditionMappings;
    if (declared == null) {
      if (mappings.isNotEmpty) _fail('hdr_mismatch');
      return;
    }
    final profile = declared['profile'];
    if (!{5, 8, 9}.contains(profile) ||
        declared['enhancementLayerPresent'] != 0) {
      _fail('unsupported_hdr_metadata');
    }
    if (mappings.length != 1) _fail('hdr_mismatch');
    final mapping = mappings.single, type = profile == 5 ? 'dvcC' : 'dvvC';
    if (mapping.value != null ||
        mapping.name != null && mapping.name != 'Dolby Vision configuration') {
      _fail('unsupported_hdr_metadata');
    }
    if (mapping.type != (profile == 5 ? 0x64766343 : 0x64767643) ||
        mapping.extraData.sha256Hex != video.configurationHashes[type] ||
        mapping.dolbyVisionFields.length != declared.length ||
        declared.entries.any(
          (e) => mapping.dolbyVisionFields[e.key] != e.value,
        )) {
      _fail('hdr_mismatch');
    }
  }

  void _metadata(
    VideoSaveInputReady source,
    VideoSaveMatroskaTrack raw,
    VideoSaveNativeMetadata output,
  ) {
    final input = source.track, before = source.nativeMetadata;
    if (output.formatName != 'matroska,webm' ||
        output.totalStreams != _inputs.length ||
        output.role != source.role ||
        output.codecName != input.expectedNativeCodec ||
        int.parse(output.codecTag.substring(2), radix: 16) != 0 ||
        output.width != before.width ||
        output.height != before.height ||
        output.sampleRate != before.sampleRate ||
        output.channels != before.channels) {
      _fail('metadata_mismatch');
    }
    final expectedHash =
        input.videoConfiguration?.configurationSha256 ??
        input.aacConfiguration?.configurationSha256 ??
        input.flacConfiguration?.nativeExtradataSha256;
    if (expectedHash != null) {
      if (output.reportedExtraDataSha256 != expectedHash ||
          output.extraDataSize != before.extraDataSize) {
        _fail('metadata_mismatch');
      }
    } else if (output.reportedExtraDataSha256 != null ||
        output.extraDataSize != null && output.extraDataSize != 0) {
      _fail('metadata_mismatch');
    }
    if (jsonEncode(_scalars(before)) != jsonEncode(_scalars(output))) {
      _fail('metadata_mismatch');
    }
    if (source.role == VideoSaveStreamRole.video) {
      final order = switch (before.fieldOrder) {
        null => (null, null),
        'progressive' => (2, null),
        'tt' => (1, 1),
        'bb' => (1, 6),
        'tb' => (1, 9),
        'bt' => (1, 14),
        _ => throw const VideoSaveMatroskaOutputException(
          'unsupported_geometry',
        ),
      };
      if (raw.videoFields['FlagInterlaced'] != order.$1 ||
          raw.videoFields['FieldOrder'] != order.$2) {
        _fail('unsupported_geometry');
      }
      _aspect(source, raw, output);
    }
  }

  List<Object?> _scalars(VideoSaveNativeMetadata m) => [
    m.profile,
    m.pixelFormat,
    m.level,
    m.bitsPerSample,
    m.bitsPerRawSample,
    m.colorRange,
    m.colorSpace,
    m.colorPrimaries,
    m.colorTransfer,
    m.fieldOrder,
    m.chromaLocation,
  ];

  void _aspect(
    VideoSaveInputReady source,
    VideoSaveMatroskaTrack raw,
    VideoSaveNativeMetadata output,
  ) {
    final a = source.nativeMetadata.sampleAspectRatio,
        b = output.sampleAspectRatio;
    if (a == null || b == null) {
      _fail('aspect_unknown');
    }
    if (BigInt.from(a.numerator) * BigInt.from(b.denominator) !=
        BigInt.from(b.numerator) * BigInt.from(a.denominator)) {
      _fail('aspect_mismatch');
    }
    final fields = raw.videoFields;
    if (fields.entries.any(
      (e) => e.key.startsWith('PixelCrop') && e.value != 0,
    )) {
      _fail('unsupported_geometry');
    }
    final width = fields['DisplayWidth'],
        height = fields['DisplayHeight'],
        unit = fields['DisplayUnit'];
    if (width == null && height == null && unit == null) {
      if (a.numerator != a.denominator) _fail('aspect_unknown');
    } else if (width == null ||
        height == null ||
        !{null, 0, 3}.contains(unit) ||
        BigInt.from(width) *
                BigInt.from(source.track.height) *
                BigInt.from(a.denominator) !=
            BigInt.from(height) *
                BigInt.from(source.track.width) *
                BigInt.from(a.numerator)) {
      _fail('aspect_mismatch');
    }
  }

  Future<VideoSaveMatroskaOutputObservation> verify({
    FutureOr<void> Function(
      VideoSaveStreamRole,
      VideoSavePacket,
      VideoSaveMatroskaSample,
    )?
    onPacket,
  }) {
    if (_verifyStarted) {
      return Future.error(
        const VideoSaveMatroskaOutputException('verify_already_used'),
      );
    }
    _verifyStarted = true;
    final result = _verification = _verify(onPacket);
    result.ignore();
    return result;
  }

  Future<VideoSaveMatroskaOutputObservation> _verify(
    FutureOr<void> Function(
      VideoSaveStreamRole,
      VideoSavePacket,
      VideoSaveMatroskaSample,
    )?
    onPacket,
  ) async {
    Object? callbackFailure;
    StackTrace? callbackStack;
    try {
      _check();
      final prepared = await ready;
      _check();
      await prepared.owned.verify();
      _check();
      final accumulators = <VideoSaveStreamRole, VideoSavePacketAccumulator>{};
      final counts = <VideoSaveStreamRole, int>{};
      for (final entry in prepared.tracks.entries) {
        final role = entry.key, track = entry.value;
        _packets[role] = StreamIterator(_reports[role]!.packets());
        counts[role] = 0;
        accumulators[role] = VideoSavePacketAccumulator(
          expectedPackets: track.source.track.sampleCount,
          streamIndex: track.nativeMetadata.streamIndex,
          checkCurrent: _check,
        );
      }
      final second = await _raw(
        onSample: (sample) async {
          try {
            _check();
            final entry = prepared.tracks.entries.singleWhere(
              (e) => e.value.rawTrack.number == sample.trackNumber,
            );
            final role = entry.key,
                track = entry.value,
                packets = _packets[role]!;
            if (sample.index != counts[role] || !await packets.moveNext()) {
              _fail('packet_count');
            }
            _check();
            final packet = packets.current;
            if (packet.isCorrupt) _fail('packet_corrupt');
            if (packet.isDiscarded) _fail('packet_discarded');
            if (packet.ptsTicks == null ||
                packet.durationTicks == null ||
                packet.positionBytes == null) {
              _fail('packet_unknown');
            }
            final duration =
                sample.blockDurationTicks ??
                (track.rawTrack.trackFields['DefaultDuration'] == null
                    ? null
                    : track.rawTrack.trackFields['DefaultDuration']! ~/
                          sample.timestampScaleNanoseconds);
            // FFmpeg derives the duration of a FLAC frame when the writer
            // omits both Matroska durations. Copy comparison binds it to the
            // verified source frame's duration and identical payload.
            if (duration == null && track.rawTrack.codecId != 'A_FLAC') {
              _fail('duration_unknown');
            }
            if ((sample.discardPaddingNanoseconds ?? BigInt.zero) !=
                BigInt.zero) {
              _fail('unsupported_padding');
            }
            bool clock(BigInt ticks, int native) =>
                ticks *
                    BigInt.from(sample.timestampScaleNanoseconds) *
                    BigInt.from(track.nativeMetadata.timeBaseDenominator) ==
                BigInt.from(native) *
                    BigInt.from(track.nativeMetadata.timeBaseNumerator) *
                    BigInt.from(1000000000);
            if (packet.positionBytes != sample.blockPayloadOffset ||
                packet.sizeBytes != sample.frameSize ||
                packet.isKeyFrame != sample.keyframe ||
                !clock(sample.presentationTimestampTicks, packet.ptsTicks!) ||
                duration != null &&
                    !clock(BigInt.from(duration), packet.durationTicks!)) {
              _fail('packet_mismatch');
            }
            final actual = await prepared.owned.payloadSha256(
              sample.framePayloadOffset,
              sample.frameSize,
            );
            _check();
            if (actual != packet.reportedPayloadSha256) {
              _fail('payload_mismatch');
            }
            accumulators[role]!.add(packet);
            counts[role] = counts[role]! + 1;
            if (onPacket != null) {
              await onPacket(role, packet, sample);
              _check();
            }
          } catch (error, stack) {
            callbackFailure ??= error;
            callbackStack ??= stack;
            rethrow;
          }
        },
      );
      _check();
      if (_snapshot(prepared.rawMkv) != _snapshot(second)) {
        _fail('object_changed');
      }
      final observations =
          <VideoSaveStreamRole, VideoSaveMatroskaOutputTrackObservation>{};
      for (final entry in prepared.tracks.entries) {
        if (await _packets[entry.key]!.moveNext()) _fail('packet_count');
        _check();
        if (!_reports[entry.key]!.packetsVerified) _fail('packets_unverified');
        final evidence = accumulators[entry.key]!.finish();
        if (evidence.payloadBytes != entry.value.source.track.payloadBytes) {
          _fail('packet_mismatch');
        }
        observations[entry.key] = VideoSaveMatroskaOutputTrackObservation._(
          entry.value,
          evidence,
        );
      }
      await prepared.owned.verify();
      _check();
      return VideoSaveMatroskaOutputObservation._(prepared, observations);
    } catch (error) {
      _check();
      if (callbackFailure != null) {
        Error.throwWithStackTrace(callbackFailure!, callbackStack!);
      }
      if (error is FileSystemException) _fail('unavailable');
      rethrow;
    } finally {
      await _closePackets();
      await _closeSource();
    }
  }

  String _snapshot(VideoSaveMatroskaInspection raw) => jsonEncode([
    raw.length,
    raw.segmentFields,
    raw.segmentFloatFields.map(
      (k, v) => MapEntry(k, [v.width, '${v.rawBits}']),
    ),
    [
      for (final t in raw.tracks)
        [
          t.number,
          '${t.uid}',
          t.type,
          t.codecId,
          t.codecPrivate?.sha256Hex,
          t.videoFields,
          t.trackFields,
          t.textFields,
          t.audioFields,
          t.audioFloatFields.map(
            (k, v) => MapEntry(k, [v.width, '${v.rawBits}']),
          ),
          t.colourFields,
          t.masteringFields?.map(
            (k, v) => MapEntry(k, [v.width, '${v.rawBits}']),
          ),
          [
            for (final m in t.blockAdditionMappings)
              [
                m.value,
                m.name,
                m.type,
                m.extraData.sha256Hex,
                m.dolbyVisionFields,
              ],
          ],
        ],
    ],
  ]);

  Future<void> _closePackets() async {
    await Future.wait([
      for (final iterator in _packets.values) iterator.cancel(),
    ]);
    _packets.clear();
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _cancelled = true;
    final cancellations = [for (final owner in _native.values) owner.cancel()];
    for (final future in cancellations) {
      future.ignore();
    }
    await _prepared.future;
    try {
      await _verification;
    } catch (_) {
      /* original caller retains failure */
    }
    Object? failure;
    StackTrace? stack;
    Future<void> settle(Future<void> future) async {
      try {
        await future;
      } catch (error, trace) {
        failure ??= error;
        stack ??= trace;
      }
    }

    for (final future in cancellations) {
      await settle(future);
    }
    await settle(_closePackets());
    await settle(_closeSource());
    for (final entry in _reservations.entries) {
      try {
        await _native[entry.key]?.close();
        await entry.value.release();
      } catch (error, trace) {
        failure ??= error;
        stack ??= trace;
      }
    }
    if (failure != null) Error.throwWithStackTrace(failure!, stack!);
    _closed = true;
  }
}
