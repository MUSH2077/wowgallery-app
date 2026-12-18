import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min/log_redirection_strategy.dart';
import 'package:path/path.dart' as path;
import 'video_save_native_coordinator.dart';
import 'video_bounded_output.dart';

/// Host-only seam. Neither this executor nor command arguments cross the bridge.
abstract interface class VideoMuxExecutor {
  Future<VideoMuxExecution> start(List<String> arguments);
}

abstract interface class VideoMuxExecution {
  Future<int> get exitCode;
  Future<void> cancel();
}

/// Bounded host seam. This ID is cross-checked against the independently
/// observed native endpoint; a fake exit code cannot authorize adoption.
abstract interface class VideoBoundedMuxExecution implements VideoMuxExecution {
  int get sessionId;
}

class VideoMuxException implements Exception {
  const VideoMuxException(this.code);
  final String code;
  @override
  String toString() => 'VideoMuxException($code)';
}

/// A single local stream-copy operation. Publication belongs to the download
/// queue; cancelling this operation never deletes its input tracks.
class VideoMuxJob {
  VideoMuxJob._({
    required Directory staging,
    required File video,
    File? audio,
    required String videoCodec,
    String? audioCodec,
    required bool Function() isCurrent,
    required VideoMuxExecutor? executor,
  }) {
    result = _run(
      staging,
      video,
      audio,
      videoCodec,
      audioCodec,
      isCurrent,
      executor ?? _NativeMuxExecutor(() => _check(isCurrent)),
    );
  }

  factory VideoMuxJob.start({
    required Directory staging,
    required File video,
    File? audio,
    required String videoCodec,
    String? audioCodec,
    required bool Function() isCurrent,
    VideoMuxExecutor? executor,
  }) => VideoMuxJob._(
    staging: staging,
    video: video,
    audio: audio,
    videoCodec: videoCodec,
    audioCodec: audioCodec,
    isCurrent: isCurrent,
    executor: executor,
  );

  VideoMuxJob._bounded({
    required Directory staging,
    required File video,
    File? audio,
    required String videoCodec,
    String? audioCodec,
    required bool Function() isCurrent,
    required VideoBoundedOutputLease output,
    required int? mp4MovieTimescale,
    VideoMuxExecutor? executor,
  }) {
    _boundedOutput = output;
    _boundedCurrent = isCurrent;
    _boundedStaging = staging;
    _boundedNative = executor == null
        ? _NativeMuxExecutor(() => _check(isCurrent), output: output)
        : null;
    result = _runBounded(
      staging,
      video,
      audio,
      videoCodec,
      audioCodec,
      mp4MovieTimescale,
      isCurrent,
      executor ?? _boundedNative!,
    );
  }

  factory VideoMuxJob.startBounded({
    required Directory staging,
    required File video,
    File? audio,
    required String videoCodec,
    String? audioCodec,
    required bool Function() isCurrent,
    required VideoBoundedOutputLease output,
    Iterable<int> mp4TimelineScales = const [],
    VideoMuxExecutor? executor,
  }) => VideoMuxJob._bounded(
    staging: staging,
    video: video,
    audio: audio,
    videoCodec: videoCodec,
    audioCodec: audioCodec,
    isCurrent: isCurrent,
    output: output,
    mp4MovieTimescale: output.request.container == 'mp4'
        ? _movieTimescale(mp4TimelineScales)
        : null,
    executor: executor,
  );

  // movenc rounds edit durations up to the movie clock. Use a common
  // multiple so the output can represent each media and presentation tick.
  static int? _movieTimescale(Iterable<int> scales) {
    const max = 0x7fffffff; // FFmpeg declares movie_timescale as an int.
    int? scale;
    for (final value in scales) {
      if (value < 1 || value > max) return null;
      final multiple = (scale ?? 1) ~/ (scale ?? 1).gcd(value);
      if (multiple > max ~/ value) return null;
      scale = multiple * value;
    }
    return scale;
  }

