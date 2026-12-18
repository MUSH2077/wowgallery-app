import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffprobe_session.dart';
import 'package:ffmpeg_kit_flutter_new_min/log_redirection_strategy.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;

import 'video_save_packet_report.dart';
import 'video_save_native_coordinator.dart';
import 'video_save_workspace.dart';

enum VideoSaveStreamRole { video, audio }

/// Host-only testing seam. Commands and local paths never cross the SDK bridge.
abstract interface class VideoSaveProbeExecutor {
  Future<VideoSaveProbeExecution> start(List<String> arguments);
}

abstract interface class VideoSaveProbeExecution {
  int get sessionId;
  Future<int> get exitCode;
  Future<void> cancel();
}

class VideoSaveNativeException implements Exception {
  const VideoSaveNativeException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveNativeException($code)';
}

/// A reported positive display ratio, with no inferred default or reduction.
class VideoSaveNativeRatio {
  const VideoSaveNativeRatio._(this.numerator, this.denominator);
  final int numerator, denominator;
}

/// Scalar observations only. The pinned wrapper disables stream side data, so
/// missing HDR metadata cannot establish that a stream has none.
class VideoSaveNativeMetadata {
  const VideoSaveNativeMetadata._({
    required this.streamIndex,
    required this.role,
    required this.codecName,
    required this.codecTag,
    required this.timeBaseNumerator,
    required this.timeBaseDenominator,
    required this.startTicks,
    required this.durationTicks,
    required this.width,
    required this.height,
    required this.sampleRate,
    required this.channels,
    required this.extraDataSize,
    required this.reportedExtraDataSha256,
    required this.totalStreams,
    required this.formatName,
    required this.profile,
    required this.pixelFormat,
    required this.level,
    required this.bitsPerSample,
    required this.bitsPerRawSample,
    required this.colorRange,
    required this.colorSpace,
    required this.colorPrimaries,
    required this.colorTransfer,
    required this.sampleAspectRatio,
    required this.fieldOrder,
    required this.chromaLocation,
  });
  final int streamIndex, timeBaseNumerator, timeBaseDenominator;
  final VideoSaveStreamRole role;
  final String codecName, codecTag;
  final int? startTicks, durationTicks, width, height, sampleRate, channels;
  final int? extraDataSize;
  final String? reportedExtraDataSha256;
  final int? totalStreams, level, bitsPerSample, bitsPerRawSample;
  final String? formatName, profile, pixelFormat;
  final String? colorRange, colorSpace, colorPrimaries, colorTransfer;
  final VideoSaveNativeRatio? sampleAspectRatio;
  final String? fieldOrder, chromaLocation;
  bool get streamSideDataObserved => false;
  bool get hdrSideDataSupported => false;

  static const fields =
      'index,codec_name,codec_type,codec_tag,time_base,start_pts,duration_ts,'
      'width,height,sample_rate,channels,extradata_size,extradata_hash,'
      'profile,level,pix_fmt,bits_per_raw_sample,bits_per_sample,'
      'color_range,color_space,color_primaries,color_transfer,'
      'sample_aspect_ratio,field_order,chroma_location';
  static const formatFields = 'nb_streams,format_name';
  static final _keys = fields.split(',').toSet();
  static final _formatKeys = formatFields.split(',').toSet();

