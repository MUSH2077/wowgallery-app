import 'dart:async';
import 'dart:convert';

import '../core/local_write_queue.dart';
import 'video_publication.dart';
import 'video_save_task_state.dart';

typedef PersistVideoPublication =
    Future<void> Function(VideoSaveTaskState next, {String? commitUri});

/// Root must establish final whole-file/output evidence and a fresh Registry
/// PreparedVideoSave before invoking action, and retain their guards until it
/// completes. Neither a task phase nor a boolean is publication permission.
typedef WithFreshPublicationPermission =
    Future<void> Function(
      VideoSaveTaskState owner,
      VideoPublicationRequest exactRequest,
      Future<void> Function(void Function() checkPermissionCurrent) action,
    );

enum VideoSavePublicationDisposition {
  acknowledged,
  cancelled,
  needsReconciliation,
}

class VideoSavePublicationOutcome {
  const VideoSavePublicationOutcome._(
    this.disposition,
    this.state,
    this.receipt,
    this.reason, [
    this._uncommittedRequest,
  ]);
  final VideoSavePublicationDisposition disposition;
  final VideoSaveTaskState state;
  final VideoPublicationReceipt? receipt;
  final String? reason;
  final VideoPublicationRequest? _uncommittedRequest;
  VideoPublicationRequest? get originalRequest =>
      state.publication ?? _uncommittedRequest;
  String? get uri => disposition == VideoSavePublicationDisposition.acknowledged
      ? receipt?.uri
      : null;
}

class _ScopeClosed implements Exception {}

class _AdvanceCancelled implements Exception {}

/// One original private execution. Owner guards deliberately outlive logout and
/// cancellation; source/account permission belongs only to fresh write scopes.
/// This controller neither deletes inputs nor establishes native settlement.
class VideoSavePublicationController {
  VideoSavePublicationController({
    required VideoSaveTaskState initial,
    String? initialCommittedUri,
    required this.bridge,
    required this.persist,
    required this.withFreshPermission,
    required this.checkCurrent,
  }) : _state = initial,
       _request = initial.publication,
       _knownUri = initialCommittedUri,
       _uriCommitStarted =
           initialCommittedUri != null ||
           initial.phase == VideoSaveTaskPhase.acknowledged,
       _cancelRequested =
           initial.phase == VideoSaveTaskPhase.cancelling ||
           initial.phase == VideoSaveTaskPhase.cancelled,
       _cancelAttempted = initial.phase == VideoSaveTaskPhase.cancelling;

  final VideoPublicationBridge bridge;
  final PersistVideoPublication persist;
  final WithFreshPublicationPermission withFreshPermission;
  final void Function() checkCurrent;
  final _writes = LocalWriteQueue();
  VideoSaveTaskState _state;
  VideoPublicationRequest? _request;
  String? _knownUri;
  bool _ownerRevoked = false;
  bool _uriCommitStarted, _cancelRequested, _cancelAttempted;
  int _epoch = 0;
  Future<VideoSavePublicationOutcome>? _advance, _accounting, _recovery;
  Future<VideoSavePublicationOutcome>? _cancellation;

  void _observe(
    Future<VideoSavePublicationOutcome> future,
    void Function() done,
  ) {
    unawaited(
      future.then<void>(
        (_) => done(),
        onError: (Object _, StackTrace __) => done(),
      ),
    );
  }

  void _checkOwner() {
    if (_ownerRevoked) throw const VideoPublicationException('owner_changed');
    try {
      checkCurrent();
    } catch (_) {
      _ownerRevoked = true;
      rethrow;
    }
  }

  void _checkAdvance(int epoch) {
    _checkOwner();
    if (_cancelRequested || epoch != _epoch) throw _AdvanceCancelled();
  }

  Future<VideoPublicationReceipt> _native(
    Future<VideoPublicationReceipt> Function() call,
  ) async {
    _checkOwner();
    try {
      return await call();
    } finally {
      _checkOwner();
    }
  }