  late final Future<File> result;
  VideoMuxExecution? _execution;
  bool _cancelled = false;
  bool _revoked = false;
  Future<void>? _cancellation;
  bool _nativeOutcomeUnknown = false;
  bool get nativeOutcomeUnknown => _nativeOutcomeUnknown;
  Directory? _recoveryDirectory;
  Directory? get recoveryDirectory => _recoveryDirectory;
  VideoBoundedOutputLease? _boundedOutput;
  bool Function()? _boundedCurrent;
  Directory? _boundedStaging;
  _NativeMuxExecutor? _boundedNative;
  int? _boundedSessionId;
  bool _boundedSettled = false, _reconciling = false;
  Timer? _boundedWatch;
  Future<void>? _revocation;

  Future<void> cancel() async {
    _cancelled = true;
    await _stopNative();
  }

  Future<void> _stopNative() async {
    Object? revocationError;
    if (_boundedOutput != null) {
      try {
        await (_revocation ??= _boundedOutput!
            .revoke()
            .then<void>((_) {})
            .timeout(const Duration(seconds: 30)));
      } catch (error) {
        revocationError = error;
      }
    }
    final execution = _execution;
    if (execution != null) {
      await (_cancellation ??= execution.cancel());
    }
    if (revocationError != null) throw revocationError;
  }

  /// Original in-memory attempt only; never creates or re-executes a session.
  /// Local settlement precedes fresh source checks, even after logout.
  Future<File> reconcileBoundedResult() async {
    if (_boundedOutput == null ||
        _recoveryDirectory == null ||
        (_boundedSessionId ?? _boundedNative?.boundedSessionId) == null ||
        _reconciling) {
      throw const VideoMuxException('reconciliation_unavailable');
    }
    _reconciling = true;
    try {
      return await _finishBounded();
    } finally {
      _reconciling = false;
    }
  }

  Future<File> _runBounded(
    Directory staging,
    File video,
    File? audio,
    String videoCodec,
    String? audioCodec,
    int? mp4MovieTimescale,
    bool Function() isCurrent,
    VideoMuxExecutor executor,
  ) async {
    final output = _boundedOutput!;
    Timer? watch;
    var startInvoked = false;
    void stop() {
      unawaited(_stopNative().then<void>((_) {}, onError: (Object _) {}));
    }

    try {
      _check(isCurrent);
      if (output.request.container != containerFor(videoCodec, audioCodec)) {
        throw const VideoMuxException('container_mismatch');
      }
      final root = await staging.resolveSymbolicLinks();
      _check(isCurrent);
      if (path.normalize(staging.absolute.path) != root ||
          path.dirname(path.dirname(output.lastReceipt.path)) != root ||
          await FileSystemEntity.type(staging.path, followLinks: false) !=
              FileSystemEntityType.directory) {
        throw const VideoMuxException('invalid_staging');
      }
      _check(isCurrent);
      Future<String> local(File file) async {
        _check(isCurrent);
        final type = await FileSystemEntity.type(file.path, followLinks: false);
        _check(isCurrent);
        if (type != FileSystemEntityType.file) {
          throw const VideoMuxException('invalid_input');
        }
        final resolved = await file.resolveSymbolicLinks();
        _check(isCurrent);
        final length = await file.length();
        _check(isCurrent);
        if (!path.isWithin(root, resolved) ||
            length == 0 ||
            resolved == output.lastReceipt.path) {
          throw const VideoMuxException('invalid_input');
        }
        return resolved;
      }

      final videoPath = await local(video),
          audioPath = audio == null ? null : await local(audio);
      if ((audio == null) != (audioCodec == null) || videoPath == audioPath) {
        throw const VideoMuxException('invalid_input');
      }
      final descriptor = output.nativeDescriptor;
      final arguments = <String>[
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'quiet',
        '-nostats',
        '-xerror',
        '-copyts',
        '-copytb',
        '1',
        '-n',
        // Match the MKV verifier's declared stream metadata. Stream analysis
        // otherwise adds inferred container fields such as chroma siting.
        if (output.request.container == 'mkv') '-nofind_stream_info',
        '-protocol_whitelist',
        'file',
        '-format_whitelist',
        'mov,matroska,webm',
        '-i',
        'file:$videoPath',
        if (audioPath != null) ...[
          '-protocol_whitelist',
          'file',
          '-format_whitelist',
          'mov,matroska,webm,flac,ogg,aac',
          '-i',
          'file:$audioPath',
        ],
        '-map',
        '0:v:0',
        if (audioPath != null) ...['-map', '1:a:0'] else '-an',
        '-map_metadata',
        '0',
        '-c',
        'copy',
        '-copyinkf',
        '-copypriorss',
        '1',
        '-avoid_negative_ts',
        'disabled',
        if (mp4MovieTimescale != null) ...[
          '-movie_timescale',
          mp4MovieTimescale.toString(),
        ],
        '-protocol_whitelist',
        'file,fd',
        '-f',
        output.request.container == 'mkv' ? 'matroska' : 'mp4',
        '-fd',
        descriptor.toString(),
        'fd:',
      ];
      _recoveryDirectory = File(output.lastReceipt.path).parent;
      watch = Timer.periodic(const Duration(milliseconds: 100), (_) {
        try {
          _check(isCurrent);
        } catch (_) {
          _revoked = _revoked || !_cancelled;
          stop();
        }
      });
      _boundedWatch = watch;
      startInvoked = true;
      _execution = await executor.start(List.unmodifiable(arguments));
      if (_execution is! VideoBoundedMuxExecution) {
        throw const VideoMuxException('native_session_missing');
      }
      _boundedSessionId = (_execution as VideoBoundedMuxExecution).sessionId;
      try {
        _check(isCurrent);
      } catch (_) {
        _revoked = _revoked || !_cancelled;
        stop();
      }
      // Even code zero here is not native authority: _finishBounded queries
      // the actually armed Java session through the separately owned endpoint.
      await _execution!.exitCode;
      return await _finishBounded();
    } catch (error) {
      _boundedSessionId ??= _boundedNative?.boundedSessionId;
      if (error is _UnsubmittedMux) {
        try {
          final closed = await output.close();
          _nativeOutcomeUnknown =
              closed.phase != 'closed' || !closed.proxyReleased;
        } catch (_) {
          _nativeOutcomeUnknown = true;
        }
        throw error.error;
      }
      if (startInvoked && !_boundedSettled) {
        _nativeOutcomeUnknown = true;
        stop();
      }
      rethrow;
    } finally {
      watch?.cancel();
      // All files and unknown ownership stay with the queue. No deletion or
      // rename is permitted by this endpoint's fixed-path binding.
    }
  }

