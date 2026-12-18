import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:flutter/services.dart';
import '../core/local_write_queue.dart';

import 'host_native_process_identity.dart';
import 'lossless_video_mux.dart';
import 'plugin_runtime.dart';
import 'source_registry.dart';
import 'video_bounded_output.dart';
import 'video_publication.dart';
import 'video_save_copy_inspection.dart';
import 'video_save_duration.dart';
import 'video_save_input_inspection.dart';
import 'video_save_iso_structure.dart';
import 'video_save_native_inspection.dart';
import 'video_save_matroska.dart';
import 'video_save_matroska_copy_inspection.dart';
import 'video_save_matroska_output_inspection.dart';
import 'video_save_owned_file.dart';
import 'video_save_packet_report.dart';
import 'video_save_publication_controller.dart';
import 'video_save_selection.dart';
import 'video_save_staging_budget.dart';
import 'video_save_storage.dart';
import 'video_save_task_state.dart';
import 'video_save_verified_mp4.dart';
import 'video_save_workspace.dart';

class VideoSaveExecutionException implements Exception {
  const VideoSaveExecutionException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveExecutionException($code)';
}

// Closed codes only. Exception messages may contain private paths or locators.
String? videoSaveFailureCode(Object error) {
  final code = switch (error) {
    VideoSaveExecutionException(:final code) ||
    VideoSaveWorkspaceException(:final code) ||
    VideoSaveTaskRecoveryException(:final code) ||
    VideoSaveStorageException(:final code) ||
    VideoSaveDurationException(:final code) ||
    VideoSaveIsoException(:final code) ||
    VideoSaveInputException(:final code) ||
    VideoSaveNativeException(:final code) ||
    VideoSaveCopyException(:final code) ||
    VideoSaveMatroskaException(:final code) ||
    VideoSaveMatroskaCopyException(:final code) ||
    VideoSaveMatroskaOutputException(:final code) ||
    VideoSaveOwnedFileException(:final code) ||
    VideoSavePacketException(:final code) ||
    VideoSaveVerificationException(:final code) ||
    VideoMuxException(:final code) ||
    VideoBoundedOutputException(:final code) ||
    VideoPublicationException(:final code) ||
    PluginExecutionException(:final code) ||
    PlatformException(:final code) => code,
    _ => null,
  };
  return code != null && RegExp(r'^[a-zA-Z0-9_]{1,64}$').hasMatch(code)
      ? code
      : null;
}

/// One host-owned private video budget, shared by the queue's executions. The
/// application obtains root from VideoPublicationBridge.stagingRoot; no plugin
/// or imported settings may choose it. Unknown native owners keep their claim.
class VideoSaveExecutionResources {
  VideoSaveExecutionResources._(
    this.root,
    this.budget,
    this.maxOutputBytes,
    this._nativeStartupBlocked,
  );
  final Directory root;
  final VideoSaveStagingBudget budget;
  final int maxOutputBytes;
  final bool _nativeStartupBlocked;
  final _claims = <String>{};
  final _unresolved = <String>{};
  bool _closed = false;

  static Future<VideoSaveExecutionResources> open(
    Directory root, {
    int maxBytes = 8 * 1024 * 1024 * 1024,
    int maxOutputBytes = 4 * 1024 * 1024 * 1024,
    int minFreeBytes = 256 * 1024 * 1024,
    void Function()? checkCurrent,
  }) async {
    if (maxOutputBytes < 1 || maxOutputBytes > maxBytes) {
      throw const VideoSaveExecutionException('invalid_budget');
    }
    if (Platform.isAndroid && ServicesBinding.rootIsolateToken == null) {
      throw const VideoSaveExecutionException('owning_isolate_required');
    }
    var blocked = false;
    try {
      await VideoSaveWorkspace.verifyNoCurrentNativeInspectionsInRoot(
        root,
        checkCurrent: checkCurrent ?? () {},
      );
    } on VideoSaveWorkspaceException catch (error) {
      if (error.code != 'native_process_unchanged') rethrow;
      blocked = true;
    }
    final budget = await VideoSaveStagingBudget.open(
      root,
      maxBytes: maxBytes,
      minFreeBytes: minFreeBytes,
    );
    return VideoSaveExecutionResources._(
      Directory(await root.resolveSymbolicLinks()),
      budget,
      maxOutputBytes,
      blocked,
    );
  }

