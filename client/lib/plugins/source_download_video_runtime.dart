part of 'source_downloads.dart';

// A replacement provider or SQLite connection must find the original warm
// execution, including a lost persistence reply after native claims settled.
final _videoDownloadScopes = <Object, _VideoDownloadScope>{};

class _VideoDownloadScope {
  _VideoDownloadScope(this.identity, this.store, this.providedResources);
  final Object identity;
  SourceDownloadStore store;
  final VideoSaveExecutionResources? providedResources;
  final writes = LocalWriteQueue();
  final queues = <SourceDownloadQueue>{};
  final jobs = <String, _VideoDownloadJob>{};
  final stopped = <String>{};
  int pendingCancellations = 0;
  Future<VideoSaveExecutionResources>? _resources;
  Future<void>? closing;

  Future<VideoSaveExecutionResources> resources() =>
      _resources ??= Future<VideoSaveExecutionResources>.sync(() async {
        if (providedResources != null) return providedResources!;
        final root = await VideoPublicationBridge(
          // This obtains a host-private directory, not source authority.
          isCurrent: () => true,
        ).stagingRoot();
        return VideoSaveExecutionResources.open(root);
      });

  void refresh(String id, {SourceDownloadStore? observedStore}) {
    final rows = (observedStore ?? store)
        .loadCurrent()
        .where((row) => row.id == id)
        .toList();
    if (rows.length != 1) throw StateError('Original video download changed');
    for (final queue in queues.toList()) {
      if (!queue._closed && queue._records.containsKey(id)) {
        queue._update(id, (_) => rows.single);
      }
    }
  }

  Future<void> detach(SourceDownloadQueue queue) async {
    queues.remove(queue);
    if (queues.isNotEmpty) return;
    for (final job in jobs.values.toList()) {
      unawaited(job.pause());
    }
    await closeIfIdle();
  }

  Future<void> closeIfIdle() {
    if (closing != null) return closing!;
    if (queues.isNotEmpty || jobs.isNotEmpty || pendingCancellations != 0) {
      return Future.value();
    }
    final next = _close();
    closing = next;
    next.whenComplete(() => closing = null).ignore();
    return next;
  }

  Future<void> _close() async {
    if (queues.isNotEmpty || jobs.isNotEmpty || pendingCancellations != 0) {
      return;
    }
    final resources = _resources;
    if (resources != null && providedResources == null) {
      try {
        await (await resources).close();
      } catch (_) {
        // A warm owner which did not settle is never replaced by a new fence.
        return;
      }
    }
    if (queues.isEmpty &&
        jobs.isEmpty &&
        pendingCancellations == 0 &&
        identical(_videoDownloadScopes[identity], this)) {
      _videoDownloadScopes.remove(identity);
    }
  }
}

class _VideoDownloadJob {
  _VideoDownloadJob(this.scope, this.queue, this.task, {required bool cancel})
    : _cancelled = cancel,
      _cursor = task.videoTask {
    result = _run();
    result.ignore();
  }
  final _VideoDownloadScope scope;
  final SourceDownloadQueue queue;
  final SourceDownload task;
  VideoSaveTaskState? _cursor;
  VideoSaveExecution? execution;
  late final Future<void> result;
  bool _cancelled, _paused = false, running = true;
  bool accountingUnknown = false;
  bool get retained =>
      accountingUnknown ||
      execution?.retainsResources == true ||
      execution?.persistenceOutcomeUnknown == true ||
      execution?.nativeOutcomeUnknown == true ||
      execution?.publicationOutcomeUnknown == true;

  void checkOwner() => _checkOwnerFrom(scope.store);

  void _checkOwnerFrom(SourceDownloadStore store) {
    if (!identical(scope.jobs[task.id], this)) {
      throw StateError('Original video execution changed');
    }
    final rows = store.loadCurrent().where((row) => row.id == task.id).toList();
    if (rows.length != 1 ||
        jsonEncode(rows.single.videoSelection?.toJson()) !=
            jsonEncode(task.videoSelection?.toJson()) ||
        rows.single.videoRecoveryBlocked ||
        rows.single._hasVideoExecution &&
            rows.single._videoExecution !=
                (execution?.state ?? _cursor)?.binding.executionId) {
      throw StateError('Original video owner changed');
    }
  }