  Future<File> _finishBounded() async {
    final output = _boundedOutput!;
    final id = _boundedSessionId ?? _boundedNative?.boundedSessionId;
    if (id == null) throw const VideoMuxException('native_outcome_unknown');
    final observed = await output.query();
    final code = observed.nativeReturnCode;
    if (observed.sessionId != id || code == null) {
      _nativeOutcomeUnknown = true;
      throw const VideoMuxException('native_outcome_unknown');
    }
    _boundedNative?.settleBounded(observed);
    _boundedWatch?.cancel();
    final closed = await output.close();
    if (closed.sessionId != id ||
        closed.nativeReturnCode != code ||
        closed.phase != 'closed' ||
        !closed.proxyReleased) {
      _nativeOutcomeUnknown = true;
      throw const VideoMuxException('native_outcome_unknown');
    }
    _boundedSettled = true;
    _nativeOutcomeUnknown = false;
    _check(_boundedCurrent!);
    if (code != 0) throw const VideoMuxException('merge_failed');
    if (closed.objectChanged || closed.sizeBytes == null) {
      throw const VideoMuxException('invalid_output');
    }
    final file = File(closed.path),
        root = await _boundedStaging!.resolveSymbolicLinks();
    _check(_boundedCurrent!);
    if (path.dirname(file.parent.path) != root ||
        await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
      throw const VideoMuxException('invalid_output');
    }
    _check(_boundedCurrent!);
    final resolved = await file.resolveSymbolicLinks();
    _check(_boundedCurrent!);
    final length = await file.length();
    _check(_boundedCurrent!);
    if (resolved != file.path ||
        length <= 0 ||
        length > output.request.limitBytes ||
        length != closed.sizeBytes) {
      throw const VideoMuxException('invalid_output');
    }
    return file;
  }