  void _claim(String execution) {
    if (_closed || !_claims.add(execution)) {
      throw const VideoSaveExecutionException('execution_busy');
    }
  }

  void _checkNewNative() {
    if (_nativeStartupBlocked || _unresolved.isNotEmpty) {
      throw const VideoSaveExecutionException('native_recovery_required');
    }
  }

  Future<void> close() async {
    if (_claims.isNotEmpty) {
      throw const VideoSaveExecutionException('execution_busy');
    }
    await budget.close();
    _closed = true;
  }
}

enum VideoSaveExecutionDisposition {
  published,
  paused,
  cancelled,
  needsReconciliation,
}

class VideoSaveExecutionOutcome {
  const VideoSaveExecutionOutcome._(
    this.disposition,
    this.state,
    this.uri,
    this.reason,
  );
  final VideoSaveExecutionDisposition disposition;
  final VideoSaveTaskState? state;
  final String? uri, reason;
}

/// A single private queue execution. Persistence is local-owner guarded and
/// independent of source permission, so logout cannot erase recovery evidence.
/// Every source request still uses Registry and its original principal binding.
class VideoSaveExecution {
  VideoSaveExecution._({
    required this.registry,
    required this.selection,
    required this.taskId,
    required this.displayName,
    required this.resources,
    required this.persist,
    required this.checkOwner,
    required this.sourceFolder,
    required this.initialCommittedUri,
    required VideoSaveTaskState? initial,
    required this.muxExecutor,
    required this.probeExecutor,
    required bool cancelRequested,
  }) : _state = initial {
    _cancelled = cancelRequested;
    if (cancelRequested) _cancellation.cancel();
    result = _run();
    result.ignore();
  }

  static VideoSaveExecution start({
    required SourceRegistry registry,
    required VideoSaveSelection selection,
    required String taskId,
    required String displayName,
    required VideoSaveExecutionResources resources,
    required PersistVideoPublication persist,
    required void Function() checkOwner,
    VideoSaveTaskState? initial,
    String? initialCommittedUri,
    String? sourceFolder,
    VideoMuxExecutor? muxExecutor,
    VideoSaveProbeExecutor? probeExecutor,
    bool cancelRequested = false,
  }) => VideoSaveExecution._(
    registry: registry,
    selection: selection,
    taskId: taskId,
    displayName: displayName,
    resources: resources,
    persist: persist,
    checkOwner: checkOwner,
    sourceFolder: sourceFolder,
    initial: initial,
    initialCommittedUri: initialCommittedUri,
    muxExecutor: muxExecutor,
    probeExecutor: probeExecutor,
    cancelRequested: cancelRequested,
  );

  final SourceRegistry registry;
  final VideoSaveSelection selection;
  final String taskId, displayName;
  final String? sourceFolder, initialCommittedUri;
  final VideoSaveExecutionResources resources;
  final PersistVideoPublication persist;
  final void Function() checkOwner;
  final VideoMuxExecutor? muxExecutor;
  final VideoSaveProbeExecutor? probeExecutor;
  late final Future<VideoSaveExecutionOutcome> result;
  final _cancellation = PluginCancellation();
  final _finished = Completer<void>();
  final _inputs = <VideoSaveInputInspection>[];
  final _records = LocalWriteQueue();
  VideoSaveTaskState? _state;
  PreparedVideoSave? _prepared;
  VideoSaveWorkspace? _workspace;
  VideoSaveNativeInspectionOwner? _inspectionOwner;
  VideoBoundedOutputAllocation? _allocation;
  VideoBoundedOutputLease? _output;
  VideoMuxJob? _mux;
  VideoSaveMatroskaOutputInspection? _mkvOutput;
  VideoSaveMatroskaCopyInspection? _mkvCopy;
  VideoSaveStagingReservation? _outputReservation;
  VideoSavePublicationController? _publication;
  VideoSavePublicationOutcome? _published;
  Future<VideoSavePublicationOutcome>? _publicationCancel;
  int _publicationPending = 0;
  Future<VideoSaveExecutionOutcome>? _reconciling;
  bool _paused = false, _cancelled = false, _claimed = false;
  bool _persistenceUnknown = false, _nativeUnknown = false;
  VideoSaveTaskState? get state => _state;
  bool get persistenceOutcomeUnknown => _persistenceUnknown;
  bool get nativeOutcomeUnknown => _nativeUnknown || _ownedNativeOutcomeUnknown;
  bool get _ownedNativeOutcomeUnknown =>
      (_allocation?.nativeOutcomeUnknown ?? false) ||
      (_mux?.nativeOutcomeUnknown ?? false) ||
      (_mkvOutput?.nativeOutcomeUnknown ?? false) ||
      _inputs.any((input) => input.nativeOutcomeUnknown);
  bool get retainsResources => _claimed;
  bool get publicationOutcomeUnknown => _publicationPending != 0;