  bool _validObserved(VideoPublicationReceipt receipt) =>
      !((receipt.phase == VideoPublicationPhase.absent ||
              receipt.phase == VideoPublicationPhase.cancelled) &&
          receipt.uri != null);

  VideoSavePublicationOutcome _pending(
    String reason, [
    VideoPublicationReceipt? receipt,
  ]) => VideoSavePublicationOutcome._(
    VideoSavePublicationDisposition.needsReconciliation,
    _state,
    receipt,
    reason,
    _request,
  );

  void _bind(VideoPublicationRequest request) {
    if (request.identity.executionId != _state.binding.executionId ||
        request.identity.bindingSha256 != _state.binding.digest ||
        request.mimeType != _state.binding.selection.mimeType ||
        _state.phase == VideoSaveTaskPhase.cancelled && _request == null) {
      throw const FormatException('Publication belongs to another execution');
    }
    if (_request != null &&
        jsonEncode(_request!.toPrivateJson()) !=
            jsonEncode(request.toPrivateJson())) {
      throw const FormatException('Original publication request changed');
    }
    // Also verifies exact execution/binding/MIME association using root state.
    if (_state.phase != VideoSaveTaskPhase.acknowledged &&
        _state.phase != VideoSaveTaskPhase.cancelled) {
      _state.withPublication(request);
    }
    _request ??= request;
  }

  Future<bool> _record(VideoSaveTaskPhase phase, {String? uri, int? epoch}) =>
      _writes.run(() async {
        _checkOwner();
        if (epoch != null) _checkAdvance(epoch);
        var next = _state;
        if (next.publication == null) next = next.withPublication(_request!);
        next = next.withPhase(phase);
        if (uri != null) _uriCommitStarted = true;
        try {
          await persist(next, commitUri: uri);
        } catch (_) {
          _checkOwner();
          return false;
        }
        _checkOwner();
        _state = next;
        if (epoch != null && uri == null) _checkAdvance(epoch);
        return true;
      });

  Future<VideoPublicationReceipt> _authorized(
    Future<VideoPublicationReceipt> Function() operation,
    int epoch,
  ) async {
    var entered = false, closed = false, finished = false, violation = false;
    VideoPublicationReceipt? receipt;
    _checkOwner();
    try {
      await withFreshPermission(_state, _request!, (permissionCurrent) {
        if (entered || closed) {
          violation = true;
          return Future.error(_ScopeClosed());
        }
        entered = true;
        final action = Future<void>.sync(() async {
          _checkAdvance(epoch);
          permissionCurrent();
          receipt = await operation();
          _checkAdvance(epoch);
          if (closed || violation) throw _ScopeClosed();
          permissionCurrent();
          finished = true;
        });
        // A broken provider may drop this future. Always observe a late error.
        unawaited(
          action.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
        );
        return action;
      });
    } finally {
      closed = true;
    }
    _checkOwner();
    if (!entered || !finished || violation || receipt == null) {
      throw _ScopeClosed();
    }
    return receipt!;
  }

  bool _acceptUri(VideoPublicationReceipt receipt) {
    if (receipt.uri == null || _knownUri != null && _knownUri != receipt.uri) {
      return false;
    }
    _knownUri = receipt.uri;
    return true;
  }

  Future<VideoSavePublicationOutcome> _complete(
    VideoPublicationReceipt receipt, {
    int? epoch,
  }) {
    if (!_acceptUri(receipt)) {
      return Future.value(_pending('uri_changed', receipt));
    }
    final active = _accounting;
    if (active != null) return active;
    final future = Future<VideoSavePublicationOutcome>.microtask(
      () => _completeBody(receipt, epoch: epoch),
    );
    _accounting = future;
    _observe(future, () {
      if (identical(_accounting, future)) _accounting = null;
    });
    return future;
  }