  Future<void> persist(VideoSaveTaskState next, {String? commitUri}) =>
      scope.writes.run(() async {
        final store = scope.store;
        await store.database!.load();
        _checkOwnerFrom(store);
        await store.persistVideoState(
          task.id,
          expected: _cursor,
          next: next,
          commitUri: commitUri,
        );
        _cursor = next;
        scope.refresh(task.id, observedStore: store);
      });

  Future<void> pause() async {
    _paused = true;
    await execution?.pause();
  }

  Future<void> cancel() async {
    _cancelled = true;
    await execution?.cancel();
  }

  Future<void> _run() async {
    // The entry is inserted synchronously before this continuation runs.
    await Future<void>.value();
    try {
      final resources = await scope.resources();
      checkOwner();
      if (_paused && !_cancelled) {
        await _account(status: 'paused');
        return;
      }
      execution = VideoSaveExecution.start(
        registry: queue.registry,
        selection: task.videoSelection!,
        taskId: task.id,
        displayName: task.fileName,
        resources: resources,
        persist: persist,
        checkOwner: checkOwner,
        initial: _cursor,
        initialCommittedUri: task.localUri,
        sourceFolder: _cancelled || _cursor?.publication != null
            ? null
            : loadLocalAppPreferences(
                scope.store.preferences,
              ).downloadSingleFolder
            ? null
            : queue.registry.store.find(task.ref.work.instanceId).pluginId,
        muxExecutor: queue.videoMuxExecutor,
        probeExecutor: queue.videoProbeExecutor,
        cancelRequested: _cancelled,
      );
      await _settle(execution!.result);
    } catch (error) {
      await _account(
        status: retained ? 'paused' : 'failed',
        error: retained ? '视频保存结果待核对，原任务和断点已保留' : '视频保存失败，请重试',
        cause: error,
      );
    } finally {
      running = false;
      if (!retained && identical(scope.jobs[task.id], this)) {
        scope.jobs.remove(task.id);
      }
      await scope.closeIfIdle();
      for (final observer in scope.queues.toList()) {
        if (!observer._closed) unawaited(observer.pump());
      }
    }
  }

  Future<void> _settle(Future<VideoSaveExecutionOutcome> pending) async {
    final outcome = await pending;
    await _account(
      status: switch (outcome.disposition) {
        VideoSaveExecutionDisposition.published => 'completed',
        VideoSaveExecutionDisposition.cancelled => 'cancelled',
        _ => 'paused',
      },
      error:
          outcome.disposition ==
              VideoSaveExecutionDisposition.needsReconciliation
          ? '视频保存结果待核对，原任务和断点已保留'
          : null,
    );
  }

  Future<void> _account({
    required String status,
    String? error,
    Object? cause,
  }) async {
    const releaseQaSuite = String.fromEnvironment(
      'WOWGALLERY_RELEASE_QA_SUITE',
    );
    const traceFailure =
        releaseQaSuite == 'bilibili-content' ||
        releaseQaSuite == 'bilibili-original-save';
    final qaFailureCode = traceFailure && cause != null
        ? videoSaveFailureCode(cause)
        : null;
    try {
      await scope.writes.run(() async {
        final store = scope.store;
        await store.database!.load();
        _checkOwnerFrom(store);
        final rows = store.loadCurrent();
        final updatedRows = [
          for (final row in rows)
            row.id == task.id
                ? row.update(
                    status: status,
                    progress: status == 'completed' ? 1 : row.progress,
                    error: error,
                    errorDetails: cause == null
                        ? null
                        : {
                            ...ErrorMessage.capture(cause).toJson(),
                            if (qaFailureCode != null)
                              'videoSaveCode': qaFailureCode,
                            if (traceFailure)
                              'videoSaveErrorType': cause.runtimeType
                                  .toString(),
                          },
                  )
                : row,
        ];
        await store.save(updatedRows);
        if (status == 'completed') {
          final completed = updatedRows
              .where((row) => row.id == task.id)
              .firstOrNull;
          final uri = completed?.localUri;
          if (completed != null &&
              uri != null &&
              extractMediaStoreId(uri) != null) {
            await store.database!.upsertWorkLocalMedia(
              WorkLocalMediaBinding.create(
                workRef: completed.ref.work,
                assetId: completed.ref.id,
                variantId: completed.ref.variantId,
                quality: completed.ref.quality,
                format: completed.format,
                localUri: uri,
                displayName: completed.fileName,
                mimeType: completed.mimeType,
              ),
            );
          }
        }
        accountingUnknown = false;
        scope.refresh(task.id, observedStore: store);
      });
    } catch (_) {
      accountingUnknown = true;
      for (final observer in scope.queues) {
        observer._videoPersistenceFailure();
      }
    }
  }

