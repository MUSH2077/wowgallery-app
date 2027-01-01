import 'bookmark_linkage.dart';
import 'package:wowgallery/plugins/source_media_policy.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../core/host_cache.dart';
import '../core/error_message.dart';
import '../core/preferences.dart';
import '../core/preference_store.dart';
import '../core/local_write_queue.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'plugin_runtime.dart';
import 'source_registry.dart';
import 'plugin_packages.dart';
import 'saved_media_availability.dart';
import 'animation_export.dart';
import 'download_file_name.dart';
import 'video_save_selection.dart';
import 'video_save_task_state.dart';
import 'video_save_execution.dart';
import 'video_publication.dart';
import 'lossless_video_mux.dart';
import 'video_save_native_inspection.dart';
import '../library/host_database.dart';

part 'source_download_video_runtime.dart';

class DownloadEnqueueResult {
  const DownloadEnqueueResult({
    this.added = 0,
    this.queued = 0,
    this.saved = 0,
    this.unavailable = 0,
  });
  final int added, queued, saved, unavailable;
}

class SourceDownload {
  const SourceDownload({
    required this.id,
    required this.ref,
    required this.fileName,
    required this.mimeType,
    this.status = 'queued',
    this.format = 'original',
    this.progress = 0,
    this.localUri,
    this.error,
    this.errorDetails,
    this.createdAt,
    this.videoSelection,
  }) : _videoTask = null,
       _videoExecution = null,
       _hasVideoExecution = false,
       videoRecoveryBlocked = false;
  const SourceDownload._({
    required this.id,
    required this.ref,
    required this.fileName,
    required this.mimeType,
    required this.status,
    required this.format,
    required this.progress,
    required this.localUri,
    required this.error,
    required this.errorDetails,
    required this.createdAt,
    required this.videoSelection,
    required this._videoTask,
    required this._videoExecution,
    required this._hasVideoExecution,
    required this.videoRecoveryBlocked,
  });
  final String id, fileName, mimeType, status, format;
  final AssetRef ref;
  final double progress;
  final String? localUri, error, createdAt;
  final Map<String, dynamic>? errorDetails;
  final VideoSaveSelection? videoSelection;
  final VideoSaveTaskState? _videoTask;
  final Object? _videoExecution;
  final bool _hasVideoExecution;
  final bool videoRecoveryBlocked;
  VideoSaveTaskState? get videoTask => _videoTask;
  bool get _completeVideoRecord => videoSelection != null || _hasVideoExecution;
  bool get _videoRemovalBlocked =>
      videoRecoveryBlocked ||
      _hasVideoExecution &&
          (_videoTask == null ||
              !{
                VideoSaveTaskPhase.acknowledged,
                VideoSaveTaskPhase.cancelled,
              }.contains(_videoTask.phase));

  SourceDownload _recovery({
    required VideoSaveTaskState? state,
    required Object? execution,
    required bool hasExecution,
    required bool blocked,
  }) => SourceDownload._(
    id: id,
    ref: ref,
    fileName: fileName,
    mimeType: mimeType,
    format: format,
    status: blocked ? 'paused' : status,
    progress: progress,
    localUri: localUri,
    error: blocked ? '视频恢复记录无法核对，请保留此任务以便检查' : error,
    errorDetails: blocked ? null : errorDetails,
    createdAt: createdAt,
    videoSelection: videoSelection,
    videoTask: state,
    videoExecution: execution,
    hasVideoExecution: hasExecution,
    videoRecoveryBlocked: blocked,
  );

  /// Only host execution may attach this private owner. Public JSON deliberately
  /// omits it and cannot reacquire an orphan through a matching task ID.
  SourceDownload withVideoTask(VideoSaveTaskState state) {
    if (videoRecoveryBlocked ||
        _hasVideoExecution && _videoExecution != state.binding.executionId ||
        _videoTask != null &&
            _videoTask.binding.digest != state.binding.digest) {
      throw StateError('Original video execution must be retained');
    }
    if (!_matchesVideoState(state)) {
      throw const FormatException('Video execution does not match download');
    }
    return _recovery(
      state: state,
      execution: state.binding.executionId,
      hasExecution: true,
      blocked: false,
    );
  }

  bool _matchesVideoState(VideoSaveTaskState state) =>
      _matchesVideoSelection &&
      id == state.binding.taskId &&
      jsonEncode(videoSelection!.toJson()) ==
          jsonEncode(state.binding.selection.toJson());
  bool get _matchesVideoSelection =>
      videoSelection != null &&
      mimeType == videoSelection!.mimeType &&
      format == 'original' &&
      ref.quality == 'original' &&
      ref.work.instanceId == videoSelection!.ref.work.instanceId &&
      ref.work.id == videoSelection!.ref.work.id &&
      ref.id == videoSelection!.ref.id &&
      ref.variantId == videoSelection!.variantId;
  bool get supported =>
      SourceMediaItem.fromJson({'mimeType': mimeType}).imageSupported ||
      sourceHostPlayableMimeTypes.contains(mimeType) ||
      mimeType == 'application/zip' && ref.quality == 'animation';
  SourceDownload update({
    String? status,
    double? progress,
    String? localUri,
    String? error,
    Map<String, dynamic>? errorDetails,
  }) => SourceDownload._(
    id: id,
    ref: ref,
    fileName: fileName,
    mimeType: mimeType,
    format: format,
    status: status ?? this.status,
    progress: progress ?? this.progress,
    localUri: localUri ?? this.localUri,
    error: error,
    errorDetails: error == null
        ? null
        : errorDetails ?? ErrorMessage.capture(error).toJson(),
    createdAt: createdAt,
    videoSelection: videoSelection,
    videoTask: _videoTask,
    videoExecution: _videoExecution,
    hasVideoExecution: _hasVideoExecution,
    videoRecoveryBlocked: videoRecoveryBlocked,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'ref': ref.toJson(),
    'fileName': fileName,
    'mimeType': mimeType,
    'format': format,
    'status': status,
    'progress': progress,
    'localUri': localUri,
    'error': error,
    if (errorDetails != null) 'errorDetails': errorDetails,
    'createdAt': createdAt,
    if (videoSelection != null) 'videoSelection': videoSelection!.toJson(),
  };
  factory SourceDownload.fromJson(Map<String, dynamic> json) =>
      _decode(json, validateSelection: true);
  static SourceDownload _decode(
    Map<String, dynamic> json, {
    required bool validateSelection,
    bool pauseRunning = true,
  }) {
    final ref = jsonMap(json['ref']);
    final result = SourceDownload(
      id: json['id'] as String,
      ref: AssetRef(
        WorkRef(ref['instanceId'] as String, ref['workId'] as String),
        ref['id'] as String,
        quality: ref['quality'] as String? ?? 'original',
        variantId: ref['variantId'] as String?,
      ),
      fileName: json['fileName'] as String,
      mimeType:
          json['mimeType'] as String? ??
          sourceHostFileMime(json['fileName'] as String),
      format: json['format'] == 'gif' ? 'gif' : 'original',
      status: pauseRunning && json['status'] == 'running'
          ? 'paused'
          : json['status'] as String? ?? 'queued',
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
      localUri: json['localUri'] as String?,
      error: json['error'] as String?,
      errorDetails: json['errorDetails'] is Map
          ? jsonMap(json['errorDetails'])
          : null,
      createdAt: json['createdAt'] as String?,
      videoSelection: json['videoSelection'] == null
          ? null
          : VideoSaveSelection.fromJson(jsonMap(json['videoSelection'])),
    );
    if (validateSelection &&
        result.videoSelection != null &&
        !result._matchesVideoSelection) {
      throw const FormatException(
        'Saved video selection conflicts with download reference',
      );
    }
    return result;
  }
}