  Future<VideoSavePublicationOutcome> _completeBody(
    VideoPublicationReceipt receipt, {
    int? epoch,
  }) async {
    if (epoch != null && !_uriCommitStarted) _checkAdvance(epoch);
    if (_state.phase == VideoSaveTaskPhase.cancelled) {
      return _pending('terminal_mismatch', receipt);
    }
    if (!_acceptUri(receipt)) return _pending('uri_changed', receipt);
    if (receipt.phase == VideoPublicationPhase.acknowledged) {
      if (!await _record(VideoSaveTaskPhase.acknowledged, uri: receipt.uri)) {
        return _pending('persistence_unknown', receipt);
      }
      return VideoSavePublicationOutcome._(
        VideoSavePublicationDisposition.acknowledged,
        _state,
        receipt,
        null,
      );
    }
    final beforeAck = _state.phase == VideoSaveTaskPhase.acknowledged
        ? VideoSaveTaskPhase.acknowledged
        : VideoSaveTaskPhase.publishing;
    if (!await _record(beforeAck, uri: receipt.uri, epoch: epoch)) {
      return _pending('persistence_unknown', receipt);
    }
    if (receipt.phase != VideoPublicationPhase.acknowledged) {
      _checkOwner();
      receipt = await _native(
        () => bridge.acknowledge(_request!.identity, receipt.uri!),
      );
      _checkOwner();
    }
    if (receipt.phase != VideoPublicationPhase.acknowledged ||
        !_acceptUri(receipt)) {
      return _pending('acknowledgment_unknown', receipt);
    }
    if (!await _record(VideoSaveTaskPhase.acknowledged)) {
      return _pending('persistence_unknown', receipt);
    }
    return VideoSavePublicationOutcome._(
      VideoSavePublicationDisposition.acknowledged,
      _state,
      receipt,
      null,
    );
  }

  Future<VideoSavePublicationOutcome> publish(VideoPublicationRequest request) {
    _checkOwner();
    _bind(request);
    if (_cancelRequested || _uriCommitStarted) return reconcile();
    if (_state.phase == VideoSaveTaskPhase.acknowledged ||
        _state.phase == VideoSaveTaskPhase.cancelled) {
      return reconcile();
    }
    final active = _advance;
    if (active != null) return active;
    final future = Future<VideoSavePublicationOutcome>.microtask(
      () => _publish(request, _epoch),
    );
    _advance = future;
    _observe(future, () {
      if (identical(_advance, future)) _advance = null;
    });
    return future;
  }

  Future<VideoSavePublicationOutcome> _publish(
    VideoPublicationRequest request,
    int epoch,
  ) async {
    try {
      _checkAdvance(epoch);
      if (!await _record(VideoSaveTaskPhase.publishing, epoch: epoch)) {
        return _pending('persistence_unknown');
      }
      var receipt = await _native(() => bridge.readbackExact(request));
      _checkAdvance(epoch);
      if (!_validObserved(receipt)) {
        await _record(VideoSaveTaskPhase.publicationUnknown, epoch: epoch);
        return _pending('protocol', receipt);
      }
      try {
        if (receipt.phase == VideoPublicationPhase.absent) {
          receipt = await _authorized(
            () => _native(() => bridge.prepare(request)),
            epoch,
          );
        }
        if (receipt.phase == VideoPublicationPhase.prepared) {
          if (!_acceptUri(receipt)) return _pending('uri_changed', receipt);
          receipt = await _authorized(
            () => _native(() => bridge.publish(request.identity)),
            epoch,
          );
        }
      } on _ScopeClosed {
        return _pending('permission_scope_unknown');
      }
      _checkAdvance(epoch);
      if (receipt.isPublished) return await _complete(receipt, epoch: epoch);
      await _record(VideoSaveTaskPhase.publicationUnknown, epoch: epoch);
      return _pending('native_unknown', receipt);
    } on _AdvanceCancelled {
      return _pending('cancel_requested');
    }
  }

  Future<VideoSavePublicationOutcome> reconcile() {
    _checkOwner();
    if (_request == null) return Future.value(_pending('request_missing'));
    if (_cancellation != null) {
      return Future.value(_pending('operation_running'));
    }
    final accounting = _accounting;
    if (accounting != null) return accounting;
    if (_advance != null) return Future.value(_pending('operation_running'));
    final active = _recovery;
    if (active != null) return active;
    final future = Future<VideoSavePublicationOutcome>.microtask(_reconcile);
    _recovery = future;
    _observe(future, () {
      if (identical(_recovery, future)) _recovery = null;
    });
    return future;
  }