  Future<VideoSavePublicationOutcome> _trackPublication(
    Future<VideoSavePublicationOutcome> operation,
  ) {
    _publicationPending++;
    final observed = operation
        .then((outcome) {
          if (outcome.disposition ==
                  VideoSavePublicationDisposition.acknowledged ||
              !{
                VideoSavePublicationDisposition.acknowledged,
                VideoSavePublicationDisposition.cancelled,
              }.contains(_published?.disposition)) {
            _published = outcome;
          }
          return outcome;
        })
        .whenComplete(() => _publicationPending--);
    observed.ignore();
    return observed;
  }

  /// Settles the original in-memory owners only. This never repeats source
  /// preparation, native execution, prepare/publish, or a cancellation request.
  Future<VideoSaveExecutionOutcome> reconcile() {
    if (!_finished.isCompleted || !_claimed) return result;
    final active = _reconciling;
    if (active != null) return active;
    final next = _run(settlementOnly: true);
    _reconciling = next;
    next.then<void>(
      (_) {
        _reconciling = null;
      },
      onError: (Object _) {
        _reconciling = null;
      },
    );
    return next;
  }

  void _checkOwner() {
    checkOwner();
    if (resources._closed) {
      throw const VideoSaveExecutionException('resources_closed');
    }
    if (_persistenceUnknown) {
      throw const VideoSaveExecutionException('persistence_unknown');
    }
  }

  void _checkActive() {
    _checkOwner();
    if (_paused || _cancelled) {
      throw const VideoSaveExecutionException('stopped');
    }
    _cancellation.check();
    final prepared = _prepared;
    if (prepared != null) registry.checkVideoSaveExecutionCurrent(prepared);
  }