  Future<void> reconcile() async {
    await result;
    if (!identical(scope.jobs[task.id], this)) return;
    if (execution == null) return;
    running = true;
    try {
      await _settle(execution!.reconcile());
    } catch (_) {
      await _account(status: 'paused', error: '视频保存结果待核对，原任务和断点已保留');
    } finally {
      running = false;
      if (!retained && identical(scope.jobs[task.id], this)) {
        scope.jobs.remove(task.id);
      }
      await scope.closeIfIdle();
    }
  }
}

extension _CompleteVideoDownloads on SourceDownloadQueue {
  Future<void> _dispatchVideo(
    _VideoDownloadScope scope,
    String id,
  ) => scope.writes.run(() async {
    if (_closed ||
        scope.stopped.contains(id) ||
        scope.jobs.containsKey(id) ||
        _removingRecords.contains(id)) {
      return;
    }
    final store = scope.store;
    await store.database!.load();
    if (_closed || scope.stopped.contains(id) || scope.jobs.containsKey(id)) {
      return;
    }
    final rows = store.loadCurrent().where((row) => row.id == id).toList();
    if (rows.length != 1) throw StateError('Original video download changed');
    final current = rows.single;
    scope.refresh(id, observedStore: store);
    if (current.status != 'running' ||
        current.videoRecoveryBlocked ||
        current.videoSelection == null) {
      return;
    }
    final limit = loadLocalAppPreferences(
      store.preferences,
    ).downloadConcurrency;
    final active =
        scope.jobs.values
            .where(
              (job) => job.running || job.execution?.retainsResources == true,
            )
            .length +
        scope.queues.fold<int>(
          0,
          (count, queue) => count + queue._running.length,
        );
    if (active >= limit) {
      // Capacity is reserved with owner insertion, after all earlier awaits.
      // Preserve every other durable row and leave this work retryable.
      await store.save([
        for (final row in store.loadCurrent())
          row.id == id ? row.update(status: 'queued') : row,
      ]);
      scope.refresh(id, observedStore: store);
      return;
    }
    final job = _VideoDownloadJob(scope, this, current, cancel: false);
    scope.jobs[id] = job;
  });

  Future<({_VideoDownloadJob? job, bool created})> _cancelVideoOwner(
    _VideoDownloadScope scope,
    SourceDownload intent,
  ) async {
    // Retain the same scope before yielding: disposing the last queue while a
    // prior write settles must not let a replacement lose this cancel intent.
    scope.pendingCancellations++;
    try {
      // Pending additions/metadata belong to the queue tail. Wait outside the
      // shared scope, since that tail may itself need the shared writer.
      await _writes;
      return await scope.writes.run(() async {
        final existing = scope.jobs[intent.id];
        if (existing != null) return (job: existing, created: false);
        final store = scope.store;
        await store.database!.load();
        final rows = store.loadCurrent();
        final matches = rows.where((row) => row.id == intent.id).toList();
        if (matches.isEmpty) {
          return (job: null, created: false); // A removal already won.
        }
        if (matches.length != 1) {
          throw StateError('Original video download changed');
        }
        final current = matches.single;
        if (current.videoRecoveryBlocked ||
            current.videoSelection == null ||
            jsonEncode(current.videoSelection!.toJson()) !=
                jsonEncode(intent.videoSelection!.toJson()) ||
            intent._hasVideoExecution &&
                current._videoExecution != intent._videoExecution) {
          throw StateError('Original video owner changed');
        }
        if (!current._hasVideoExecution) {
          // This is accounting only. It needs no native root or budget, and a
          // stale queue snapshot must not resurrect an already removed row.
          await store.save([
            for (final row in rows)
              row.id == intent.id ? row.update(status: 'cancelled') : row,
          ]);
          scope.refresh(intent.id, observedStore: store);
          return (job: null, created: false);
        }
        final job = _VideoDownloadJob(scope, this, current, cancel: true);
        scope.jobs[intent.id] = job;
        return (job: job, created: true);
      });
    } finally {
      scope.pendingCancellations--;
      await scope.closeIfIdle();
    }
  }