  static Future<VideoSaveNativeMetadata> _read(
    File file,
    VideoSaveStreamRole role,
    void Function() checkCurrent,
  ) async {
    final values = <String, String>{};
    final format = <String, String>{};
    await for (final line in VideoSavePacketReport.readFlatLines(
      file.openRead(),
      checkCurrent: checkCurrent,
      maxBytes: VideoSaveNativeInspection.metadataMaxBytes,
    )) {
      final streamMatch = RegExp(
        r'^streams\.stream\.0\.([a-z_]+)=(.+)$',
      ).firstMatch(line);
      final formatMatch = RegExp(r'^format\.([a-z_]+)=(.+)$').firstMatch(line);
      final match = streamMatch ?? formatMatch;
      final target = streamMatch != null ? values : format;
      final keys = streamMatch != null ? _keys : _formatKeys;
      if (match == null ||
          !keys.contains(match[1]) ||
          target.containsKey(match[1])) {
        throw const VideoSaveNativeException('metadata_structure');
      }
      target[match[1]!] = VideoSavePacketReport.flatValue(match[2]!);
    }
    int? number(String key, {bool signed = false}) {
      final raw = values[key];
      if (raw == null || raw == 'N/A') return null;
      if (!RegExp(r'^-?(?:0|[1-9][0-9]{0,15})$').hasMatch(raw)) {
        throw const VideoSaveNativeException('metadata_structure');
      }
      final value = int.tryParse(raw);
      if (value == null ||
          value.abs() > 9007199254740991 ||
          !signed && value < 0) {
        throw const VideoSaveNativeException('metadata_bounds');
      }
      return value;
    }

    final index = number('index');
    final codec = values['codec_name'];
    final tag = values['codec_tag'];
    final timeBase = values['time_base']?.split('/');
    final numerator = timeBase?.length == 2 ? int.tryParse(timeBase![0]) : null;
    final denominator = timeBase?.length == 2
        ? int.tryParse(timeBase![1])
        : null;
    if (index == null ||
        index > 1024 ||
        values['codec_type'] != role.name ||
        codec == null ||
        !RegExp(r'^[a-zA-Z0-9_]{1,32}$').hasMatch(codec) ||
        tag == null ||
        !RegExp(r'^0x[0-9a-fA-F]{4,8}$').hasMatch(tag) ||
        numerator == null ||
        numerator < 1 ||
        numerator > 2147483647 ||
        denominator == null ||
        denominator < 1 ||
        denominator > 2147483647) {
      throw const VideoSaveNativeException('metadata_structure');
    }
    final extraSize = number('extradata_size');
    final extraHash = values['extradata_hash'];
    if (extraHash != null &&
            !RegExp(r'^SHA256:[0-9a-fA-F]{64}$').hasMatch(extraHash) ||
        extraSize != null && extraSize > 0 && extraHash == null) {
      throw const VideoSaveNativeException('metadata_structure');
    }
    final total = format['nb_streams'];
    final formatName = format['format_name'];
    int? totalStreams;
    if (format.isNotEmpty) {
      if (format.length != 2 ||
          total == null ||
          !RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(total) ||
          !{'mov,mp4,m4a,3gp,3g2,mj2', 'matroska,webm'}.contains(formatName)) {
        throw const VideoSaveNativeException('metadata_structure');
      }
      totalStreams = int.parse(total);
      if (totalStreams > 4294967295 || index >= totalStreams) {
        throw const VideoSaveNativeException('metadata_bounds');
      }
    }
    String? text(String key, RegExp grammar) {
      final raw = values[key];
      if (raw == null || {'N/A', 'unknown', 'unspecified'}.contains(raw)) {
        return null;
      }
      if (!grammar.hasMatch(raw)) {
        throw const VideoSaveNativeException('metadata_structure');
      }
      return raw;
    }

    String? named(String key, Set<String> choices) {
      final raw = text(key, RegExp(r'^[a-z0-9-]{1,32}$'));
      if (raw != null && !choices.contains(raw)) {
        throw const VideoSaveNativeException('unsupported_metadata_value');
      }
      return raw;
    }

    int? boundedNumber(String key, {bool level = false}) {
      final value = number(key, signed: level);
      if (value == null || !level && value == 0 || level && value == -99) {
        return null;
      }
      if (value < 0 || value > 2147483647) {
        throw const VideoSaveNativeException('metadata_bounds');
      }
      return value;
    }

    VideoSaveNativeRatio? aspectRatio() {
      final raw = values['sample_aspect_ratio'];
      if (raw == null || raw == 'N/A') return null;
      final match = RegExp(
        r'^([1-9][0-9]{0,9}):([1-9][0-9]{0,9})$',
      ).firstMatch(raw);
      if (match == null) {
        throw const VideoSaveNativeException('metadata_structure');
      }
      final n = int.parse(match[1]!);
      final d = int.parse(match[2]!);
      if (n > 2147483647 || d > 2147483647) {
        throw const VideoSaveNativeException('metadata_bounds');
      }
      return VideoSaveNativeRatio._(n, d);
    }

    checkCurrent();
    return VideoSaveNativeMetadata._(
      streamIndex: index,
      role: role,
      codecName: codec,
      codecTag: tag,
      timeBaseNumerator: numerator,
      timeBaseDenominator: denominator,
      startTicks: number('start_pts', signed: true),
      durationTicks: number('duration_ts'),
      width: number('width'),
      height: number('height'),
      sampleRate: number('sample_rate'),
      channels: number('channels'),
      extraDataSize: extraSize,
      reportedExtraDataSha256: extraHash?.substring(7).toLowerCase(),
      totalStreams: totalStreams,
      formatName: formatName,
      profile: text('profile', RegExp(r'^[A-Za-z0-9 .:/+_-]{1,48}$')),
      pixelFormat: text('pix_fmt', RegExp(r'^[a-zA-Z0-9_]{1,32}$')),
      level: boundedNumber('level', level: true),
      bitsPerSample: boundedNumber('bits_per_sample'),
      bitsPerRawSample: boundedNumber('bits_per_raw_sample'),
      colorRange: named('color_range', {'tv', 'pc'}),
      colorSpace: named('color_space', {
        'gbr',
        'bt709',
        'fcc',
        'bt470bg',
        'smpte170m',
        'smpte240m',
        'ycgco',
        'bt2020nc',
        'bt2020c',
        'smpte2085',
        'chroma-derived-nc',
        'chroma-derived-c',
        'ictcp',
        'ipt-c2',
        'ycgco-re',
        'ycgco-ro',
        'reserved',
      }),
      colorPrimaries: named('color_primaries', {
        'bt709',
        'bt470m',
        'bt470bg',
        'smpte170m',
        'smpte240m',
        'film',
        'bt2020',
        'smpte428',
        'smpte431',
        'smpte432',
        'ebu3213',
        'reserved',
      }),
      colorTransfer: named('color_transfer', {
        'bt709',
        'bt470m',
        'bt470bg',
        'smpte170m',
        'smpte240m',
        'linear',
        'log100',
        'log316',
        'iec61966-2-4',
        'bt1361e',
        'iec61966-2-1',
        'bt2020-10',
        'bt2020-12',
        'smpte2084',
        'smpte428',
        'arib-std-b67',
        'reserved',
      }),
      sampleAspectRatio: aspectRatio(),
      fieldOrder: named('field_order', {'progressive', 'tt', 'bb', 'tb', 'bt'}),
      chromaLocation: named('chroma_location', {
        'left',
        'center',
        'topleft',
        'top',
        'bottomleft',
        'bottom',
      }),
    );
  }
}