  void _check(bool Function() isCurrent) {
    if (_revoked || !isCurrent()) {
      _revoked = true;
      throw const VideoMuxException('auth_changed');
    }
    if (_cancelled) throw const VideoMuxException('cancelled');
  }

  Future<File> _run(
    Directory staging,
    File video,
    File? audio,
    String videoCodec,
    String? audioCodec,
    bool Function() isCurrent,
    VideoMuxExecutor executor,
  ) async {
    Directory? owned;
    Timer? watch;
    Object? cancellationError;
    var success = false;
    var startInvoked = false, nativeSettled = false;
    try {
      _check(isCurrent);
      final root = await staging.resolveSymbolicLinks();
      _check(isCurrent);
      Future<String> local(File file) async {
        if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
          throw const VideoMuxException('invalid_input');
        }
        final resolved = await file.resolveSymbolicLinks();
        if (!path.isWithin(root, resolved) || await file.length() == 0) {
          throw const VideoMuxException('invalid_input');
        }
        _check(isCurrent);
        return resolved;
      }

      final videoPath = await local(video);
      final audioPath = audio == null ? null : await local(audio);
      if ((audio == null) != (audioCodec == null) || videoPath == audioPath) {
        throw const VideoMuxException('invalid_input');
      }
      final extension = containerFor(videoCodec, audioCodec);
      owned = await Directory(root).createTemp('mux-');
      _recoveryDirectory = owned;
      _check(isCurrent);
      final partial = File(path.join(owned.path, 'partial.$extension'));
      final arguments = <String>[
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'quiet',
        '-nostats',
        '-xerror',
        '-copyts',
        '-copytb',
        '1',
        '-n',
        '-protocol_whitelist',
        'file',
        '-format_whitelist',
        'mov,matroska,webm',
        '-i',
        'file:$videoPath',
        if (audioPath != null) ...[
          '-protocol_whitelist',
          'file',
          '-format_whitelist',
          'mov,matroska,webm,flac,ogg,aac',
          '-i',
          'file:$audioPath',
        ],
        '-map',
        '0:v:0',
        if (audioPath != null) ...['-map', '1:a:0'] else '-an',
        '-map_metadata',
        '0',
        '-c',
        'copy',
        '-copyinkf',
        '-copypriorss',
        '1',
        '-avoid_negative_ts',
        'disabled',
        if (extension == 'mp4') ...['-movflags', '+faststart'],
        '-f',
        extension == 'mkv' ? 'matroska' : 'mp4',
        partial.path,
      ];
      startInvoked = true;
      _execution = await executor.start(List.unmodifiable(arguments));
      void stop() {
        unawaited(
          _stopNative().catchError((Object error) {
            cancellationError = error;
          }),
        );
      }

      if (_cancelled || !isCurrent()) {
        _revoked = !isCurrent();
        stop();
      }
      watch = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!isCurrent()) {
          _revoked = true;
          stop();
        }
      });
      final code = await _execution!.exitCode;
      nativeSettled = true;
      watch.cancel();
      // Cancellation acknowledges a request; only native completion permits
      // deleting its open output. A failed cancel must also wait for that exit.
      if (_cancellation != null) {
        try {
          await _cancellation;
        } catch (error) {
          cancellationError = error;
        }
      }
      if (cancellationError != null) {
        throw const VideoMuxException('cancel_failed');
      }
      _check(isCurrent);
      if (code != 0 || !await partial.exists() || await partial.length() == 0) {
        throw const VideoMuxException('merge_failed');
      }
      _check(isCurrent);
      final output = await partial.rename(
        path.join(owned.path, 'complete.$extension'),
      );
      _check(isCurrent);
      success = true;
      return output;
    } catch (error) {
      if (error is _UnsubmittedMux) throw error.error;
      if (startInvoked && !nativeSettled) _nativeOutcomeUnknown = true;
      rethrow;
    } finally {
      watch?.cancel();
      if (!success &&
          !_nativeOutcomeUnknown &&
          owned != null &&
          await owned.exists()) {
        await owned.delete(recursive: true);
      }
    }
  }

  static String containerFor(String video, String? audio) {
    final compatibleVideo = RegExp(
      r'^(avc1|avc3|hev1|hvc1|av01)(\.|$)',
    ).hasMatch(video);
    final compatibleAudio =
        audio == null ||
        audio.startsWith('mp4a.') ||
        audio == 'ac-3' ||
        audio == 'ec-3';
    if (compatibleVideo && compatibleAudio) return 'mp4';
    if (!RegExp(r'^[A-Za-z0-9_.-]{1,128}$').hasMatch(video) ||
        audio != null && !RegExp(r'^[A-Za-z0-9_.-]{1,128}$').hasMatch(audio)) {
      throw const VideoMuxException('invalid_codec');
    }
    return 'mkv';
  }
}