  Future<VideoSavePublicationOutcome> _reconcile() async {
    _checkOwner();
    final receipt = await _native(() => bridge.readbackExact(_request!));
    _checkOwner();
    if (!_validObserved(receipt)) return _pending('protocol', receipt);
    if (receipt.isPublished) return _complete(receipt);
    if (_uriCommitStarted) return _pending('committed_uri_unresolved', receipt);
    if (receipt.phase == VideoPublicationPhase.cancelled ||
        receipt.phase == VideoPublicationPhase.absent &&
            _state.phase == VideoSaveTaskPhase.cancelled) {
      if (_state.phase == VideoSaveTaskPhase.acknowledged) {
        return _pending('terminal_mismatch', receipt);
      }
      if (!await _record(VideoSaveTaskPhase.cancelled)) {
        return _pending('persistence_unknown', receipt);
      }
      return VideoSavePublicationOutcome._(
        VideoSavePublicationDisposition.cancelled,
        _state,
        receipt,
        null,
      );
    }
    if (_state.phase != VideoSaveTaskPhase.acknowledged &&
        _state.phase != VideoSaveTaskPhase.cancelled &&
        _state.phase != VideoSaveTaskPhase.cancelling) {
      await _record(VideoSaveTaskPhase.publicationUnknown);
    }
    return _pending('native_unknown', receipt);
  }

  Future<VideoSavePublicationOutcome> cancel() {
    _checkOwner();
    final active = _cancellation;
    if (active != null) return active;
    if (_state.phase == VideoSaveTaskPhase.cancelled ||
        _state.phase == VideoSaveTaskPhase.acknowledged ||
        _cancelAttempted) {
      return reconcile();
    }
    _cancelRequested = true;
    _epoch++;
    // Even an unknown intent write must never cause a second cancellation.
    _cancelAttempted = true;
    final future = Future<VideoSavePublicationOutcome>.microtask(_cancel);
    _cancellation = future;
    _observe(future, () {
      if (identical(_cancellation, future)) _cancellation = null;
    });
    return future;
  }

  Future<VideoSavePublicationOutcome> _cancel() async {
    await _writes.settled;
    _checkOwner();
    if (_request == null) return _pending('request_missing');
    final accounting = _accounting;
    if (accounting != null) {
      if (_uriCommitStarted) return accounting;
      try {
        await accounting;
      } on _AdvanceCancelled {
        /* Before URI commitment. */
      }
      _checkOwner();
    }
    if (_uriCommitStarted) return _reconcile();
    if (!await _record(VideoSaveTaskPhase.cancelling)) {
      return _pending('persistence_unknown');
    }
    // Native matches the full original request before flagging an active copy.
    // Queueing readback first would prevent interruption of that copy.
    var receipt = await _native(() => bridge.cancelExact(_request!));
    _checkOwner();
    if (!_validObserved(receipt)) return _pending('protocol', receipt);
    if (!receipt.isPublished &&
        receipt.phase != VideoPublicationPhase.cancelled &&
        receipt.phase != VideoPublicationPhase.absent) {
      return _pending('cancellation_unknown', receipt);
    }
    receipt = await _native(() => bridge.readbackExact(_request!));
    if (!_validObserved(receipt)) return _pending('protocol', receipt);
    if (receipt.isPublished) return _complete(receipt);
    if (_uriCommitStarted) return _pending('committed_uri_unresolved', receipt);
    if (receipt.phase == VideoPublicationPhase.cancelled ||
        receipt.phase == VideoPublicationPhase.absent) {
      if (!await _record(VideoSaveTaskPhase.cancelled)) {
        return _pending('persistence_unknown', receipt);
      }
      return VideoSavePublicationOutcome._(
        VideoSavePublicationDisposition.cancelled,
        _state,
        receipt,
        null,
      );
    }
    return _pending('cancellation_unknown', receipt);
  }
}