class SourceDownloadStore {
  const SourceDownloadStore(this.preferences, {this.database});
  final HostDatabase? database;
  final SharedPreferences preferences;
  static const key = 'wowgallery_source_downloads_v2';
  static const migration = 'wowgallery_source_download_migration_v2';
  static const videoPrivateKey = 'wowgallery_video_save_private_v1';
  static const _privateScope = 'video-save-private-v1';
  static final _queues = Expando<LocalWriteQueue>();

  dynamic _readPrivate() =>
      database?.read(_privateScope) ??
      jsonDecode(
        readLocalPreference<String>(preferences, videoPrivateKey) ?? '{}',
      );

  List<SourceDownload> load() => _load(pauseRunning: true);

  /// Live queue reads keep the recorded status. Cold recovery/import still
  /// pauses interrupted work; neither view is an independent SQL CAS proof.
  List<SourceDownload> loadCurrent() => _load(pauseRunning: false);

  List<SourceDownload> _load({required bool pauseRunning}) {
    // A broken private document must quarantine affected rows, not make their
    // existing execution look new. Leave the original bytes available to repair.
    Map<String, dynamic>? private;
    try {
      final raw = _readPrivate();
      if (raw is Map) private = jsonMap(raw);
    } on FormatException {
      /* no adoption */
    } on TypeError {
      /* no adoption */
    }
    return jsonMaps(
      database?.read('downloads') ??
          jsonDecode(readLocalPreference<String>(preferences, key) ?? '[]'),
    ).map((raw) {
      final task = SourceDownload._decode(
        raw,
        validateSelection: !raw.containsKey('_videoSaveExecution'),
        pauseRunning: pauseRunning,
      );
      if (!raw.containsKey('_videoSaveExecution')) return task;
      final execution = raw['_videoSaveExecution'];
      VideoSaveTaskState? state;
      try {
        if (execution is String &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(execution) &&
            private?[execution] is Map) {
          final parsed = VideoSaveTaskState.fromPrivateJson(
            jsonMap(private![execution]),
          );
          if (parsed.binding.executionId == execution &&
              task._matchesVideoState(parsed)) {
            state = parsed;
          }
        }
      } on FormatException {
        /* retain original ownership for reconciliation */
      } on TypeError {
        /* malformed state cannot grant a new execution */
      }
      return task._recovery(
        state: state,
        execution: execution,
        hasExecution: true,
        blocked: state == null,
      );
    }).toList();
  }

  List<Map<String, dynamic>> exportRecords(List<SourceDownload> tasks) => tasks
      .where(
        (task) =>
            _exportableReferenceId(task.ref.id) &&
            _exportableReferenceId(task.ref.work.id) &&
            _exportableReferenceId(task.ref.work.instanceId) &&
            _exportableReferenceId(task.ref.quality) &&
            (task.ref.variantId == null ||
                _exportableReferenceId(task.ref.variantId!)),
      )
      .map(
        (task) => task.toJson()
          ..remove('localUri')
          ..remove('error')
          ..remove('errorDetails'),
      )
      .toList();
  static final _exportableIdPattern = RegExp(
    r'^[a-zA-Z0-9_.-]+(?::[a-zA-Z0-9_.-]+)*$',
  );
  // Stable typed IDs are opaque tokens. Reject locator syntax and reserved URI
  // schemes; this source-independent filter never resolves or grants a reference.
  static bool _exportableReferenceId(String id) {
    if (id.length > 4096 || !_exportableIdPattern.hasMatch(id)) return false;
    final parts = id.split(':');
    if (parts.length == 1) return true;
    final prefix = parts.first.toLowerCase();
    return prefix.length > 1 &&
        !const {
          'http',
          'https',
          'ftp',
          'ftps',
          'file',
          'content',
          'data',
          'blob',
          'ws',
          'wss',
          'javascript',
          'mailto',
          'tel',
          'urn',
          'smb',
          'webdav',
          'dav',
          'davs',
          'sftp',
          'ssh',
          'nfs',
          'photo',
          'media',
          'documents',
        }.contains(prefix);
  }

  Future<void> save(List<SourceDownload> downloads) {
    // Capture the caller's immutable intent before waiting on another writer.
    final rows =
        jsonDecode(
              jsonEncode([
                for (final task in downloads)
                  {
                    ...task.toJson(),
                    if (task._hasVideoExecution)
                      '_videoSaveExecution': task._videoExecution,
                  },
              ]),
            )
            as List;
    final updates =
        jsonDecode(
              jsonEncode({
                for (final task in downloads)
                  if (task.videoTask != null)
                    task.videoTask!.binding.executionId: task.videoTask!
                        .toPrivateJson(),
              }),
            )
            as Map<String, dynamic>;
    return (_queues[database ?? preferences] ??= LocalWriteQueue()).run(() async {
      if (database != null) {
        // The ordinary whole-list writer must not undo a cursor advanced by
        // CAS while its caller retained an older task list. Check against real
        // documents inside the same SQLite transaction, including peer writers.
        await database!.saveDownloadRecords(
          rows.map(jsonMap).toList(),
          updates,
        );
        return;
      }
      final existing = _readPrivate();
      if (existing is! Map) {
        throw const FormatException('Invalid private video recovery document');
      }
      // Preserve unreferenced/unknown owners. Removing a visible record grants no
      // authority to delete its files, native work or MediaStore row.
      final private = {...jsonMap(existing), ...updates};
      // On the compatibility preference backend, persist the owner first. A
      // failed public commit may leave an orphan but can never create an ownerless
      // task that has already started native or publication side effects.
      await commitLocalPreference(
        preferences,
        videoPrivateKey,
        jsonEncode(private),
        reloadOnFailure: false,
      );
      await commitLocalPreference(
        preferences,
        key,
        jsonEncode(rows),
        reloadOnFailure: false,
      );
    });
  }