class _NativeMuxExecutor implements VideoMuxExecutor {
  _NativeMuxExecutor(this.checkCurrent, {this.output});
  final void Function() checkCurrent;
  final VideoBoundedOutputLease? output;
  VideoSaveNativeLease? _lease;
  int? boundedSessionId;
  void settleBounded(VideoBoundedOutputReceipt observed) {
    if (output == null ||
        observed.handle != output!.lastReceipt.handle ||
        observed.sessionId != boundedSessionId ||
        observed.nativeReturnCode == null) {
      throw const VideoMuxException('native_outcome_unknown');
    }
    _lease?.nativeSettled();
  }

  @override
  Future<VideoMuxExecution> start(List<String> arguments) async {
    late final VideoSaveNativeLease lease;
    try {
      lease = await VideoSaveNativeCoordinator.acquire(
        checkCurrent: checkCurrent,
      );
      _lease = lease;
    } catch (error) {
      throw _UnsubmittedMux(error);
    }
    late final FFmpegSession session;
    try {
      session = await FFmpegSession.create(
        arguments,
        null,
        null,
        null,
        LogRedirectionStrategy.neverPrintLogs,
      ).timeout(const Duration(seconds: 30));
    } catch (_) {
      lease.neverSubmitted();
      throw const _UnsubmittedMux(
        VideoMuxException('native_session_creation_failed'),
      );
    }
    late final int id;
    try {
      checkCurrent();
      final value = session.getSessionId();
      if (value == null ||
          output != null && (value <= 0 || value > 9007199254740991)) {
        throw const VideoMuxException('native_session_missing');
      }
      id = value;
    } catch (error) {
      lease.neverSubmitted();
      throw _UnsubmittedMux(error);
    }
    if (output != null) {
      boundedSessionId = id;
      // From the first arm attempt onward an unknown reply may mean that the
      // native manager retains an armed CREATED session. Do not release quiet.
      try {
        await output!.arm(id);
      } on VideoBoundedOutputArmNotInvoked catch (error) {
        if (!error.confirmsInvocation(output!, id)) rethrow;
        lease.neverSubmitted();
        throw _UnsubmittedMux(error.error);
      }
      checkCurrent();
    }
    // Synchronous platform execution is asynchronous to Dart. It also supplies
    // an awaited completion when the individual native session is cancelled.
    final completed = FFmpegKitConfig.ffmpegExecute(session).then((_) async {
      if (output != null) {
        final observed = await output!.query();
        if (observed.sessionId != id || observed.nativeReturnCode == null) {
          throw const VideoMuxException('native_outcome_unknown');
        }
        settleBounded(observed);
        return observed.nativeReturnCode!;
      }
      final code = (await session.getReturnCode())?.getValue();
      if (code == null) throw const VideoMuxException('native_outcome_unknown');
      lease.nativeSettled();
      return code;
    });
    completed.ignore();
    return _NativeMuxExecution(id, completed);
  }
}

class _UnsubmittedMux implements Exception {
  const _UnsubmittedMux(this.error);
  final Object error;
}

class _NativeMuxExecution implements VideoBoundedMuxExecution {
  _NativeMuxExecution(this.id, this.exitCode);
  final int id;
  @override
  int get sessionId => id;
  @override
  final Future<int> exitCode;
  @override
  Future<void> cancel() => FFmpegKit.cancel(id);
}
