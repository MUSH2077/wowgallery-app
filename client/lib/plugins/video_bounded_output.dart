import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'host_native_process_identity.dart';
import 'video_save_workspace.dart';

class VideoBoundedOutputException implements Exception {
  const VideoBoundedOutputException(this.code);
  final String code;
  @override
  String toString() => 'VideoBoundedOutputException($code)';
}

/// Evidence about this one rejected arm invocation, not native settlement.
/// Only the lease's pre-IPC verification can construct it. An original owner
/// must still query/close its endpoint through native authority.
class VideoBoundedOutputArmNotInvoked implements Exception {
  VideoBoundedOutputArmNotInvoked._(this.error, this._lease, this._sessionId);
  final Object error;
  final VideoBoundedOutputLease _lease;
  final int _sessionId;
  bool confirmsInvocation(VideoBoundedOutputLease lease, int sessionId) =>
      identical(lease, _lease) && sessionId == _sessionId;
  @override
  String toString() => 'VideoBoundedOutputArmNotInvoked';
}

bool _digest(Object? value) =>
    value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value);
const _max = 9007199254740991;
const _channel = MethodChannel('io.wowgallery.wowgallery/local_storage');

/// Exact private DTO only. Parsing does not authorize IO, reset a native
/// process, allocate a descriptor, or establish source saving permission.
class VideoBoundedOutputRequest {
  VideoBoundedOutputRequest._(
    this.executionId,
    this.bindingSha256,
    this.processStamp,
    this.attemptId,
    this.container,
    this.limitBytes,
    this.previousClosedHandle,
  );
  factory VideoBoundedOutputRequest.fromPrivateJson(Map<String, dynamic> json) {
    if (json.length != 8 ||
        json['schema'] is! int ||
        json['schema'] != 1 ||
        !_digest(json['executionId']) ||
        !_digest(json['bindingSha256']) ||
        !_digest(json['processStamp']) ||
        !_digest(json['attemptId']) ||
        !{'mp4', 'mkv'}.contains(json['container']) ||
        json['limitBytes'] is! int ||
        json['limitBytes'] < 1 ||
        json['limitBytes'] > _max ||
        !json.containsKey('previousClosedHandle') ||
        json['previousClosedHandle'] != null &&
            !_digest(json['previousClosedHandle'])) {
      throw const FormatException('Invalid private bounded output request');
    }
    return VideoBoundedOutputRequest._(
      json['executionId'],
      json['bindingSha256'],
      json['processStamp'],
      json['attemptId'],
      json['container'],
      json['limitBytes'],
      json['previousClosedHandle'],
    );
  }
  final String executionId, bindingSha256, processStamp, attemptId, container;
  final int limitBytes;
  final String? previousClosedHandle;
  Map<String, dynamic> toPrivateJson() => {
    'schema': 1,
    'executionId': executionId,
    'bindingSha256': bindingSha256,
    'processStamp': processStamp,
    'attemptId': attemptId,
    'container': container,
    'limitBytes': limitBytes,
    'previousClosedHandle': previousClosedHandle,
  };

