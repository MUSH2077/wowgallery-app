part of 'source_registry.dart';

extension SourceAssetFingerprints on SourceRegistry {
  /// Only an already cached, explicitly labelled thumbnail of this exact asset
  /// is eligible. A miss returns null; it never resolves or fetches content.
  /// The caller owns feed/route visibility through both guards. Errors remain
  /// observable; the host does not silently rebuild damaged/future databases.
  Future<FingerprintResult?> fingerprintCachedThumbnail(
    AssetRef asset, {
    required PluginCancellation cancellation,
    required bool Function() isCurrent,
  }) => _fingerprints.compute(asset, cancellation, isCurrent);
}

class _CachedFingerprintInput {
  _CachedFingerprintInput(
    this.file,
    this.lease,
    this.authorize,
    this.isCurrent,
  );
  final File file;
  final CacheLease lease;
  final Future<void> Function() authorize;
  final bool Function() isCurrent;
}

/// Registry-owned admission, authorization and shutdown. No request backlog and
/// no exposed filesystem input: all bytes come from the shared media cache.
class _SourceAssetFingerprints {
  _SourceAssetFingerprints(this.registry);
  final SourceRegistry registry;
  final _worker = AssetFingerprintWorker();
  bool _closed = false, _busy = false, _poisoned = false;
  PluginCancellation? _activeCancellation;
  Future<void>? _settled;
  Future<void>? _closing;
  SourceCloseFailure? _closeFailure;

  Future<FingerprintResult?> compute(
    AssetRef asset,
    PluginCancellation cancellation,
    bool Function() isCurrent,
  ) {
    if (asset.quality != 'thumbnail' || asset.variantId != null) {
      throw ArgumentError('Fingerprint input must be an exact thumbnail');
    }
    cancellation.check();
    if (_closed) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    if (_poisoned || !_worker.terminationConfirmed) {
      throw StateError('Fingerprint resources require process restart');
    }
    if (_busy) {
      throw const PluginExecutionException('指纹任务正在运行', code: 'busy');
    }
    _busy = true;
    // A synchronous lifecycle notification can reenter close from a guard.
    // Publish the settlement future before invoking any caller-supplied code.
    final settled = Completer<void>();
    _settled = settled.future;
    final pending = Future<FingerprintResult?>.sync(
      () => _compute(asset, cancellation, isCurrent),
    );
    unawaited(
      pending.then<void>(
        (_) => settled.complete(),
        onError: (Object _, StackTrace __) => settled.complete(),
      ),
    );
    return pending;
  }

  Future<FingerprintResult?> _compute(
    AssetRef asset,
    PluginCancellation callerCancellation,
    bool Function() callerCurrent,
  ) async {
    final cancellation = PluginCancellation();
    _activeCancellation = cancellation;
    _CachedFingerprintInput? input;
    AssetFingerprintCache? features;
    final featureLeases = <CacheLease>[];
    StreamSubscription<int>? activation;
    Timer? cancellationTimer;
    void Function()? observe;
    ({Future<void> Function() authorize, void Function() check})? publication;
    try {
      final instance = registry.store.find(asset.work.instanceId);
      final snapshot = registry._contexts.capture(instance);
      final epoch = registry.packages.activationEpoch(instance.pluginId);
      var revoked = false;
      bool current() =>
          !_closed &&
          !cancellation.isCancelled &&
          !callerCancellation.isCancelled &&
          !revoked &&
          callerCurrent() &&
          registry._contexts.canAdvanceCredentials(snapshot) &&
          registry.packages.activationEpoch(instance.pluginId) == epoch &&
          !registry.accountNeedsLogin(instance.id) &&
          (input?.isCurrent() ?? true);
      void check() {
        callerCancellation.check();
        if (_closed) {
          throw const PluginExecutionException('请求已取消', code: 'cancelled');
        }
        if (!current()) {
          throw const PluginExecutionException(
            '媒体访问上下文已变化',
            code: 'auth_changed',
          );
        }
      }

      observe = () {
        if (!current()) {
          revoked = true;
          cancellation.cancel(reason: PluginCancellationReason.accountChanged);
        }
      };
      // The caller may reuse a long-lived cancellation token. A removable
      // timer avoids retaining one Future listener for every completed task.
      cancellationTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
        if (callerCancellation.isCancelled) {
          cancellation.cancel();
        } else {
          observe?.call();
        }
      });
      Future<T> waitLocal<T>(Future<T> value) async {
        try {
          return await cancellation.wait(
            value.timeout(const Duration(seconds: 1)),
          );
        } catch (_) {
          check();
          rethrow;
        }
      }