  /// Local accounting only. A phase or committed URI is not saving permission.
  /// Capture the raw persisted row before waiting; load() normalizes running
  /// rows and therefore cannot supply a compare-and-swap cursor.
  Future<void> persistVideoState(
    String taskId, {
    required VideoSaveTaskState? expected,
    required VideoSaveTaskState next,
    String? commitUri,
  }) => Future<void>.sync(() {
    final db = database;
    if (db == null) {
      throw StateError('Atomic video state persistence requires HostDatabase');
    }
    final document = db.read('downloads');
    if (document is! List || document.any((v) => v is! Map)) {
      throw const FormatException('Invalid persisted download document');
    }
    final rows = document.map(jsonMap).where((v) => v['id'] == taskId).toList();
    if (rows.length != 1) throw StateError('Original video download changed');
    final raw = rows.single;
    final privateDocument = db.read(_privateScope);
    if (privateDocument != null && privateDocument is! Map) {
      throw const FormatException('Invalid private video recovery document');
    }
    final private = jsonMap(privateDocument);
    Map<String, dynamic>? originalPrivate;
    var task = SourceDownload._decode(raw, validateSelection: true);
    if (expected == null) {
      if (raw.containsKey('_videoSaveExecution') ||
          raw['localUri'] != null ||
          private.containsKey(next.binding.executionId) ||
          next.phase != VideoSaveTaskPhase.staging ||
          next.publication != null ||
          next.nativeOutput != null ||
          next.retiredNativeAttempts.isNotEmpty) {
        throw StateError('Original video execution must be retained');
      }
    } else {
      final entry = private[expected.binding.executionId];
      if (raw['_videoSaveExecution'] != expected.binding.executionId ||
          entry is! Map ||
          jsonEncode(entry) != jsonEncode(expected.toPrivateJson())) {
        throw StateError('Original private video cursor changed');
      }
      originalPrivate = jsonMap(entry);
      task = task.withVideoTask(expected);
      if (expected.publication != null &&
          jsonEncode(expected.publication!.toPrivateJson()) !=
              jsonEncode(next.publication?.toPrivateJson())) {
        throw StateError('Original publication request must be retained');
      }
    }
    if (task.id != next.binding.taskId) {
      throw const FormatException('Video execution does not match download');
    }
    task.withVideoTask(next);
    if (commitUri != null &&
        (next.publication == null ||
            !{
              VideoSaveTaskPhase.publishing,
              VideoSaveTaskPhase.acknowledged,
            }.contains(next.phase))) {
      throw const FormatException(
        'Publication request must precede URI accounting',
      );
    }
    final nextPrivate = next.toPrivateJson();
    // The database detaches these captured maps synchronously at method entry.
    // Do that before entering the backend queue as well.
    final snapshot = jsonMap(
      jsonDecode(
        jsonEncode({
          'row': raw,
          'private': originalPrivate,
          'next': nextPrivate,
        }),
      ),
    );
    return (_queues[db] ??= LocalWriteQueue()).run(
      () => db.compareAndWriteVideoDownloadState(
        expectedRow: jsonMap(snapshot['row']),
        expectedPrivateState: snapshot['private'] == null
            ? null
            : jsonMap(snapshot['private']),
        executionId: next.binding.executionId,
        nextPrivateState: jsonMap(snapshot['next']),
        commitUri: commitUri,
      ),
    );
  });

  Future<void> migrate() async {
    if (database != null) return;
    if (preferences.getBool(migration) == true) {
      return;
    }
    final tasks = load();
    for (final old in jsonMaps(
      jsonDecode(preferences.getString('wowgallery_download_tasks_v1') ?? '[]'),
    )) {
      if (tasks.any((task) => task.id == old['id'])) {
        continue;
      }
      final instance = '${old['source']}.default';
      tasks.add(
        SourceDownload(
          id: '${old['id']}',
          ref: AssetRef(
            WorkRef(instance, '${old['workId']}'),
            '${old['assetId']}',
          ),
          fileName: '${old['fileName']}',
          mimeType: '${old['mimeType'] ?? 'image/jpeg'}',
          status: old['status'] == 'completed' || old['status'] == 'cancelled'
              ? '${old['status']}'
              : 'paused',
          localUri: old['localUri'] as String?,
          createdAt: old['createdAt'] as String?,
          progress: (old['progress'] as num?)?.toDouble() ?? 0,
        ),
      );
    }
    await save(tasks);
    // Raw cookies, headers and expiring URLs are deliberately discarded.
    await preferences.remove('wowgallery_download_tasks_v1');
    if (!await preferences.setBool(migration, true)) {
      throw StateError('下载迁移标记保存失败');
    }
  }
}

class _DownloadRowNotifier extends ChangeNotifier {
  bool get hasSubscribers => hasListeners;
}

class _DownloadTaskListenable implements ValueListenable<SourceDownload?> {
  _DownloadTaskListenable(this.queue, this.id);
  final SourceDownloadQueue queue;
  final String id;
  @override
  SourceDownload? get value => queue._progress[id] ?? queue._records[id];
  @override
  void addListener(VoidCallback listener) =>
      (queue._taskNotifiers[id] ??= _DownloadRowNotifier()).addListener(
        listener,
      );
  @override
  void removeListener(VoidCallback listener) {
    final notifier = queue._taskNotifiers[id];
    notifier?.removeListener(listener);
    if (notifier != null && !notifier.hasSubscribers) {
      queue._taskNotifiers.remove(id);
    }
  }
}

class SourceDownloadQueue extends ValueNotifier<List<SourceDownload>> {
  SourceDownloadQueue(
    this.registry,
    this.persistence, {
    this.videoResources,
    this.videoMuxExecutor,
    this.videoProbeExecutor,
  }) : super(List.unmodifiable(persistence.load())) {
    _records.addEntries(super.value.map((task) => MapEntry(task.id, task)));
    savedMedia = SavedMediaAvailability(() => value);
    addListener(_refreshSavedMedia);
  }
  late final SavedMediaAvailability savedMedia;
  void _refreshSavedMedia() => unawaited(savedMedia.refresh());
  final SourceRegistry registry;
  final SourceDownloadStore persistence;
  final VideoSaveExecutionResources? videoResources;
  final VideoMuxExecutor? videoMuxExecutor;
  final VideoSaveProbeExecutor? videoProbeExecutor;
  Future<_VideoDownloadScope>? _videoScope;
  final Map<String, CancelToken> _running = {};
  final Set<String> _pendingAdditions = {};
  final Set<String> _discardedRecords = {};
  final Set<String> _removingRecords = {};
  final Map<String, SourceDownload> _records = {}, _progress = {};
  final Map<String, _DownloadRowNotifier> _taskNotifiers = {};
  int _lastTaskTimestamp = 0;
  bool _pumping = false, _closed = false;
  String? persistenceError;
  void _videoPersistenceFailure() {
    persistenceError = '视频保存记录待核对，请保留原任务';
    if (!_closed) notifyListeners();
  }

  Future<void> _writes = Future<void>.value();

  /// Structural/terminal updates notify the queue; transfer progress only
  /// notifies subscribed rows. Readers and persistence still get a full,
  /// immutable snapshot including the latest progress when they request it.
  @override
  List<SourceDownload> get value => _progress.isEmpty
      ? super.value
      : List.unmodifiable(
          super.value.map((task) => _progress[task.id] ?? task),
        );

  @override
  set value(List<SourceDownload> tasks) {
    final snapshot = List<SourceDownload>.unmodifiable(tasks);
    _progress.clear();
    _records
      ..clear()
      ..addEntries(snapshot.map((task) => MapEntry(task.id, task)));
    super.value = snapshot;
    for (final id in _taskNotifiers.keys.toList()) {
      _taskNotifiers[id]?.notifyListeners();
    }
  }

  /// Only mounted consumers allocate a notifier; detaching the last listener
  /// releases it. Scrolling through history does not retain every row.
  ValueListenable<SourceDownload?> taskListenable(String id) =>
      _DownloadTaskListenable(this, id);

  void _updateProgress(String id, double progress) {
    final task = _progress[id] ?? _records[id];
    if (_closed ||
        task == null ||
        task.status != 'running' ||
        task.progress == progress) {
      return;
    }
    _progress[id] = task.update(progress: progress);
    _taskNotifiers[id]?.notifyListeners();
  }