  /// Persist the exact returned DTO before calling Allocation.start.
  static Future<VideoBoundedOutputRequest> prepare(
    VideoSaveWorkspace workspace, {
    required String container,
    required int limitBytes,
    required void Function() checkCurrent,
    VideoBoundedOutputReceipt? previousClosed,
  }) async {
    if (!{'mp4', 'mkv'}.contains(container) ||
        limitBytes < 1 ||
        limitBytes > _max) {
      throw const VideoBoundedOutputException('invalid_request');
    }
    final guard = _SourceGuard(checkCurrent);
    try {
      await workspace.verifyForNativeOutput(checkCurrent: guard.check);
    } catch (error) {
      guard.invalidate(error);
      rethrow;
    }
    final process = await HostNativeProcessIdentity.read();
    try {
      await workspace.verifyForNativeOutput(checkCurrent: guard.check);
    } catch (error) {
      guard.invalidate(error);
      rethrow;
    }
    if (previousClosed != null &&
        (previousClosed.phase != 'closed' ||
            previousClosed.request.executionId !=
                workspace.binding.executionId ||
            previousClosed.request.bindingSha256 != workspace.binding.digest ||
            previousClosed.request.processStamp != process.stamp ||
            previousClosed.sessionId != null &&
                previousClosed.nativeReturnCode == null)) {
      throw const VideoBoundedOutputException('invalid_predecessor');
    }
    final random = Random.secure();
    return VideoBoundedOutputRequest._(
      workspace.binding.executionId,
      workspace.binding.digest,
      process.stamp,
      List.generate(
        32,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join(),
      container,
      limitBytes,
      previousClosed?.handle,
    );
  }

  Map<String, dynamic> _local(String handle) => {
    'schema': 1,
    'executionId': executionId,
    'bindingSha256': bindingSha256,
    'processStamp': processStamp,
    'attemptId': attemptId,
    'handle': handle,
  };
  Future<void> _verify(VideoSaveWorkspace workspace, _SourceGuard guard) async {
    try {
      guard.check();
      if (workspace.binding.executionId != executionId ||
          workspace.binding.digest != bindingSha256 ||
          p.basename(workspace.directory.path) !=
              sha256.convert(utf8.encode(executionId)).toString()) {
        throw const VideoBoundedOutputException('foreign_owner');
      }
      await workspace.verifyForNativeOutput(checkCurrent: guard.check);
    } catch (error) {
      guard.invalidate(error);
      rethrow;
    }
  }
}

class VideoBoundedOutputReceipt {
  VideoBoundedOutputReceipt._(
    this.request,
    this.handle,
    this.path,
    this.phase,
    this.sizeBytes,
    this.revoked,
    this.objectChanged,
    this.proxyReleased,
    this._descriptor,
    this.sessionId,
    this.nativeReturnCode,
  );
  final VideoBoundedOutputRequest request;
  final String handle, path, phase;
  final int? sizeBytes, sessionId, nativeReturnCode;
  final bool revoked, objectChanged, proxyReleased;
  final int? _descriptor;

  static VideoBoundedOutputReceipt _read(
    VideoBoundedOutputRequest request,
    Object? raw,
    String workspace,
  ) {
    const extra = {
      'handle',
      'path',
      'sizeBytes',
      'phase',
      'revoked',
      'objectChanged',
      'proxyReleased',
      'fd',
      'sessionId',
      'nativeReturnCode',
    };
    if (raw is! Map ||
        raw.length != 18 ||
        !raw.keys.every(
          (key) =>
              request.toPrivateJson().containsKey(key) || extra.contains(key),
        ) ||
        request.toPrivateJson().entries.any((e) => raw[e.key] != e.value) ||
        raw['schema'] is! int ||
        raw['limitBytes'] is! int ||
        !_digest(raw['handle']) ||
        raw['path'] is! String ||
        !{
          'allocated',
          'armed',
          'closing',
          'closed',
          'allocationFailed',
        }.contains(raw['phase']) ||
        raw['revoked'] is! bool ||
        raw['objectChanged'] is! bool ||
        raw['proxyReleased'] is! bool) {
      throw const VideoBoundedOutputException('protocol');
    }
    final handle = raw['handle'] as String, target = raw['path'] as String;
    final expected = p.join(
      workspace,
      'mux-$handle',
      'partial.${request.container}',
    );
    if (target.length > 4096 ||
        target.contains('\u0000') ||
        !p.isAbsolute(target) ||
        target != p.normalize(target) ||
        target != expected) {
      throw const VideoBoundedOutputException('protocol');
    }
    final size = raw['sizeBytes'],
        fd = raw['fd'],
        session = raw['sessionId'],
        code = raw['nativeReturnCode'];
    if (size != null &&
            (size is! int || size < 0 || size > request.limitBytes) ||
        fd != null && (fd is! int || fd < 3 || fd > 2147483647) ||
        session != null && (session is! int || session < 1 || session > _max) ||
        code != null &&
            (code is! int || code < -2147483648 || code > 2147483647) ||
        code != null && session == null ||
        raw['phase'] == 'closed' && fd != null ||
        raw['phase'] == 'armed' && session == null ||
        raw['phase'] == 'allocated' && session != null ||
        raw['phase'] == 'closed' && session != null && code == null) {
      throw const VideoBoundedOutputException('protocol');
    }
    return VideoBoundedOutputReceipt._(
      request,
      handle,
      target,
      raw['phase'],
      size,
      raw['revoked'],
      raw['objectChanged'],
      raw['proxyReleased'],
      fd,
      session,
      code,
    );
  }
}

/// Original-owner local operations have no source authorization or FD getter.
class VideoBoundedOutput {
  static String _workspace(VideoBoundedOutputRequest request, Directory root) =>
      p.join(
        p.normalize(root.absolute.path),
        sha256.convert(utf8.encode(request.executionId)).toString(),
      );
  static Future<VideoBoundedOutputReceipt?> discover(
    VideoBoundedOutputRequest request, {
    required Directory stagingRoot,
  }) async {
    final raw = await _invoke(
      'discoverBoundedVideoOutput',
      request.toPrivateJson(),
    );
    return raw == null
        ? null
        : VideoBoundedOutputReceipt._read(
            request,
            raw,
            _workspace(request, stagingRoot),
          );
  }