      registry.store.addListener(observe);
      activation = registry.packages.activationChanges.listen(
        (_) => observe?.call(),
      );
      check();
      // Prepare the actual manager before acquiring a lease (never the legacy
      // retainMedia no-op when the shared cache has not been prepared).
      final cache = await waitLocal(registry.prepareCache());
      check();
      input = await registry._mediaCache.fingerprintInput(
        asset,
        cache,
        check,
        (value) => waitLocal(value),
      );
      check();
      if (input == null) return null;
      final selected = input;
      for (final suffix in ['', '-journal', '-wal', '-shm']) {
        featureLeases.add(
          cache.retain(
            File(
              p.join(
                cache.temporary.path,
                'asset-fingerprints',
                'features.sqlite3$suffix',
              ),
            ),
          ),
        );
      }
      features = await registry.openFingerprintFeatureCache(cache.temporary);
      check();
      final featureCache = features;
      final ticket = featureCache.ticket(
        cancellation: cancellation,
        isCurrent: current,
      );
      final answer = await _worker.compute(
        selected.file,
        cancellation: cancellation,
        isCurrent: current,
        lookup: (digest) async {
          check();
          await selected.authorize();
          final feature = await featureCache.lookup(digest, ticket: ticket);
          check();
          return feature;
        },
      );
      check();
      await selected.authorize();
      check();
      if (answer.status == FingerprintStatus.ready && !answer.fromCache) {
        final stored = await featureCache.store(
          answer.feature!,
          ticket: ticket,
        );
        check();
        if (stored != FingerprintCacheWriteStatus.stored) {
          throw StateError('Fingerprint feature was not committed: $stored');
        }
      }
      await selected.authorize();
      check();
      publication = (authorize: selected.authorize, check: check);
      return answer;
    } finally {
      var databaseClosed = false;
      try {
        try {
          // Start both cleanup owners even if either synchronously throws.
          // Keep source/route observations alive through the actual SQL close.
          await settleSourceClosures({
            'database': () async {
              await features?.close();
              databaseClosed = true;
            },
            'activationObserver': () async {
              await activation?.cancel();
            },
          });
        } catch (error, stack) {
          _poisoned = true;
          _closeFailure = (error: error, stack: stack);
          rethrow;
        }
        if (publication case final guard?) {
          guard.check();
          await guard.authorize();
          // There are no more awaits before releasing the input and returning.
          guard.check();
        }
      } finally {
        cancellationTimer?.cancel();
        cancellation.cancel();
        if (observe != null) registry.store.removeListener(observe);
        if (databaseClosed) {
          for (final lease in featureLeases) {
            lease.release();
          }
        }
        // An unconfirmed isolate must never lose its input lease. This worker
        // is poisoned and admits no replacement; retain that bounded lease.
        if (databaseClosed && _worker.terminationConfirmed) {
          input?.lease.release();
        }
        _activeCancellation = null;
        _busy = false;
      }
    }
  }

  Future<void> close() {
    if (_closing case final closing?) return closing;
    final completed = Completer<void>();
    final closing = _closing = completed.future;
    _closed = true;
    unawaited(
      settleSourceClosures({
        'cancellation': () => _activeCancellation?.cancel(
          reason: PluginCancellationReason.disposed,
        ),
        'worker': () => _worker.dispose(),
        'request': () async {
          await _settled;
          if (_closeFailure case final failure?) {
            Error.throwWithStackTrace(failure.error, failure.stack);
          }
          if (!_worker.terminationConfirmed) {
            throw StateError('Fingerprint worker exit was not confirmed');
          }
        },
      }).then<void>(
        (_) => completed.complete(),
        onError: (Object error, StackTrace stack) =>
            completed.completeError(error, stack),
      ),
    );
    return closing;
  }
}