  _VideoDownloadScope? get _attachedVideoScope {
    for (final scope in _videoDownloadScopes.values) {
      if (scope.queues.contains(this)) return scope;
    }
    return null;
  }

  Future<_VideoDownloadScope> _scopeForVideo() =>
      _videoScope ??= Future<_VideoDownloadScope>.sync(() async {
        final db = persistence.database;
        if (db == null) throw StateError('Video saving requires HostDatabase');
        final identity = await db.videoExecutionScopeIdentity();
        await _videoDownloadScopes[identity]?.closing;
        final scope = _videoDownloadScopes[identity] ??= _VideoDownloadScope(
          identity,
          persistence,
          videoResources,
        );
        if (!_closed) {
          scope.store = persistence;
          scope.queues.add(this);
          for (final job in scope.jobs.values) {
            if (job.retained &&
                !job.running &&
                _records.containsKey(job.task.id)) {
              _update(
                job.task.id,
                (row) =>
                    row.update(status: 'paused', error: '视频保存结果待核对，原任务和断点已保留'),
              );
            }
          }
        }
        return scope;
      });

  Future<T> _videoWrite<T>(Future<T> Function() write) async {
    final scope = _videoScope;
    if (scope == null) return write();
    return (await scope).writes.run(() async {
      // Another connection may have committed a private cursor. Refresh this
      // connection before forming an ordinary snapshot; the SQL CAS still
      // checks concurrent changes again inside its transaction.
      await persistence.database!.load();
      return write();
    });
  }

  void _refreshVideoCursors() {
    if (_attachedVideoScope == null) return;
    final durable = {for (final row in persistence.loadCurrent()) row.id: row};
    for (final task in value.toList()) {
      final actual = durable[task.id];
      if (actual == null || !actual._hasVideoExecution) continue;
      if (actual.videoTask != null &&
          !task._matchesVideoState(actual.videoTask!)) {
        throw StateError('Original video selection changed');
      }
      final refreshed = task
          ._recovery(
            state: actual.videoTask,
            execution: actual._videoExecution,
            hasExecution: actual._hasVideoExecution,
            blocked: actual.videoRecoveryBlocked,
          )
          .update(localUri: actual.localUri, error: task.error);
      if (_closed) {
        _progress[task.id] = refreshed;
      } else {
        _update(task.id, (_) => refreshed);
      }
    }
  }

  Future<void> _videoAction(SourceDownload task, String action) async {
    if (task.videoRecoveryBlocked || task.videoSelection == null) {
      throw StateError('视频任务的恢复信息尚未核对，请保留记录后重试。');
    }
    final scope = await _scopeForVideo();
    if (_closed) return;
    final existing = scope.jobs[task.id];
    if (action == 'pause' || action == 'cancel') {
      // Dispatch may be awaiting SQLite before an execution exists to cancel.
      // Retain intent before any await or raw-row refresh can overwrite it.
      scope.stopped.add(task.id);
    }
    if (action == 'pause') {
      await existing?.pause();
      _update(task.id, (row) => row.update(status: 'paused'));
      await _persist();
      return;
    }
    if (action == 'cancel') {
      if (existing == null && !task._hasVideoExecution) {
        // Reflect a stop requested before dispatch while its durable write
        // waits behind the shared reader. The stop fence already blocks work.
        _update(task.id, (row) => row.update(status: 'cancelled'));
      }
      final decision = await _cancelVideoOwner(scope, task);
      final job = decision.job;
      if (job != null) {
        await job.cancel();
        await job.result;
        if (!decision.created && job.retained) await job.reconcile();
      }
      unawaited(pump());
      return;
    }
    if (existing != null) {
      await existing.reconcile();
      if (scope.jobs.containsKey(task.id)) return;
    }
    final latest = taskListenable(task.id).value;
    if (latest == null) return;
    if (latest.videoTask?.phase == VideoSaveTaskPhase.acknowledged ||
        latest.videoTask?.phase == VideoSaveTaskPhase.cancelled) {
      return;
    }
    scope.stopped.remove(task.id);
    _update(task.id, (row) => row.update(status: 'queued'));
    await _persist();
    unawaited(pump());
  }
}