  static Future<VideoBoundedOutputReceipt> query(
    VideoBoundedOutputRequest request, {
    required String handle,
    required Directory stagingRoot,
  }) => _local(
    'queryBoundedVideoOutput',
    request,
    handle,
    _workspace(request, stagingRoot),
  );
  static Future<VideoBoundedOutputReceipt> revoke(
    VideoBoundedOutputRequest request, {
    required String handle,
    required Directory stagingRoot,
  }) => _local(
    'revokeBoundedVideoOutput',
    request,
    handle,
    _workspace(request, stagingRoot),
  );
  static Future<VideoBoundedOutputReceipt> close(
    VideoBoundedOutputRequest request, {
    required String handle,
    required Directory stagingRoot,
  }) => _local(
    'closeBoundedVideoOutput',
    request,
    handle,
    _workspace(request, stagingRoot),
  );
  static Future<VideoBoundedOutputReceipt> _local(
    String method,
    VideoBoundedOutputRequest request,
    String handle,
    String workspace,
  ) async {
    if (!_digest(handle)) {
      throw const VideoBoundedOutputException('invalid_request');
    }
    final receipt = VideoBoundedOutputReceipt._read(
      request,
      await _invoke(method, request._local(handle)),
      workspace,
    );
    if (receipt.handle != handle) {
      throw const VideoBoundedOutputException('protocol');
    }
    return receipt;
  }
}

class VideoBoundedOutputAllocation {
  VideoBoundedOutputAllocation._(this.request, this._workspace, this._guard) {
    result = _run();
  }
  static VideoBoundedOutputAllocation start(
    VideoBoundedOutputRequest request, {
    required VideoSaveWorkspace workspace,
    required void Function() checkCurrent,
  }) => VideoBoundedOutputAllocation._(
    request,
    workspace,
    _SourceGuard(checkCurrent),
  );
  final VideoBoundedOutputRequest request;
  final VideoSaveWorkspace _workspace;
  final _SourceGuard _guard;
  late final Future<VideoBoundedOutputLease> result;
  VideoBoundedOutputLease? _recovery;
  VideoBoundedOutputLease? get recovery => _recovery;
  bool _nativeOutcomeUnknown = false;
  bool get nativeOutcomeUnknown => _nativeOutcomeUnknown;
  Future<VideoBoundedOutputLease> _run() async {
    var invoked = false;
    try {
      await request._verify(_workspace, _guard);
      final process = await HostNativeProcessIdentity.read();
      await request._verify(_workspace, _guard);
      if (process.stamp != request.processStamp) {
        throw const VideoBoundedOutputException('process_changed');
      }
      invoked = true;
      final raw = await _invoke(
        'allocateBoundedVideoOutput',
        request.toPrivateJson(),
      );
      final receipt = VideoBoundedOutputReceipt._read(
        request,
        raw,
        _workspace.directory.path,
      );
      final lease = VideoBoundedOutputLease._(
        request,
        receipt,
        _workspace,
        _guard,
      );
      _recovery =
          lease; // Preserve original local ownership before late source checks.
      await request._verify(_workspace, _guard);
      lease.nativeDescriptor;
      return lease;
    } catch (error) {
      _nativeOutcomeUnknown =
          invoked &&
          recovery == null &&
          !(error is VideoBoundedOutputException &&
              error.code == 'unsupported');
      if (recovery != null) {
        _guard.invalidate(error);
        unawaited(
          recovery!.revoke().then<void>((_) {}, onError: (Object _) {}),
        );
      }
      rethrow;
    }
  }
}

class VideoBoundedOutputLease {
  VideoBoundedOutputLease._(
    this.request,
    this._last,
    this._workspace,
    this._guard,
  );
  final VideoBoundedOutputRequest request;
  final VideoSaveWorkspace _workspace;
  final _SourceGuard _guard;
  VideoBoundedOutputReceipt _last;
  VideoBoundedOutputReceipt get lastReceipt => _last;
  int get nativeDescriptor {
    _guard.check();
    if (_last.phase != 'allocated' ||
        _last.revoked ||
        _last.objectChanged ||
        _last.proxyReleased ||
        _last.sizeBytes == null ||
        _last._descriptor == null) {
      throw const VideoBoundedOutputException('unavailable');
    }
    return _last._descriptor!;
  }