/// Report files are already closed by the native producer. Consume the entire
/// packet stream before using its coverage; cancelling a reader is no proof.
class VideoSaveNativeReport {
  VideoSaveNativeReport._(this._owner, this.metadata, this._packets);
  final VideoSaveNativeInspection _owner;
  final File _packets;
  final VideoSaveNativeMetadata metadata;
  bool _reading = false, _started = false, _verified = false;
  bool get packetSideDataObserved => false;

  /// This is report framing/count coverage only, not independent payload or
  /// clear-media verification. A revoked owner cannot reuse this completion.
  bool get packetsVerified {
    _owner._check();
    return _verified;
  }

  int get producerMaxBytes => _owner.producerMaxBytes;

  Stream<VideoSavePacket> packets() async* {
    _owner._check();
    if (_started) throw const VideoSaveNativeException('reader_already_used');
    _started = _reading = true;
    var count = 0;
    try {
      await for (final packet in VideoSavePacketReport.readFlat(
        _packets.openRead(),
        checkCurrent: _owner._check,
        maxPackets: _owner.expectedPackets + 1,
        maxBytes:
            (_owner.expectedPackets + 1) *
            VideoSaveNativeInspection.packetMaxBytes,
      )) {
        if (++count > _owner.expectedPackets ||
            packet.streamIndex != metadata.streamIndex) {
          throw const VideoSaveNativeException('packet_count_or_stream');
        }
        _owner._check();
        yield packet;
        _owner._check();
      }
      if (count != _owner.expectedPackets) {
        throw const VideoSaveNativeException('packet_count_or_stream');
      }
      await _owner._validateInput();
      _owner._check();
      _verified = true;
    } finally {
      _reading = false;
    }
  }
}

