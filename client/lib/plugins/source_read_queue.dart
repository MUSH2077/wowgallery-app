import 'dart:async';
import 'package:dio/dio.dart';
import 'plugin_runtime.dart';

/// A card owns only this subscription. Moving into view promotes a pending
/// prefetch without restarting the transfer or cancelling another card.
class ThumbnailReadToken extends CancelToken {
  ThumbnailReadToken({
    required this.prefetch,
    this.recover,
    this.coverOnly = false,
  });

  /// Cached video cards may recover an image but never fetch a video as art.
  final bool coverOnly;

  /// Only consulted after a local miss. Results still require media validation.
  final Future<Map<String, dynamic>?> Function(CancelToken token)? recover;
  bool prefetch;
  void Function()? _wake;
  void promote() {
    prefetch = false;
    _wake?.call();
  }
}

/// Bounds asynchronous reads including their cancellation cleanup. A key may
/// be shared only for identical, already scoped requests. Never enqueue a
/// child operation that needs a slot in the same queue.
class SourceReadQueue<T> {
  SourceReadQueue({
    required this.limit,
    required this.perInstance,
    this.maxWaiting = 128,
    this.visibleLimit,
  });
  final int limit, perInstance, maxWaiting;
  final int? Function(String instance)? visibleLimit;
  final _waiting = <_Read<T>>[];
  final _running = <_Read<T>>{};
  final _byKey = <(String, Object), _Read<T>>{};
  bool _closed = false;
  static const _cancelled = PluginExecutionException(
    '请求已取消',
    code: 'cancelled',
  );

  Future<T> run(
    String instance,
    Object key,
    CancelToken subscriber,
    Future<T> Function(CancelToken) action,
  ) async {
    if (_closed || subscriber.isCancelled) throw _cancelled;
    final identity = (instance, key);
    var request = _byKey[identity];
    if (request == null) {
      if (_waiting.length >= maxWaiting) {
        throw const PluginExecutionException('读取队列繁忙，请稍后重试', code: 'read_busy');
      }
      request = _Read<T>(identity, action);
      _byKey[identity] = request;
      _waiting.add(request);
    }
    final read = request;
    final result = Completer<T>();
    read.clients[result] = subscriber;
    if (subscriber is ThumbnailReadToken) subscriber._wake = _pump;
    // Detach the subscription once it settles. An individual cancellation
    // must never abort a request still needed by another listener.
    unawaited(
      subscriber.whenCancel.then((_) {
        if (!read.clients.containsKey(result)) return;
        read.clients.remove(result);
        if (read.clients.isEmpty) _forget(read);
        result.completeError(_cancelled);
      }),
    );
    _pump();
    try {
      return await result.future;
    } finally {
      if (subscriber is ThumbnailReadToken) subscriber._wake = null;
    }
  }

  void _forget(_Read<T> read) {
    if (identical(_byKey[read.key], read)) _byKey.remove(read.key);
    _waiting.remove(read);
    read.token.cancel();
  }

  void _pump() {
    while (!_closed && _running.length < limit) {
      _Read<T>? candidate, extra, background;
      for (final read in _waiting) {
        final running = _running.where((r) => r.key.$1 == read.key.$1).length;
        if (running >= perInstance) {
          // Borrow idle capacity only after all instances have had their
          // normal visible slots. Background reads never receive a boost.
          if (extra == null &&
              !read.prefetch &&
              visibleLimit != null &&
              running < (visibleLimit!(read.key.$1) ?? perInstance)) {
            extra = read;
          }
          continue;
        }
        if (!read.prefetch) {
          candidate = read;
          break;
        }
        if (!_running.any((r) => r.prefetch)) background ??= read;
      }
      candidate ??= extra ?? background;
      if (candidate == null) return;
      _waiting.remove(candidate);
      _running.add(candidate);
      unawaited(_execute(candidate));
    }
  }

  Future<void> _execute(_Read<T> read) async {
    try {
      final value = await read.action(read.token);
      for (final e in read.clients.entries) {
        if (e.value.isCancelled) {
          e.key.completeError(_cancelled);
        } else {
          e.key.complete(value);
        }
      }
    } catch (error, stack) {
      for (final client in read.clients.keys) {
        client.completeError(error, stack);
      }
    } finally {
      read.clients.clear();
      _running.remove(read);
      if (identical(_byKey[read.key], read)) _byKey.remove(read.key);
      _pump();
    }
  }

  /// Cancel queued and running reads. Active slots remain occupied until the
  /// underlying operation settles, even after callers stop waiting.
  void cancel([String? instance]) {
    for (final read in _byKey.values.toList()) {
      if (instance != null && read.key.$1 != instance) continue;
      _forget(read);
      for (final client in read.clients.keys) {
        client.completeError(_cancelled);
      }
      read.clients.clear();
    }
  }

  void close() {
    _closed = true;
    cancel();
  }
}

class _Read<T> {
  _Read(this.key, this.action);
  final (String, Object) key;
  final Future<T> Function(CancelToken) action;
  final token = CancelToken();
  final clients = <Completer<T>, CancelToken>{};
  bool get prefetch =>
      clients.values.every((t) => t is ThumbnailReadToken && t.prefetch);
}