  Future<VideoBoundedOutputReceipt> arm(int sessionId) async {
    if (sessionId < 1 || sessionId > _max) {
      throw const VideoBoundedOutputException('invalid_request');
    }
    try {
      await request._verify(_workspace, _guard);
    } catch (error) {
      // This boundary is strictly before the native arm method invocation.
      // Errors after _invoke below can never mint this evidence.
      throw VideoBoundedOutputArmNotInvoked._(error, this, sessionId);
    }
    try {
      final raw = await _invoke('armBoundedVideoOutput', {
        ...request._local(_last.handle),
        'sessionId': sessionId,
      });
      final candidate = VideoBoundedOutputReceipt._read(
        request,
        raw,
        _workspace.directory.path,
      );
      if (candidate.handle != _last.handle ||
          candidate.sessionId != sessionId ||
          candidate.phase != 'armed') {
        throw const VideoBoundedOutputException('protocol');
      }
      _last = candidate;
      await request._verify(_workspace, _guard);
    } catch (error) {
      _guard.invalidate(error);
      unawaited(revoke().then<void>((_) {}, onError: (Object _) {}));
      rethrow;
    }
    return _last;
  }

  Future<VideoBoundedOutputReceipt> query() =>
      _local('queryBoundedVideoOutput');
  Future<VideoBoundedOutputReceipt> revoke() =>
      _local('revokeBoundedVideoOutput');
  Future<VideoBoundedOutputReceipt> close() =>
      _local('closeBoundedVideoOutput');
  Future<VideoBoundedOutputReceipt> _local(String method) async =>
      _last = await VideoBoundedOutput._local(
        method,
        request,
        _last.handle,
        _workspace.directory.path,
      );
}

class _SourceGuard {
  _SourceGuard(this.current);
  final void Function() current;
  Object? _revoked;
  void invalidate(Object error) {
    _revoked ??= error;
  }

  void check() {
    if (_revoked != null) throw _revoked!;
    try {
      current();
    } catch (error) {
      _revoked = error;
      rethrow;
    }
  }
}

Future<Object?> _invoke(String method, Map<String, dynamic> args) async {
  try {
    return await _channel.invokeMethod<Object?>(method, args);
  } on MissingPluginException {
    throw const VideoBoundedOutputException('unsupported');
  } on PlatformException catch (error) {
    throw VideoBoundedOutputException(
      error.code == 'bounded_output_unsupported'
          ? 'unsupported'
          : 'native_unresolved',
    );
  }
}