/// The caller first seals and hashes its owned complete input and obtains N
/// from whole-file validation. This probe neither seals bytes nor grants saving
/// or absence of encryption. Rebind the whole-object hash before accepting it.
class VideoSaveNativeInspection {
  VideoSaveNativeInspection._({
    required this.staging,
    required this.file,
    required this.role,
    required this.expectedPackets,
    required this.maxReportBytes,
    required this.checkCurrent,
    required this.executor,
    this.workspaceOwner,
  }) {
    result = _run();
  }

  static VideoSaveNativeInspection start({
    required Directory staging,
    required File file,
    required VideoSaveStreamRole role,
    required int expectedPackets,
    required int maxReportBytes,
    required void Function() checkCurrent,
    VideoSaveProbeExecutor? executor,
    VideoSaveNativeInspectionOwner? workspaceOwner,
  }) => VideoSaveNativeInspection._(
    staging: staging,
    file: file,
    role: role,
    expectedPackets: expectedPackets,
    maxReportBytes: maxReportBytes,
    checkCurrent: checkCurrent,
    executor: executor,
    workspaceOwner: workspaceOwner,
  );

  static const maxExpectedPackets = VideoSaveNativeInspectionOwner.maxPackets;
  static const packetMaxBytes = VideoSaveNativeInspectionOwner.packetBytes;
  static const metadataMaxBytes = VideoSaveNativeInspectionOwner.metadataBytes;
  static const journalReserveBytes =
      VideoSaveNativeInspectionOwner.journalBytes;

  /// Reserve these bytes in the caller's independent video staging budget
  /// before starting native work. The extra packet detects underreported N.
  static int reportBudgetFor(int expectedPackets) {
    if (expectedPackets < 1 || expectedPackets > maxExpectedPackets) {
      throw const VideoSaveNativeException('unsupported_budget');
    }
    return metadataMaxBytes + (expectedPackets + 1) * packetMaxBytes;
  }

  static int stagingBudgetFor(int expectedPackets) =>
      reportBudgetFor(expectedPackets) + journalReserveBytes;
  final Directory staging;
  final File file;
  final VideoSaveStreamRole role;
  final int expectedPackets, maxReportBytes;
  final void Function() checkCurrent;
  final VideoSaveProbeExecutor? executor;
  final VideoSaveNativeInspectionOwner? workspaceOwner;
  VideoSaveNativeInspectionScope? _ownership;
  String? _journalExpected;
  late final Future<VideoSaveNativeReport> result;
  int get producerMaxBytes => reportBudgetFor(expectedPackets);
  int get requiredStagingBytes => producerMaxBytes + journalReserveBytes;
  Directory? get recoveryDirectory => _owned;
  bool get nativeOutcomeUnknown => _unknown;
  final _finished = Completer<void>();
  Directory? _owned;
  File? _journal;
  String? _input;
  String? _root;
  FileStat? _inputStat;
  VideoSaveProbeExecution? _execution;
  Future<void>? _cancellation;
  Future<void>? _closing;
  VideoSaveNativeReport? _report;
  bool _cancelled = false, _closed = false, _unknown = false;
  Object? _revoked;

  void _check() {
    if (_revoked != null) throw _revoked!;
    if (_unknown) {
      throw const VideoSaveNativeException('native_outcome_unknown');
    }
    if (_cancelled || _closed) {
      throw const VideoSaveNativeException('cancelled');
    }
    try {
      checkCurrent();
    } catch (error) {
      _revoked = error;
      rethrow;
    }
  }

  Future<void> _writePhase(String phase) async {
    final scope = _ownership;
    if (scope != null) await scope.verifyForWrite(_journalExpected);
    scope?.checkWriteLease();
    final encoded = jsonEncode({
      'schema': scope == null ? 1 : 2,
      if (scope != null) 'owner': scope.toPrivateJson(),
      'phase': phase,
      'expectedPackets': expectedPackets,
      'role': role.name,
      'producerMaxBytes': producerMaxBytes,
      if (_execution != null) 'sessionId': _execution!.sessionId,
    });
    if (scope != null && utf8.encode(encoded).length > journalReserveBytes) {
      throw const VideoSaveNativeException('journal_bounds');
    }
    await _journal!.writeAsString(encoded, flush: true);
    _journalExpected = encoded;
    scope?.checkWriteLease();
    if (scope != null) await scope.verifyForWrite(encoded);
  }