  Future<void> _persist({
    Set<String> additions = const {},
    Future<void> Function()? validate,
    void Function()? checkCurrent,
  }) {
    final write = _writes.then((_) async {
      try {
        // A guarded batch may have waited behind another durable queue write.
        // Rejection here is identity failure, not a storage failure.
        try {
          checkCurrent?.call();
          if (validate != null) {
            await validate();
            checkCurrent?.call();
          }
        } catch (_) {
          // Roll back before releasing pending ownership or allowing a later
          // serialized save to observe this rejected batch as durable input.
          if (additions.isNotEmpty) _rollbackAdditions(additions);
          rethrow;
        }
        try {
          // Only this write may commit its additions. Other pending batches must
          // not survive a restart through an unrelated successful save.
          await _videoWrite(() async {
            _refreshVideoCursors();
            await persistence.save(_durableSnapshot(additions: additions));
          });
        } catch (_) {
          if (additions.isNotEmpty) {
            persistenceError = '下载任务保存失败，请检查设备存储后重试';
            _rollbackAdditions(additions);
          }
          rethrow;
        }
      } finally {
        // Settle before the next serialized save reads the queue.
        _pendingAdditions.removeAll(additions);
      }
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  void _rollbackAdditions(Set<String> ids) {
    if (_closed) {
      // Already-queued saves still read this queue. Exclude failed additions
      // without publishing a ValueNotifier update after its owner was disposed.
      _discardedRecords.addAll(ids);
    } else {
      value = value.where((task) => !ids.contains(task.id)).toList();
    }
  }

  List<SourceDownload> _durableSnapshot({
    Set<String> additions = const {},
    Set<String> removals = const {},
  }) => value
      .where(
        (task) =>
            !_discardedRecords.contains(task.id) &&
            !removals.contains(task.id) &&
            (!_pendingAdditions.contains(task.id) ||
                additions.contains(task.id)),
      )
      .toList();

  String _taskId(int index) {
    final now = DateTime.now().microsecondsSinceEpoch;
    _lastTaskTimestamp = now > _lastTaskTimestamp
        ? now
        : _lastTaskTimestamp + 1;
    return '$_lastTaskTimestamp-$index';
  }

  void _update(String id, SourceDownload Function(SourceDownload) update) {
    value = value.map((task) => task.id == id ? update(task) : task).toList();
  }

  bool _sameWork(WorkRef left, WorkRef right) =>
      left.instanceId == right.instanceId && left.id == right.id;

  Future<Map<String, SavedMediaState>> _completedStates(WorkRef ref) async {
    final completed = value.where(
      (task) => _sameWork(task.ref.work, ref) && task.status == 'completed',
    );
    final uris = completed
        .map((task) => task.localUri)
        .whereType<String>()
        .toList();
    return uris.isEmpty ? {} : inspectSavedMedia(uris);
  }

  String? _duplicate(
    List<SourceDownload> tasks,
    AssetRef ref,
    String format,
    Map<String, SavedMediaState> states,
    bool resaveUnavailable,
  ) {
    var unknown = false;
    for (final task in tasks) {
      if (!_sameWork(task.ref.work, ref.work) ||
          task.ref.id != ref.id ||
          task.ref.quality != ref.quality ||
          task.ref.variantId != ref.variantId ||
          task.format != format ||
          ['failed', 'cancelled'].contains(task.status)) {
        continue;
      }
      if (task.status != 'completed') return 'queued';
      final state = states[task.localUri] ?? SavedMediaState.unavailable;
      if (state == SavedMediaState.available) return 'saved';
      if (state == SavedMediaState.unavailable) unknown = true;
    }
    return unknown && !resaveUnavailable ? 'unavailable' : null;
  }

  void _checkDownloadPolicy(SourceMediaPolicy policy, SourceDownload task) {
    final kind = task.ref.quality == 'animation'
        ? 'animation'
        : SourceMediaPolicy.kind(
            SourceMediaItem.fromJson({'mimeType': task.mimeType}),
          );
    if (kind == null || !policy.allows(kind, SourceMediaUse.download)) {
      throw const PluginExecutionException('当前媒体暂不支持保存', code: 'unsupported');
    }
  }

  Future<SourceMediaPolicy> _downloadPolicy(String instance) async {
    final context = registry.browseSessionContext(instance);
    final description =
        registry.cachedDescription(instance) ??
        await registry.localSpecification(instance);
    // A reserved batch may finish its durable write after the queue closes.
    // Closure still stops the worker and social linkages, never an account check.
    if (context != registry.browseSessionContext(instance)) {
      throw const PluginExecutionException(
        '来源或账号已变化，请重新保存',
        code: 'auth_changed',
      );
    }
    return SourceMediaPolicy(description);
  }

  Future<DownloadEnqueueResult> enqueue(
    SourceWork work, {
    Set<String>? assetIds,
    String quality = 'original',
    String format = 'original',
    bool applyBookmark = true,
    bool resaveUnavailable = false,
  }) async {
    final context = registry.browseSessionContext(work.instanceId);
    if (!registry.capabilityPolicies
        .policyFor(work.instanceId)
        .allowsMediaDownload) {
      throw const PluginExecutionException(
        '当前实例已禁用媒体下载能力',
        code: 'capability_disabled',
      );
    }
    if (!['original', 'gif'].contains(format)) {
      throw ArgumentError('Unknown export format');
    }
    if (!work.mediaComplete) work = await registry.completeMedia(work);
    final policy = SourceMediaPolicy(
      registry.cachedDescription(work.instanceId),
    );
    if (!policy.canSaveImages(work) ||
        assetIds != null &&
            work.mediaItems.any(
              (v) =>
                  assetIds.contains(v.id) &&
                  v.imageSupported &&
                  !policy.imageDownload(work, v),
            )) {
      throw const FormatException('当前媒体暂不支持保存，请前往原站查看');
    }
    if (format == 'gif' && jsonMap(work.data['animation']).isEmpty) {
      throw const FormatException('作品没有可导出的动图');
    }
    if (jsonMap(work.data['animation']).isEmpty &&
        !work.mediaItems.any(
          (asset) =>
              asset.imageSupported &&
              (assetIds == null || assetIds.contains(asset.id)),
        )) {
      throw const FormatException('当前媒体暂不支持保存，请前往原站查看');
    }
    final instance = registry.store.find(work.instanceId);
    final states =
        value.any(
          (t) => _sameWork(t.ref.work, work.ref) && t.status == 'completed',
        )
        ? await _completedStates(work.ref)
        : <String, SavedMediaState>{};
    if (_closed || context != registry.browseSessionContext(work.instanceId)) {
      throw const PluginExecutionException(
        '来源或账号已变化，请重新保存',
        code: 'auth_changed',
      );
    }
    final preferences = instance.config;
    if (_closed || context != registry.browseSessionContext(work.instanceId)) {
      throw const PluginExecutionException(
        '来源或账号已变化，请重新保存',
        code: 'auth_changed',
      );
    }
    final template = loadLocalAppPreferences(
      persistence.preferences,
    ).downloadFileNameTemplate;
    final tasks = [...value];
    final additions = <SourceDownload>[];
    var queued = 0, saved = 0, unavailable = 0;
    var index = 0;
    final animation = jsonMap(work.data['animation']);
    final assets = animation.isEmpty
        ? work.assets
        : [
            <String, dynamic>{
              'id': animation['assetId'] ?? 'animation',
              'mimeType': 'application/zip',
            },
          ];
    for (final asset in assets) {
      index++;
      final assetId = '${asset['id']}';
      if (animation.isEmpty &&
          !policy.imageDownload(work, SourceMediaItem.fromJson(asset))) {
        continue;
      }
      if (assetIds != null && !assetIds.contains(assetId)) continue;
      final targetQuality = animation.isEmpty ? quality : 'animation';
      final duplicate = _duplicate(
        tasks,
        AssetRef(work.ref, assetId, quality: targetQuality),
        format,
        states,
        resaveUnavailable,
      );
      if (duplicate != null) {
        if (duplicate == 'queued') queued++;
        if (duplicate == 'saved') saved++;
        if (duplicate == 'unavailable') unavailable++;
        continue;
      }
      final mime = format == 'gif'
          ? 'image/gif'
          : '${asset['mimeType'] ?? 'image/jpeg'}';
      final name = formatDownloadFileName(
        template,
        source: instance.pluginId,
        workId: work.id,
        page: index,
        title: work.title,
        mimeType: mime,
      ).fileName;
      final addition = SourceDownload(
        id: _taskId(index),
        ref: AssetRef(work.ref, assetId, quality: targetQuality),
        format: format,
        fileName: name,
        mimeType: mime,
        createdAt: DateTime.now().toUtc().toIso8601String(),
      );
      tasks.add(addition);
      additions.add(addition);
    }
    await _commitAdditions(
      additions,
      beforeCommit:
          applyBookmark && preferences['bookmarkAfterDownload'] == true
          ? () async {
              void check() {
                if (_closed ||
                    context != registry.browseSessionContext(work.instanceId)) {
                  throw const PluginExecutionException(
                    '来源或账号已变化，请重新保存',
                    code: 'auth_changed',
                  );
                }
              }

              check();
              final instance = work.instanceId;
              // A policy change evicts the description. Skip disabled remote
              // effects even while the local save still has permission.
              if (!registry.capabilityPolicies
                  .policyFor(instance)
                  .allowsOperation(
                    registry.cachedRawDescription(instance),
                    'favorite',
                  )) {
                return;
              }
              final description = registry.cachedDescription(instance);
              final action = description?.interactions
                  .where((a) => a.scope == 'work' && a.operation == 'favorite')
                  .firstOrNull;
              final before = registry.gallery.present(work);
              if (description != null &&
                  !description.capabilities.supports('favorite')) {
                return;
              }
              if (action != null) {
                if (!action.enabled ||
                    action.confirmationRequired ||
                    !action.appliesTo(before.data) ||
                    action.stateKey != 'isFavorite') {
                  return;
                }
                final state = await registry.call(instance, action.read, {
                  'id': work.id,
                });
                check();
                if (state[action.stateKey] != false) return;
              } else if (before.isFavorite) {
                return;
              }
              await withBookmarkIntent(registry, work.ref, () async {
                check();
                final result = await registry.call(instance, 'favorite', {
                  'id': work.id,
                  'value': true,
                });
                check();
                if (!bookmarkConfirmed(
                  result,
                  true,
                  journaled: action != null,
                )) {
                  throw registry.responseError(
                    instance,
                    result,
                    '收藏结果待核对',
                    code: 'pending_write',
                  );
                }
                await afterBookmark(
                  registry,
                  work,
                  wasFavorite: false,
                  receipt: result,
                  journaled: action != null,
                  current: () =>
                      !_closed &&
                      context == registry.browseSessionContext(instance),
                );
                check();
              });
              check();
            }
          : null,
    );
    return DownloadEnqueueResult(
      added: additions.length,
      queued: queued,
      saved: saved,
      unavailable: unavailable,
    );
  }

  /// Explicit video saving never executes bookmark/download social linkages.
  Future<DownloadEnqueueResult> enqueueVideo(
    SourceWork work,
    String assetId,
    String variantId, {
    bool resaveUnavailable = false,
  }) async {
    final context = registry.browseSessionContext(work.instanceId);
    if (!registry.capabilityPolicies
        .policyFor(work.instanceId)
        .allowsMediaDownload) {
      throw const PluginExecutionException(
        '当前实例已禁用媒体下载能力',
        code: 'capability_disabled',
      );
    }
    final media = work.mediaItems
        .where((m) => m.id == assetId && m.kind == SourceMediaKind.video)
        .firstOrNull;
    final variant = media?.variants
        .map(SourceMediaVariant.fromJson)
        .where((v) => v.id == variantId && v.downloadable)
        .firstOrNull;
    if (variant == null ||
        !SourceMediaPolicy(
          registry.cachedDescription(work.instanceId),
        ).forItem(media!, SourceMediaUse.download)) {
      throw const FormatException('所选视频版本不支持保存');
    }
    final states =
        value.any(
          (t) => _sameWork(t.ref.work, work.ref) && t.status == 'completed',
        )
        ? await _completedStates(work.ref)
        : <String, SavedMediaState>{};
    if (_closed || context != registry.browseSessionContext(work.instanceId)) {
      throw const PluginExecutionException(
        '来源或账号已变化，请重新保存',
        code: 'auth_changed',
      );
    }
    final duplicate = _duplicate(
      value,
      AssetRef(work.ref, assetId, variantId: variantId),
      'original',
      states,
      resaveUnavailable,
    );
    if (duplicate != null) {
      return DownloadEnqueueResult(
        queued: duplicate == 'queued' ? 1 : 0,
        saved: duplicate == 'saved' ? 1 : 0,
        unavailable: duplicate == 'unavailable' ? 1 : 0,
      );
    }
    final instance = registry.store.find(work.instanceId);
    final template = loadLocalAppPreferences(
      persistence.preferences,
    ).downloadFileNameTemplate;
    final index = work.assets.indexWhere((a) => '${a['id']}' == assetId) + 1;
    final name = formatDownloadFileName(
      template,
      source: instance.pluginId,
      workId: work.id,
      page: index,
      title: work.title,
      mimeType: variant.mimeType,
    ).fileName;
    final addition = SourceDownload(
      id: _taskId(index),
      ref: AssetRef(work.ref, assetId, variantId: variantId),
      fileName: name,
      mimeType: variant.mimeType,
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );
    await _commitAdditions([addition]);
    return const DownloadEnqueueResult(added: 1);
  }

  static const maxVideoSelectionBatchSize = 128;

  /// Persists only an explicit complete-video intent, never an execution grant.
  /// Catalogs must originate from this Registry; execution will prepare afresh.
  Future<DownloadEnqueueResult> enqueueVideoSelections(
    Iterable<({SourceWork work, SourceMediaSelection selection})> selections, {
    bool resaveUnavailable = false,
  }) async {
    final intents =
        <
          ({
            SourceMediaCatalog catalog,
            VideoSaveSelection choice,
            String fileName,
            int page,
          })
        >[];
    void check() {
      if (_closed) {
        throw const PluginExecutionException('下载队列已关闭', code: 'cancelled');
      }
      for (final intent in intents) {
        registry.checkMediaCatalogCurrent(intent.catalog);
      }
    }

    check();
    final template = loadLocalAppPreferences(
      persistence.preferences,
    ).downloadFileNameTemplate;
    // Entire caller-owned iterable, choices and naming metadata are detached
    // synchronously before the first availability/storage await.
    for (final entry in selections) {
      if (intents.length >= maxVideoSelectionBatchSize) {
        throw const FormatException('一次最多选择128个视频条目');
      }
      final work = entry.work, selection = entry.selection;
      final catalog = selection.catalog;
      registry.checkMediaCatalogCurrent(catalog);
      if (!catalog.savingInspectionAvailable ||
          !work.mediaComplete ||
          !_sameWork(work.ref, catalog.ref.work)) {
        throw const FormatException('视频信息不完整或暂不支持完整保存检查');
      }
      final assets = work.mediaItems;
      final matches = assets
          .where((asset) => asset.id == catalog.ref.id)
          .toList();
      if (matches.length != 1 || matches.single.kind != SourceMediaKind.video) {
        throw const FormatException('所选条目与视频作品不匹配');
      }
      if (!SourceMediaPolicy(
        registry.cachedDescription(work.instanceId),
      ).forItem(
        matches.single,
        SourceMediaUse.download,
        catalogInspected: catalog.savingInspectionAvailable,
      )) {
        throw const FormatException('所选视频版本不支持保存');
      }
      final choice = VideoSaveSelection.fromSelection(selection);
      // Re-select from the original immutable offers and confirm all exact
      // remembered metadata, rather than accepting a remembered ID alone.
      choice.choose(catalog);
      final page = assets.indexOf(matches.single) + 1;
      final source = registry.store.find(work.instanceId).pluginId;
      final name = formatDownloadFileName(
        template,
        source: source,
        workId: work.id,
        page: page,
        title: work.title,
        mimeType: choice.mimeType,
      ).fileName;
      intents.add((
        catalog: catalog,
        choice: choice,
        fileName: name,
        page: page,
      ));
    }
    check();
    final states = <(String, String), Map<String, SavedMediaState>>{};
    for (final intent in intents) {
      final ref = intent.choice.ref.work,
          key = (intent.choice.ref.work.instanceId, intent.choice.ref.work.id);
      if (states.containsKey(key)) continue;
      if (value.any(
        (task) => _sameWork(task.ref.work, ref) && task.status == 'completed',
      )) {
        check();
        try {
          states[key] = await _completedStates(ref);
        } finally {
          check();
        }
      } else {
        states[key] = {};
      }
    }
    check();
    final tasks = [...value], additions = <SourceDownload>[];
    var queued = 0, saved = 0, unavailable = 0;
    for (final intent in intents) {
      final choice = intent.choice;
      final ref = AssetRef(
        choice.ref.work,
        choice.ref.id,
        variantId: choice.variantId,
      );
      final duplicate = _duplicate(
        tasks,
        ref,
        'original',
        states[(ref.work.instanceId, ref.work.id)]!,
        resaveUnavailable,
      );
      if (duplicate != null) {
        if (duplicate == 'queued') queued++;
        if (duplicate == 'saved') saved++;
        if (duplicate == 'unavailable') unavailable++;
        continue;
      }
      final addition = SourceDownload(
        id: _taskId(intent.page),
        ref: ref,
        fileName: intent.fileName,
        mimeType: choice.mimeType,
        videoSelection: choice,
        createdAt: DateTime.now().toUtc().toIso8601String(),
      );
      tasks.add(addition);
      additions.add(addition);
    }
    check();
    try {
      await _commitAdditions(additions, checkCurrent: check);
    } finally {
      check();
    }
    return DownloadEnqueueResult(
      added: additions.length,
      queued: queued,
      saved: saved,
      unavailable: unavailable,
    );
  }

  Future<void> _commitAdditions(
    List<SourceDownload> additions, {
    Future<void> Function()? beforeCommit,
    void Function()? checkCurrent,
  }) async {
    checkCurrent?.call();
    if (additions.isEmpty) return;
    final ids = additions.map((task) => task.id).toSet();
    // Publish without yielding: duplicate checks and additions are atomic on the
    // UI isolate. Serialized writes always read the latest queue, including any
    // progress/completion changes made while the previous write was pending.
    final contexts = {
      for (final instance
          in additions.map((v) => v.ref.work.instanceId).toSet())
        instance: registry.browseSessionContext(instance),
    };
    void checkBatch() {
      checkCurrent?.call();
      for (final entry in contexts.entries) {
        if (registry.browseSessionContext(entry.key) != entry.value) {
          throw const PluginExecutionException(
            '来源或账号已变化，请重新保存',
            code: 'auth_changed',
          );
        }
      }
    }

    Future<void> inspect() async {
      for (final instance in contexts.keys) {
        final policy = await _downloadPolicy(instance);
        checkBatch();
        for (final task in additions.where(
          (v) => v.ref.work.instanceId == instance,
        )) {
          _checkDownloadPolicy(policy, task);
        }
      }
    }

    _pendingAdditions.addAll(ids);
    value = [...value, ...additions];
    try {
      // Queue cold declaration reads in submission order. Optional site
      // writes stay outside the storage queue and must not be replayed.
      if (beforeCommit != null) {
        await inspect();
        await beforeCommit();
      }
      await _persist(
        additions: ids,
        checkCurrent: checkBatch,
        validate: beforeCommit == null ? inspect : null,
      );
    } catch (_) {
      // A linkage can fail before persistence starts. Pending references must
      // still be released without reverting unrelated progress or batches.
      _rollbackAdditions(ids);
      _pendingAdditions.removeAll(ids);
      rethrow;
    }
    // A store write which completed wins over late identity loss. Keep its
    // original public intent; do not roll it back or automatically start work.
    checkCurrent?.call();
    unawaited(pump());
  }

  Future<void> action(String id, String action) async {
    if (_removingRecords.contains(id)) return;
    final task = taskListenable(id).value;
    if (task?._completeVideoRecord == true && persistence.database != null) {
      await _videoAction(task!, action);
      return;
    }
    if (action == 'cancel' &&
        task?._hasVideoExecution == true &&
        task!.videoTask?.phase != VideoSaveTaskPhase.cancelled) {
      throw StateError('视频任务的恢复信息尚未核对，请保留记录后重试。');
    }
    _running[id]?.cancel();
    _update(
      id,
      (task) => task.update(
        status: action == 'resume' || action == 'retry'
            ? 'queued'
            : action == 'cancel'
            ? 'cancelled'
            : 'paused',
      ),
    );
    await _persist();
    unawaited(pump());
  }

  Future<void> retryFailed({String? instanceId}) async {
    value = value
        .map(
          (task) =>
              task.status == 'failed' &&
                  !_removingRecords.contains(task.id) &&
                  (instanceId == null || task.ref.work.instanceId == instanceId)
              ? task.update(status: 'queued', progress: 0)
              : task,
        )
        .toList();
    await _persist();
    unawaited(pump());
  }

  Future<void> clearCompleted({String? instanceId}) async {
    await _removeRecords(
      value
          .where(
            (task) =>
                task.status == 'completed' &&
                (instanceId == null || task.ref.work.instanceId == instanceId),
          )
          .map((t) => t.id)
          .toSet(),
    );
  }

  /// Only settled records can be removed. Files are never deleted here.
  Future<void> removeRecord(String id) => removeRecords([id]);

  /// Removes the selected settled records in one durable write.
  Future<void> removeRecords(Iterable<String> selected) async {
    final ids = <String>{};
    for (final id in selected) {
      final task = taskListenable(id).value;
      if (task == null) continue;
      if (!const {'completed', 'failed', 'cancelled'}.contains(task.status) ||
          _pendingAdditions.contains(id)) {
        throw StateError('请先取消任务，再移除记录。');
      }
      ids.add(id);
    }
    _verifyRemovableRecords(ids);
    await _removeRecords(ids);
  }

  Future<void> _removeRecords(Set<String> ids) async {
    ids.removeAll(_removingRecords);
    if (ids.isEmpty) return;
    // Reserve intent before awaiting the SQLite identity. A second local action
    // cannot restart this row while its original warm owner is being located.
    _removingRecords.addAll(ids);
    try {
      if (persistence.database != null &&
          ids.any((id) => _records[id]?._completeVideoRecord == true)) {
        await _scopeForVideo();
      }
      _verifyRemovableRecords(ids);
      final write = _writes.then((_) async {
        try {
          _verifyRemovableRecords(ids);
          // Keep records in memory until this serialized save commits. Earlier
          // writes must not accidentally persist a removal that later fails.
          await _videoWrite(() async {
            // Owner creation uses this same scope lock. Checking before the
            // awaited database read cannot reserve a safe removal decision.
            _verifyRemovableRecords(ids);
            _refreshVideoCursors();
            await persistence.save(_durableSnapshot(removals: ids));
          });
          if (!_closed) {
            value = value.where((task) => !ids.contains(task.id)).toList();
          } else {
            _discardedRecords.addAll(ids);
          }
        } finally {
          _removingRecords.removeAll(ids);
        }
      });
      _writes = write.catchError((Object _) {});
      await write;
    } catch (_) {
      _removingRecords.removeAll(ids);
      rethrow;
    }
  }

  void _verifyRemovableRecords(Set<String> ids) {
    for (final id in ids) {
      if ((_progress[id] ?? _records[id])?._videoRemovalBlocked == true ||
          _attachedVideoScope?.jobs.containsKey(id) == true) {
        throw StateError('请先完成视频保存或取消，再移除记录。');
      }
    }
  }

  Future<void> pausePlugin(String pluginId) async {
    for (final job
        in _attachedVideoScope?.jobs.values.toList() ?? <_VideoDownloadJob>[]) {
      if (registry.store.findOrNull(job.task.ref.work.instanceId)?.pluginId ==
          pluginId) {
        await job.pause();
      }
    }
    for (final task in value.where(
      (task) =>
          registry.store.findOrNull(task.ref.work.instanceId)?.pluginId ==
              pluginId &&
          ['queued', 'running'].contains(task.status),
    )) {
      if (task._completeVideoRecord) {
        _attachedVideoScope?.stopped.add(task.id);
      }
      _running[task.id]?.cancel();
      _update(
        task.id,
        (task) => task.update(status: 'paused', error: '来源插件已禁用'),
      );
    }
    await _persist();
  }

  /// Wait until cancellation has released the writer's leases before deleting
  /// its package. Leave the durable removal pending on timeout.
  Future<void> stopForRemoval(
    String pluginId,
    List<String> instances, {
    bool entirePlugin = true,
  }) async {
    if (entirePlugin) {
      await pausePlugin(pluginId);
    } else {
      for (final instance in instances) {
        await pauseInstance(instance);
      }
    }
    final targetIds = value
        .where((t) => instances.contains(t.ref.work.instanceId))
        .map((t) => t.id)
        .toSet();
    final elapsed = Stopwatch()..start();
    while (_running.keys.any(targetIds.contains) ||
        (_attachedVideoScope?.jobs.values.any(
              (job) => targetIds.contains(job.task.id) && job.running,
            ) ??
            false)) {
      if (elapsed.elapsed > const Duration(seconds: 10)) {
        throw StateError('请等待下载停止后重试');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> pauseInstance(String instanceId) async {
    for (final job
        in _attachedVideoScope?.jobs.values.toList() ?? <_VideoDownloadJob>[]) {
      if (job.task.ref.work.instanceId == instanceId) await job.pause();
    }
    for (final task in value.where(
      (task) =>
          task.ref.work.instanceId == instanceId &&
          ['queued', 'running'].contains(task.status),
    )) {
      if (task._completeVideoRecord) {
        _attachedVideoScope?.stopped.add(task.id);
      }
      _running[task.id]?.cancel();
      _update(
        task.id,
        (task) => task.update(status: 'paused', error: '来源实例已禁用'),
      );
    }
    await _persist();
  }

  Future<void> pump() async {
    if (_pumping || _closed) {
      return;
    }
    _pumping = true;
    try {
      var pausedUnsupported = false;
      value = value.map((task) {
        // A complete video has its own private execution and never enters the
        // legacy media() path. Compatibility stores cannot commit its CAS.
        if (task._completeVideoRecord &&
            {'queued', 'running'}.contains(task.status) &&
            (persistence.database == null ||
                task.videoRecoveryBlocked ||
                task.videoSelection == null)) {
          pausedUnsupported = true;
          return task.update(
            status: 'paused',
            error: task.videoRecoveryBlocked
                ? '视频恢复记录无法核对，请保留此任务以便检查'
                : '此视频需要完整保存支持，任务和断点已保留',
          );
        }
        if (task._completeVideoRecord ||
            task.supported ||
            const {'completed', 'cancelled'}.contains(task.status)) {
          return task;
        }
        pausedUnsupported = true;
        return task.update(status: 'paused', error: '此格式已不再支持下载；已有文件和记录仍保留');
      }).toList();
      if (pausedUnsupported) await _persist();
      final prefs = persistence.preferences;
      final settings = loadLocalAppPreferences(prefs);
      if (settings.downloadWifiOnly &&
          Platform.isAndroid &&
          await const MethodChannel(
                'io.wowgallery.wowgallery/network',
              ).invokeMethod<bool>('isUnmeteredNetwork') !=
              true) {
        return;
      }
      final limit = settings.downloadConcurrency;
      final videoScope =
          persistence.database != null &&
              value.any(
                (task) => task._completeVideoRecord && task.status == 'queued',
              )
          ? await _scopeForVideo()
          : _attachedVideoScope;
      for (final task
          in value.where((task) => task.status == 'queued').toList()) {
        if (_closed) return;
        if (_running.length +
                (videoScope?.jobs.values
                        .where(
                          (job) =>
                              job.running ||
                              job.execution?.retainsResources == true,
                        )
                        .length ??
                    0) >=
            limit) {
          break;
        }
        if (_running.containsKey(task.id)) {
          continue;
        }
        if (_pendingAdditions.contains(task.id) ||
            _removingRecords.contains(task.id)) {
          continue;
        }
        // An action may have queued the record while the earlier commit awaited.
        // Recheck at the actual dispatch boundary, retaining a warm unknown job.
        if (task._completeVideoRecord) {
          if (videoScope == null ||
              task.videoRecoveryBlocked ||
              task.videoSelection == null) {
            _update(
              task.id,
              (row) =>
                  row.update(status: 'paused', error: '视频恢复记录无法核对，请保留此任务以便检查'),
            );
            await _persist();
            continue;
          }
          final existing = videoScope.jobs[task.id];
          if (existing != null) {
            if (!existing.running) {
              _update(
                task.id,
                (row) =>
                    row.update(status: 'paused', error: '视频保存结果待核对，原任务和断点已保留'),
              );
              await _persist();
            }
            continue;
          }
          final instance = registry.store.findOrNull(task.ref.work.instanceId);
          if (instance == null ||
              !registry.packages.isEnabled(instance.pluginId) ||
              !instance.enabled) {
            _update(
              task.id,
              (row) => row.update(status: 'paused', error: '来源不可用'),
            );
            await _persist();
            continue;
          }
          _update(task.id, (row) => row.update(status: 'running'));
          await _persist();
          await _dispatchVideo(videoScope, task.id);
          continue;
        }
        final instance = registry.store.findOrNull(task.ref.work.instanceId);
        if (instance == null ||
            !registry.packages.isEnabled(instance.pluginId) ||
            !instance.enabled) {
          _update(
            task.id,
            (task) => task.update(status: 'paused', error: '来源不可用'),
          );
          continue;
        }
        final token = CancelToken();
        _running[task.id] = token;
        _update(task.id, (task) => task.update(status: 'running'));
        try {
          await _persist();
        } catch (_) {
          _running.remove(task.id);
          token.cancel();
          if (!_closed) {
            _update(
              task.id,
              (latest) => latest.status == 'running' ? task : latest,
            );
          }
          rethrow;
        }
        if (_closed) {
          token.cancel();
          _running.remove(task.id);
          return;
        }
        if (token.isCancelled ||
            !value.any(
              (latest) => latest.id == task.id && latest.status == 'running',
            )) {
          token.cancel();
          _running.remove(task.id);
          continue;
        }
        unawaited(_download(task, token));
      }
    } catch (error) {
      persistenceError = '下载状态保存失败，请检查设备存储后重试';
      if (!_closed) notifyListeners();
    } finally {
      _pumping = false;
    }
  }

  Future<void> _download(SourceDownload task, CancelToken token) async {
    const channel = MethodChannel('io.wowgallery.wowgallery/local_storage');
    File? file, encoded;
    CacheLease? fileLease, encodedLease;
    final epoch = registry.accountVersion(task.ref.work.instanceId);
    final plugin = registry.store.find(task.ref.work.instanceId).pluginId;
    final revision = registry.packages.activationContext(plugin);
    bool current() =>
        !_closed &&
        registry.accountVersion(task.ref.work.instanceId) == epoch &&
        registry.store.find(task.ref.work.instanceId).enabled &&
        registry.packages.isEnabled(plugin) &&
        registry.packages.activationContext(plugin) == revision;
    unawaited(
      token.whenCancel.then((_) async {
        if (Platform.isAndroid) {
          try {
            await channel.invokeMethod<void>('cancelMediaSave', {
              'id': task.id,
            });
          } catch (_) {
            persistenceError = '系统保存取消失败';
          }
        }
      }),
    );
    try {
      if (Platform.isAndroid) {
        await channel.invokeMethod<void>('startDownloadForeground', {
          'count': _running.length,
        });
      }
      if (token.isCancelled) throw token.cancelError!;
      if (!current()) {
        throw const PluginExecutionException(
          '来源或账号已变化，请重新保存',
          code: 'auth_changed',
        );
      }
      // Durable references never authorize a new package version.
      final policy = await _downloadPolicy(task.ref.work.instanceId);
      _checkDownloadPolicy(policy, task);
      if (token.isCancelled) throw token.cancelError!;
      if (!current()) {
        throw const PluginExecutionException(
          '来源或账号已变化，请重新保存',
          code: 'auth_changed',
        );
      }
      file = await registry.media(
        task.ref,
        fresh: true,
        cancellation: token,
        expectedMimeType: task.ref.variantId == null ? null : task.mimeType,
        onProgress: (received, total) {
          if (!_closed && !token.isCancelled && current()) {
            _updateProgress(task.id, total > 0 ? received / total : 0);
          }
        },
      );
      fileLease = registry.retainMedia(file);
      if (token.isCancelled) {
        return;
      }
      if (task.format == 'gif') {
        final cancellation = PluginCancellation();
        unawaited(token.whenCancel.then((_) => cancellation.cancel()));
        if (token.isCancelled) cancellation.cancel();
        final work = SourceWork.fromJson(
          task.ref.work.instanceId,
          await registry.call(task.ref.work.instanceId, 'getWork', {
            'id': task.ref.work.id,
          }, cancellation: cancellation),
        );
        if (token.isCancelled) throw token.cancelError!;
        encoded = File('${file.path}.gif');
        final cache = await registry.prepareCache();
        cache.register(
          encoded,
          CacheCategory.sharing,
          instanceId: task.ref.work.instanceId,
        );
        encodedLease = cache.retain(encoded);
        await exportAnimationGif(
          file,
          jsonMaps(jsonMap(work.data['animation'])['frames']),
          encoded,
          token,
        );
      }
      if (token.isCancelled) throw token.cancelError!;
      if (!current()) {
        throw const PluginExecutionException(
          '来源或账号已变化，请重新保存',
          code: 'auth_changed',
        );
      }
      final uri = await channel.invokeMethod<String>('saveMedia', {
        'id': task.id,
        'path': (encoded ?? file).path,
        'displayName': task.fileName,
        'mimeType': task.mimeType,
        if (!loadLocalAppPreferences(
          persistence.preferences,
        ).downloadSingleFolder)
          'sourceFolder': registry.store
              .find(task.ref.work.instanceId)
              .pluginId,
      });
      if (token.isCancelled || !current()) {
        await channel.invokeMethod<void>('cancelMediaSave', {'id': task.id});
        if (!token.isCancelled) {
          throw const PluginExecutionException(
            '来源或账号已变化，保存已撤销',
            code: 'auth_changed',
          );
        }
        return;
      }
      if (uri == null) {
        throw const PluginExecutionException('系统未返回保存地址', code: 'media');
      }
      if (!_closed && !token.isCancelled) {
        _update(
          task.id,
          (task) =>
              task.update(status: 'completed', progress: 1, localUri: uri),
        );
        final db = persistence.database;
        if (db != null && extractMediaStoreId(uri) != null) {
          final bytes = await (encoded ?? file).length().catchError((_) => 0);
          await db.upsertWorkLocalMedia(
            WorkLocalMediaBinding.create(
              workRef: task.ref.work,
              assetId: task.ref.id,
              variantId: task.ref.variantId,
              quality: task.ref.quality,
              format: task.format,
              localUri: uri,
              displayName: task.fileName,
              mimeType: task.mimeType,
              sizeBytes: bytes > 0 ? bytes : null,
            ),
          );
        }
      }
    } catch (error) {
      if (!token.isCancelled && !_closed) {
        _update(
          task.id,
          (task) => task.update(
            status: 'failed',
            errorDetails: ErrorMessage.capture(error).toJson(),
            error: error is PluginExecutionException
                ? error.message
                : error is FormatException
                ? error.message
                : '下载失败，请重试',
          ),
        );
      }
    } finally {
      if (Platform.isAndroid) {
        try {
          await channel.invokeMethod<void>('finishMediaSave', {'id': task.id});
        } catch (_) {
          persistenceError = '系统保存任务清理失败';
        }
      }
      try {
        if (file != null && await file.exists()) await file.delete();
        if (encoded != null && await encoded.exists()) await encoded.delete();
        if (file != null || encoded != null) {
          final cache = await registry.prepareCache();
          if (file != null) await cache.forget(file);
          if (encoded != null) await cache.forget(encoded);
        }
      } catch (_) {
        persistenceError = '临时文件清理失败';
      } finally {
        fileLease?.release();
        encodedLease?.release();
        _running.remove(task.id);
        if (!_closed) {
          try {
            await _persist();
          } catch (_) {
            persistenceError = '下载记录保存失败，请检查设备存储';
          }
          try {
            if (!_closed && Platform.isAndroid && _running.isEmpty) {
              await channel.invokeMethod<void>('stopDownloadForeground');
            }
          } catch (_) {
            persistenceError = '下载通知清理失败';
          }
          if (!_closed) {
            notifyListeners();
            unawaited(pump());
          }
        }
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    _taskNotifiers.clear();
    removeListener(_refreshSavedMedia);
    savedMedia.dispose();
    for (final token in _running.values) {
      token.cancel();
    }
    final video = _videoScope;
    if (video != null) unawaited(video.then((scope) => scope.detach(this)));
    super.dispose();
  }
}

final sourceDownloadsProvider = FutureProvider<SourceDownloadQueue>((
  ref,
) async {
  final registry = await ref.watch(sourceRegistryProvider.future);
  final store = SourceDownloadStore(
    registry.store.preferences,
    database: await registry.hostDatabase,
  );
  await store.migrate();
  final queue = SourceDownloadQueue(registry, store);
  queue.savedMedia.observeLifecycle();
  ref.onDispose(queue.dispose);
  for (final id in registry.packages.pluginIds.where(
    registry.packages.blocked,
  )) {
    await queue.pausePlugin(id);
  }
  unawaited(queue.pump());
  return queue;
});