  bool _isActive() {
    try {
      _checkActive();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _checkNativeActive() {
    _checkActive();
    resources._checkNewNative();
  }

  bool _isNativeActive() {
    try {
      _checkNativeActive();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<T> _awaitActive<T>(Future<T> work) async {
    final stopped = Completer<T>();
    void check() {
      try {
        _checkActive();
      } catch (error, stack) {
        if (!stopped.isCompleted) stopped.completeError(error, stack);
      }
    }

    final watch = Timer.periodic(
      const Duration(milliseconds: 50),
      (_) => check(),
    );
    check();
    try {
      return await Future.any([work, stopped.future]);
    } finally {
      watch.cancel();
    }
  }

  Future<void> _record(
    VideoSaveTaskState next, {
    String? commitUri,
  }) => _records.run(() async {
    _checkOwner();
    _state =
        next; // Retain the original request even when the write reply is lost.
    try {
      await persist(next, commitUri: commitUri);
    } catch (_) {
      _persistenceUnknown = true;
      rethrow;
    }
    _checkOwner();
  });

  Future<void> pause() async {
    _paused = true;
    _cancellation.cancel();
    await _stopOwned();
  }

  Future<void> cancel() async {
    _cancelled = true;
    _cancellation.cancel();
    final publication = _publication;
    if (publication != null) {
      _publicationCancel ??= _trackPublication(publication.cancel());
      _publicationCancel!.ignore();
    } else if (_state != null &&
        _state!.phase != VideoSaveTaskPhase.cancelled &&
        _state!.phase != VideoSaveTaskPhase.acknowledged &&
        !_persistenceUnknown) {
      try {
        await _record(_state!.withPhase(VideoSaveTaskPhase.cancelling));
      } finally {
        await _stopOwned();
      }
    }
    await _stopOwned();
  }

  Future<void> _stopOwned() async {
    // Revocation/cancel acknowledgments are not exit or cleanup permission.
    try {
      await _mux?.cancel().timeout(const Duration(seconds: 30));
    } catch (_) {
      /* Only actual native readback below determines settlement. */
    }
  }

  VideoSavePublicationController _controller({
    VideoSaveVerifiedOutput? verified,
  }) => VideoSavePublicationController(
    initial: _state!,
    initialCommittedUri: initialCommittedUri,
    bridge: VideoPublicationBridge(
      isCurrent: () {
        try {
          _checkOwner();
          return true;
        } catch (_) {
          return false;
        }
      },
    ),
    persist: _record,
    checkCurrent: _checkOwner,
    withFreshPermission: (owner, request, action) async {
      final prepared = _prepared;
      if (verified == null || prepared == null) {
        throw const VideoSaveExecutionException('recovery_read_only');
      }
      await verified.withFreshPermission(
        registry,
        prepared,
        owner,
        request,
        action,
      );
    },
  );

  Future<void> _perform() async {
    _checkOwner();
    final retained = _state;
    if (retained != null &&
        (retained.binding.taskId != taskId ||
            jsonEncode(retained.binding.selection.toJson()) !=
                jsonEncode(selection.toJson()))) {
      throw const VideoSaveExecutionException('execution_mismatch');
    }
    if (retained != null) {
      resources._claim(retained.binding.executionId);
      _claimed = true;
    }
    if (retained?.publication != null) {
      // Original publication is never re-created after a restart or lost reply.
      _publication = _controller();
      if (_cancelled) {
        _publicationCancel ??= _trackPublication(_publication!.cancel());
        await _awaitActive(_publicationCancel!);
      } else {
        await _awaitActive(_trackPublication(_publication!.reconcile()));
      }
      return;
    }
    if (_cancelled || retained?.phase == VideoSaveTaskPhase.cancelling) {
      // Retained cancellation cannot restart source reads or native execution.
      // Cold local cleanup is independently checked by removeOwned below.
      _cancelled = true;
      if (retained == null) return;
      if (_state!.phase != VideoSaveTaskPhase.cancelling) {
        await _record(_state!.withPhase(VideoSaveTaskPhase.cancelling));
      }
      final actual = await HostNativeProcessIdentity.read();
      _checkOwner();
      if (actual.stamp == retained.nativeProcessStamp) {
        _workspace = await VideoSaveWorkspace.open(
          resources.root,
          retained.binding,
          isCurrent: () {
            try {
              _checkOwner();
              return true;
            } catch (_) {
              return false;
            }
          },
        );
        await _workspace!.verifyNoCurrentNativeInspections(
          checkCurrent: _checkOwner,
        );
        final request = retained.nativeOutput;
        if (request != null) {
          final original = await VideoBoundedOutput.discover(
            request,
            stagingRoot: resources.root,
          );
          _checkOwner();
          if (original != null) {
            await VideoBoundedOutput.revoke(
              request,
              handle: original.handle,
              stagingRoot: resources.root,
            );
            final closed = await VideoBoundedOutput.close(
              request,
              handle: original.handle,
              stagingRoot: resources.root,
            );
            _checkOwner();
            if (closed.phase != 'closed' ||
                !closed.proxyReleased ||
                closed.sessionId != null && closed.nativeReturnCode == null) {
              _nativeUnknown = true;
              throw const VideoSaveExecutionException('native_outcome_unknown');
            }
          }
        }
      }
      return;
    }
    _checkActive();
    resources._checkNewNative();
    if (retained?.phase == VideoSaveTaskPhase.cancelled ||
        retained?.phase == VideoSaveTaskPhase.acknowledged) {
      throw const VideoSaveExecutionException('execution_settled');
    }
    final actual = await HostNativeProcessIdentity.read();
    _checkActive();
    if (retained != null && retained.nativeProcessStamp != actual.stamp) {
      await _record(
        await retained.retirePreviousNativeProcess(checkCurrent: _checkOwner),
      );
      _checkActive();
    }
    _prepared = await registry.prepareVideoSave(
      selection,
      expectedPrincipalHash: _state?.binding.principalHash,
      cancellation: _cancellation,
    );
    _checkActive();
    if (_state == null) {
      await _record(
        VideoSaveTaskState.begin(
          VideoSaveBinding(
            taskId: taskId,
            principalHash: _prepared!.principalHash,
            selection: selection,
          ),
          nativeProcessStamp: actual.stamp,
        ),
      );
    }
    _checkActive();
    if (!_claimed) {
      resources._claim(_state!.binding.executionId);
      _claimed = true;
    }
    _workspace = await VideoSaveWorkspace.open(
      resources.root,
      _state!.binding,
      isCurrent: _isActive,
    );
    _checkActive();
    await _workspace!.verifyNoCurrentNativeInspections(
      checkCurrent: _checkActive,
    );
    _checkActive();
    VideoBoundedOutputReceipt? previous;
    var request = _state!.nativeOutput;
    if (request != null) {
      previous = await VideoBoundedOutput.discover(
        request,
        stagingRoot: resources.root,
      );
      _checkActive();
      if (previous != null) {
        if (previous.sessionId != null && previous.nativeReturnCode == null) {
          _nativeUnknown = true;
          throw const VideoSaveExecutionException('native_outcome_unknown');
        }
        previous = await VideoBoundedOutput.close(
          request,
          handle: previous.handle,
          stagingRoot: resources.root,
        );
        _checkActive();
        if (previous.phase != 'closed' || !previous.proxyReleased) {
          _nativeUnknown = true;
          throw const VideoSaveExecutionException('native_outcome_unknown');
        }
        request = null;
      }
    }
    final objects = await registry.stageVideoSaveTracks(
      _prepared!,
      workspace: _workspace!,
      budget: resources.budget,
      revalidateRetained: retained != null,
    );
    _checkActive();
    _inspectionOwner = await _workspace!.captureNativeInspectionOwner(
      checkCurrent: _checkActive,
    );
    _checkActive();
    await _record(_state!.withPhase(VideoSaveTaskPhase.inspecting));
    for (final kind in [
      SourceMediaKind.video,
      if (selection.audio != null) SourceMediaKind.audio,
    ]) {
      final description = registry.videoSaveTrackDescription(_prepared!, kind);
      final input = VideoSaveInputInspection.start(
        staging: _workspace!.directory,
        file: _workspace!.file(kind),
        expected: objects[kind]!,
        selected: description.format,
        role: kind == SourceMediaKind.video
            ? VideoSaveStreamRole.video
            : VideoSaveStreamRole.audio,
        initializationRange: description.initializationRange,
        indexRange: description.indexRange,
        budget: resources.budget,
        checkCurrent: _checkNativeActive,
        executor: probeExecutor,
        workspaceOwner: _inspectionOwner,
      );
      _inputs.add(input);
      await _awaitActive(input.ready);
      _checkActive();
    }
    var payloadBytes = 0;
    final mp4TimelineScales = <int>{};
    for (final input in _inputs) {
      final track = (await input.ready).track;
      _checkActive();
      payloadBytes += track.payloadBytes;
      if (selection.container == 'mp4') {
        mp4TimelineScales.addAll([
          track.timescale,
          track.presentationTimescale,
        ]);
      }
    }
    if (request == null) {
      // The packet payload is only a proven lower bound. The endpoint enforces
      // the actual cap, including container overhead, without truncating saves.
      _outputReservation = await resources.budget.reserveUpTo(
        resources.maxOutputBytes,
        minimumBytes: payloadBytes,
        checkCurrent: _checkActive,
        stagingDirectory: _workspace!.directory,
      );
      request = await VideoBoundedOutputRequest.prepare(
        _workspace!,
        container: selection.container,
        limitBytes: _outputReservation!.bytes,
        previousClosed: previous,
        checkCurrent: _checkNativeActive,
      );
    } else {
      _outputReservation = await resources.budget.reserve(
        request.limitBytes,
        checkCurrent: _checkActive,
        stagingDirectory: _workspace!.directory,
      );
    }
    await _record(_state!.withNativeOutput(request, previousClosed: previous));
    _checkActive();
    File? merged;
    await _outputReservation!.write(request.limitBytes, () async {
      _allocation = VideoBoundedOutputAllocation.start(
        request!,
        workspace: _workspace!,
        checkCurrent: _checkNativeActive,
      );
      _output = await _awaitActive(_allocation!.result);
      _checkActive();
      _mux = VideoMuxJob.startBounded(
        staging: _workspace!.directory,
        video: _workspace!.file(SourceMediaKind.video),
        audio: selection.audio == null
            ? null
            : _workspace!.file(SourceMediaKind.audio),
        videoCodec: selection.video.codecs!,
        audioCodec: selection.audio?.codecs,
        isCurrent: _isNativeActive,
        output: _output!,
        mp4TimelineScales: mp4TimelineScales,
        executor: muxExecutor,
      );
      merged = await _awaitActive(_mux!.result);
      _checkActive();
    });
    await _outputReservation!.release();
    _outputReservation = null;
    _checkActive();
    await _record(_state!.withPhase(VideoSaveTaskPhase.verifying));
    final VideoSaveVerifiedOutput verified;
    if (selection.container == 'mp4') {
      verified = await VideoSaveVerifiedOutput.createMp4(
        state: _state!,
        workspace: _workspace!,
        output: _output!,
        merged: merged!,
        inputs: [for (final input in _inputs) await input.ready],
        catalog: _prepared!.catalog,
        checkCurrent: _checkActive,
      );
    } else {
      final originals = await Future.wait(_inputs.map((input) => input.ready));
      _checkActive();
      _mkvOutput = VideoSaveMatroskaOutputInspection.start(
        staging: _workspace!.directory,
        file: merged!,
        maxBytes: request.limitBytes,
        inputs: originals,
        budget: resources.budget,
        checkCurrent: _checkNativeActive,
        executor: probeExecutor,
        workspaceOwner: _inspectionOwner,
      );
      _mkvCopy = VideoSaveMatroskaCopyInspection.start(
        inputs: _inputs,
        output: _mkvOutput!,
        checkCurrent: _checkActive,
      );
      final copied = await _awaitActive(_mkvCopy!.result);
      _checkActive();
      verified = await VideoSaveVerifiedOutput.createMatroska(
        state: _state!,
        workspace: _workspace!,
        output: _output!,
        copied: copied,
        catalog: _prepared!.catalog,
        checkCurrent: _checkActive,
      );
    }
    final publicationRequest = await verified.publicationRequest(
      displayName: displayName,
      sourceFolder: sourceFolder,
    );
    _publication = _controller(verified: verified);
    await _awaitActive(
      _trackPublication(_publication!.publish(publicationRequest)),
    );
  }

  Future<void> _settleOwners() async {
    final allocation = _allocation;
    if (allocation != null) {
      var finished = false;
      try {
        await allocation.result
            .then<void>(
              (_) {
                finished = true;
              },
              onError: (Object _) {
                finished = true;
              },
            )
            .timeout(const Duration(seconds: 30));
      } finally {
        if (!finished) _nativeUnknown = true;
      }
    }
    if (_mux != null) {
      try {
        await _mux!.reconcileBoundedResult().timeout(
          const Duration(seconds: 30),
        );
      } catch (_) {
        /* Check the actual owner's settlement below. */
      }
    }
    if (_mkvCopy != null) {
      await _mkvCopy!.close().timeout(const Duration(seconds: 30));
    } else {
      await Future.wait([
        for (final input in _inputs) input.close(),
      ]).timeout(const Duration(seconds: 30));
      await _mkvOutput?.close().timeout(const Duration(seconds: 30));
    }
    // A prior timeout is not permanent uncertainty once the original owners
    // have actually settled. An owner absent from this execution, however,
    // cannot be proven finished merely by an empty list of tracked jobs.
    if (_ownedNativeOutcomeUnknown ||
        _nativeUnknown &&
            _allocation == null &&
            _mux == null &&
            _mkvOutput == null &&
            _inputs.isEmpty) {
      throw const VideoSaveExecutionException('native_outcome_unknown');
    }
    final output = _output ?? _allocation?.recovery;
    if (output != null) {
      final closed = await output.close().timeout(const Duration(seconds: 30));
      if (closed.phase != 'closed' ||
          !closed.proxyReleased ||
          closed.sessionId != null && closed.nativeReturnCode == null) {
        throw const VideoSaveExecutionException('native_outcome_unknown');
      }
    }
    _nativeUnknown = false;
    await _outputReservation?.release();
    _outputReservation = null;
    await _workspace?.close();
  }

  Future<VideoSaveExecutionOutcome> _run({bool settlementOnly = false}) async {
    Object? failure;
    StackTrace? failureStack;
    var settled = false;
    try {
      try {
        if (!settlementOnly) {
          await _perform();
        } else if (_publication != null && !publicationOutcomeUnknown) {
          await _trackPublication(
            _publication!.reconcile(),
          ).timeout(const Duration(seconds: 30));
        }
      } catch (error, stack) {
        failure = error;
        failureStack = stack;
      }
      if (failure != null || _paused || _cancelled) await _stopOwned();
      if (_publicationCancel != null) {
        try {
          _published = await _publicationCancel!.timeout(
            const Duration(seconds: 30),
          );
        } catch (error, stack) {
          failure ??= error;
          failureStack ??= stack;
        }
      }
      if (publicationOutcomeUnknown) {
        if (_claimed) resources._unresolved.add(_state!.binding.executionId);
        return VideoSaveExecutionOutcome._(
          VideoSaveExecutionDisposition.needsReconciliation,
          _state,
          _published?.uri,
          'publication_outcome_unknown',
        );
      }
      try {
        await _settleOwners();
        settled = true;
      } catch (error, stack) {
        _nativeUnknown = true;
        failure ??= error;
        failureStack ??= stack;
      }
      if (!settled || nativeOutcomeUnknown) {
        if (_claimed) resources._unresolved.add(_state!.binding.executionId);
        if (!_persistenceUnknown &&
            _state != null &&
            _state!.publication == null &&
            _state!.phase != VideoSaveTaskPhase.cancelling) {
          try {
            await _record(_state!.withPhase(VideoSaveTaskPhase.nativeUnknown));
          } catch (_) {
            /* Original owner and pending request stay retained. */
          }
        }
        return VideoSaveExecutionOutcome._(
          VideoSaveExecutionDisposition.needsReconciliation,
          _state,
          _published?.uri,
          'native_outcome_unknown',
        );
      }
      if (_published?.disposition ==
              VideoSavePublicationDisposition.acknowledged ||
          _published?.disposition ==
              VideoSavePublicationDisposition.cancelled ||
          _cancelled && _state?.publication == null) {
        if (!_persistenceUnknown && _state != null) {
          try {
            await VideoSaveWorkspace.removeOwned(
              resources.root,
              _state!.binding,
            );
          } catch (_) {
            // Published URI accounting is durable even if original reports
            // still prevent cleanup. Keep that separate owner and its files.
            settled = false;
            if (_claimed) {
              resources._unresolved.add(_state!.binding.executionId);
            }
            return VideoSaveExecutionOutcome._(
              VideoSaveExecutionDisposition.needsReconciliation,
              _state,
              _published?.uri,
              'cleanup_pending',
            );
          }
          if (_cancelled && _state!.publication == null) {
            await _record(_state!.withPhase(VideoSaveTaskPhase.cancelled));
          }
        }
      }
      if (_published?.disposition ==
          VideoSavePublicationDisposition.acknowledged) {
        return VideoSaveExecutionOutcome._(
          VideoSaveExecutionDisposition.published,
          _state,
          _published!.uri,
          null,
        );
      }
      if (_cancelled &&
          (_state == null || _state!.phase == VideoSaveTaskPhase.cancelled)) {
        return VideoSaveExecutionOutcome._(
          VideoSaveExecutionDisposition.cancelled,
          _state,
          null,
          null,
        );
      }
      if (_published?.disposition ==
          VideoSavePublicationDisposition.needsReconciliation) {
        return VideoSaveExecutionOutcome._(
          VideoSaveExecutionDisposition.needsReconciliation,
          _state,
          _published!.uri,
          _published!.reason,
        );
      }
      if (_paused) {
        return VideoSaveExecutionOutcome._(
          VideoSaveExecutionDisposition.paused,
          _state,
          null,
          null,
        );
      }
      if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
      throw const VideoSaveExecutionException('execution_incomplete');
    } finally {
      if (settled && _claimed) {
        resources._claims.remove(_state!.binding.executionId);
        resources._unresolved.remove(_state!.binding.executionId);
        _claimed = false;
      }
      if (!_finished.isCompleted) _finished.complete();
    }
  }
}