  Future<void> _requestCancel() async {
    final execution = _execution;
    if (execution != null) {
      await (_cancellation ??= execution.cancel().timeout(
        const Duration(seconds: 15),
      ));
    }
  }

  /// Acknowledgement alone never releases the report directory. Both normal
  /// completion and cancellation settle through [_run] before this returns.
  Future<void> cancel() async {
    _cancelled = true;
    try {
      await _requestCancel();
    } catch (_) {
      /* _run records the outcome. */
    }
    await _finished.future;
  }

  /// A caller cancelling a packet subscription must await its cancellation
  /// first. Refuse deletion while an owned Dart reader is still suspended.
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    await cancel();
    if (_report?._reading ?? false) {
      _closing = null;
      throw const VideoSaveNativeException('reader_active');
    }
    _closed = true;
    if (_unknown) {
      throw const VideoSaveNativeException('native_outcome_unknown');
    }
    try {
      await _removeOwned();
    } catch (_) {
      if (_ownership != null) _closing = null;
      rethrow;
    }
  }

  Future<void> _removeOwned() async {
    final owned = _owned;
    if (owned == null) return;
    final type = await FileSystemEntity.type(owned.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    if (type != FileSystemEntityType.directory ||
        !path.equals(await Directory(_root!).resolveSymbolicLinks(), _root!) ||
        !path.equals(await owned.resolveSymbolicLinks(), owned.path) ||
        !path.isWithin(_root!, owned.path)) {
      throw const VideoSaveNativeException('cleanup_path_changed');
    }
    final scope = _ownership;
    if (scope != null) {
      final expected = _journalExpected;
      if (expected == null) {
        throw const VideoSaveNativeException('cleanup_path_changed');
      }
      Future<Map<String, FileStat>> snapshot() async {
        await scope.verifyForRemoval(expected);
        final result = <String, FileStat>{};
        await for (final item in owned.list(followLinks: false)) {
          final name = path.basename(item.path), stat = await item.stat();
          final bound = name == 'state.json'
              ? journalReserveBytes
              : name == 'stream.txt'
              ? metadataMaxBytes
              : name == 'packets.txt'
              ? (expectedPackets + 1) * packetMaxBytes
              : -1;
          if (stat.type != FileSystemEntityType.file ||
              stat.size < 0 ||
              stat.size > bound) {
            throw const VideoSaveNativeException('cleanup_path_changed');
          }
          result[name] = stat;
        }
        return result;
      }

      bool same(FileStat a, FileStat b) =>
          a.type == b.type &&
          a.size == b.size &&
          a.modified == b.modified &&
          a.changed == b.changed &&
          a.mode == b.mode;
      final before = await snapshot(), after = await snapshot();
      if (before.length != after.length ||
          before.entries.any(
            (entry) =>
                !after.containsKey(entry.key) ||
                !same(entry.value, after[entry.key]!),
          )) {
        throw const VideoSaveNativeException('cleanup_path_changed');
      }
      for (final name in ['stream.txt', 'packets.txt', 'state.json']) {
        final original = before[name];
        if (original == null) continue;
        await scope.verifyForRemoval(expected);
        final file = File(path.join(owned.path, name));
        if (!same(original, await file.stat())) {
          throw const VideoSaveNativeException('cleanup_path_changed');
        }
        await file.delete();
      }
      await scope.verifyEmptyForRemoval();
      await owned.delete();
      return;
    }
    if (workspaceOwner != null) {
      throw const VideoSaveNativeException('cleanup_path_changed');
    }
    await owned.delete(recursive: true);
  }

  Future<String> _canonical(String supplied, FileSystemEntityType type) async {
    _check();
    final normalized = path.normalize(path.absolute(supplied));
    final actualType = await FileSystemEntity.type(
      normalized,
      followLinks: false,
    );
    _check();
    if (actualType != type) {
      throw const VideoSaveNativeException('invalid_input');
    }
    final resolved = type == FileSystemEntityType.file
        ? await File(normalized).resolveSymbolicLinks()
        : await Directory(normalized).resolveSymbolicLinks();
    _check();
    if (!path.equals(normalized, resolved)) {
      throw const VideoSaveNativeException('invalid_input');
    }
    return resolved;
  }

  Future<void> _validateInput() async {
    final current = await _canonical(file.path, FileSystemEntityType.file);
    final stat = await File(current).stat();
    _check();
    if (current != _input ||
        stat.size != _inputStat!.size ||
        stat.modified != _inputStat!.modified) {
      throw const VideoSaveNativeException('input_changed');
    }
  }

  Future<void> _probe(
    List<String> arguments,
    File output,
    int outputBound,
  ) async {
    _check();
    await _validateInput();
    _check();
    final native = executor == null ? _NativeProbeExecutor(_check) : null;
    await _writePhase('waiting_native');
    _check();
    // Queue time belongs to the preceding native operation. A session creation
    // deadline starts only after this job actually holds the shared lease.
    await native?.waitForLease();
    var completed = false;
    var startInvoked = false;
    Timer? watch;
    try {
      await _writePhase('starting');
      _check();
      // An exception/timeout does not prove the platform failed to start. A
      // late returned execution receives cancellation; its files stay retained.
      startInvoked = true;
      final starting = (executor ?? native!).start(
        List.unmodifiable(arguments),
      );
      unawaited(
        starting.then<void>((execution) async {
          if (_unknown) {
            execution.exitCode.ignore();
            try {
              await execution.cancel();
            } catch (_) {}
          }
        }, onError: (Object _) {}),
      );
      _execution = await (native == null
          ? starting.timeout(const Duration(seconds: 30))
          : starting);
      final nativeExit = _execution!.exitCode;
      nativeExit.ignore();
      _cancellation = null;
      await _writePhase('running');
      void stopIfRevoked() {
        try {
          _check();
        } catch (_) {
          unawaited(_requestCancel().catchError((Object _) {}));
        }
      }

      stopIfRevoked();
      watch = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => stopIfRevoked(),
      );
      final code = await nativeExit.timeout(const Duration(minutes: 20));
      completed = true;
      watch.cancel();
      if (_cancellation != null) {
        try {
          await _cancellation;
        } catch (_) {
          throw const VideoSaveNativeException('cancel_failed');
        }
      }
      await _writePhase('native_completed');
      _check();
      if (code != 0) throw const VideoSaveNativeException('probe_failed');
      final outputPath = await _canonical(
        output.path,
        FileSystemEntityType.file,
      );
      if (!path.isWithin(_owned!.path, outputPath)) {
        throw const VideoSaveNativeException('invalid_output');
      }
      final size = await output.length();
      _check();
      if (size < 1 || size > outputBound) {
        throw const VideoSaveNativeException('output_bounds');
      }
      await _validateInput();
    } catch (error) {
      if (!startInvoked) native?.neverSubmitted();
      if (error is _UnsubmittedProbe) {
        await _writePhase('native_not_submitted');
        throw error.error;
      }
      if (!completed && startInvoked) {
        _unknown = true;
        try {
          await _requestCancel();
        } catch (_) {}
        await _writePhase('native_outcome_unknown');
      }
      rethrow;
    } finally {
      watch?.cancel();
      _execution = null;
      _cancellation = null;
    }
  }

  Future<VideoSaveNativeReport> _run() async {
    var success = false;
    try {
      _check();
      if (expectedPackets < 1 ||
          expectedPackets > maxExpectedPackets ||
          maxReportBytes < producerMaxBytes ||
          maxReportBytes > 1073741824) {
        throw const VideoSaveNativeException('unsupported_budget');
      }
      final root = await _canonical(
        staging.path,
        FileSystemEntityType.directory,
      );
      _root = root;
      _input = await _canonical(file.path, FileSystemEntityType.file);
      if (!path.isWithin(root, _input!)) {
        throw const VideoSaveNativeException('invalid_input');
      }
      _inputStat = await File(_input!).stat();
      _check();
      if (_inputStat!.size < 1) {
        throw const VideoSaveNativeException('invalid_input');
      }
      final binding = await workspaceOwner?.bind(
        staging: Directory(root),
        input: File(_input!),
        checkCurrent: _check,
      );
      _check();
      _owned = await Directory(root).createTemp('native-inspection-');
      _journal = File(path.join(_owned!.path, 'state.json'));
      _ownership = binding?.forReport(_owned!);
      if (_ownership != null) await _writePhase('owned');
      _check();
      final metadata = File(path.join(_owned!.path, 'stream.txt'));
      final packets = File(path.join(_owned!.path, 'packets.txt'));
      List<String> command(List<String> selection, File output) => [
        '-v',
        'quiet',
        '-hide_banner',
        '-nofind_stream_info',
        '-protocol_whitelist',
        'file',
        '-format_whitelist',
        'mov,matroska,webm',
        '-select_streams',
        role == VideoSaveStreamRole.video ? 'v:0' : 'a:0',
        ...selection,
        '-show_optional_fields',
        'always',
        '-of',
        'flat=hierarchical=1',
        '-o',
        output.path,
        'file:$_input',
      ];
      await _probe(
        command([
          // Only explicit entries activate their parent sections. Broad show
          // switches recursively enable arbitrary child tags/side data; later
          // show_entries does not clear those inherited child selections.
          '-show_data_hash',
          'sha256',
          '-show_entries',
          'stream=${VideoSaveNativeMetadata.fields}:format=${VideoSaveNativeMetadata.formatFields}',
        ], metadata),
        metadata,
        metadataMaxBytes,
      );
      final parsed = await VideoSaveNativeMetadata._read(
        metadata,
        role,
        _check,
      );
      _check();
      await _probe(
        command([
          '-read_intervals',
          '%+#${expectedPackets + 1}',
          '-show_data_hash',
          'sha256',
          '-show_entries',
          'packet=stream_index,pts,dts,duration,size,pos,flags,data_hash',
        ], packets),
        packets,
        (expectedPackets + 1) * packetMaxBytes,
      );
      _check();
      _report = VideoSaveNativeReport._(this, parsed, packets);
      success = true;
      return _report!;
    } finally {
      try {
        if (!success && !_unknown) await _removeOwned();
      } finally {
        _finished.complete();
      }
    }
  }
}

class _NativeProbeExecutor implements VideoSaveProbeExecutor {
  static const _local = MethodChannel('io.wowgallery.wowgallery/local_storage');
  _NativeProbeExecutor(this.checkCurrent);
  final void Function() checkCurrent;
  VideoSaveNativeLease? _lease;
  Future<void> waitForLease() async {
    _lease = await VideoSaveNativeCoordinator.acquire(
      checkCurrent: checkCurrent,
    );
  }

  void neverSubmitted() => _lease?.neverSubmitted();
  @override
  Future<VideoSaveProbeExecution> start(List<String> arguments) async {
    final lease = _lease;
    if (lease == null) {
      throw const _UnsubmittedProbe(
        VideoSaveNativeException('native_lease_missing'),
      );
    }
    late final FFprobeSession session;
    try {
      session = await FFprobeSession.create(
        arguments,
        null,
        null,
        LogRedirectionStrategy.neverPrintLogs,
      ).timeout(const Duration(seconds: 30));
    } catch (_) {
      lease.neverSubmitted();
      throw const _UnsubmittedProbe(
        VideoSaveNativeException('native_session_creation_failed'),
      );
    }
    late final int id;
    try {
      checkCurrent();
      final value = session.getSessionId();
      if (value == null) {
        throw const VideoSaveNativeException('native_session_missing');
      }
      id = value;
    } catch (error) {
      lease.neverSubmitted();
      throw _UnsubmittedProbe(error);
    }
    final completed = _execute(session, id).then((code) {
      if (code == null) {
        throw const VideoSaveNativeException('native_outcome_unknown');
      }
      lease.nativeSettled();
      return code;
    });
    completed.ignore();
    return _NativeProbeExecution(id, completed);
  }

  Future<int?> _execute(FFprobeSession session, int id) async {
    if (Platform.isAndroid) {
      return _local.invokeMethod<int>('executeVideoSaveProbe', id);
    }
    await FFmpegKitConfig.ffprobeExecute(session);
    return (await session.getReturnCode())?.getValue();
  }
}

class _UnsubmittedProbe implements Exception {
  const _UnsubmittedProbe(this.error);
  final Object error;
}

class _NativeProbeExecution implements VideoSaveProbeExecution {
  _NativeProbeExecution(this.sessionId, this.exitCode);
  @override
  final int sessionId;
  @override
  final Future<int> exitCode;
  @override
  Future<void> cancel() => FFmpegKit.cancel(sessionId);
}
