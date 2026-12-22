import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

Future<T> withPixelLease<T>({
  required Directory checkout,
  required String serial,
  required Future<T> Function(ResourceLease) action,
}) async {
  if (!RegExp(r'^[A-Za-z0-9._:-]+$').hasMatch(serial)) {
    throw ArgumentError('Explicit device serial required');
  }
  final queue = await ResourceQueue.forRepository(checkout);
  return queue.withResources(
    {'pixel', 'device:$serial', await ResourceQueue.checkoutResource(checkout)},
    label: 'protected-qa:$serial',
    action: action,
  );
}

class QueueCancelled implements Exception {
  const QueueCancelled();
  @override
  String toString() => 'Queued work cancelled before resource acquisition';
}

class QueuePaused implements Exception {
  const QueuePaused();
  @override
  String toString() =>
      'Development execution is paused; explicitly resume first';
}

class QueueJob {
  QueueJob(this.value);
  final Map<String, dynamic> value;
  String get label => value['label'] as String;
  String get status => value['status'] as String;
  Set<String> get resources =>
      (value['resources'] as List).cast<String>().toSet();
}

class QueueSnapshot {
  QueueSnapshot(this.paused, this.jobs);
  final bool paused;
  final List<QueueJob> jobs;
  List<QueueJob> get running => jobs
      .where((job) => {'running', 'interrupted'}.contains(job.status))
      .toList();
  List<QueueJob> get queued =>
      jobs.where((job) => job.status == 'queued').toList();
}

/// Cross-process resource reservations for trusted repository tooling.
/// Interrupted owners are deliberately not reclaimed by age or PID: a child
/// could still be running. Inspect the recorded owner before manual recovery.
class ResourceQueue {
  ResourceQueue(this.directory);
  final Directory directory;
  static final Map<String, Future<void>> _transactions = {};

  static Future<ResourceQueue> forRepository(Directory checkout) async {
    // Each trusted checkout opts in locally. Never start a second queue when
    // a shared checkout is missing or its configuration cannot be read.
    final config = await Process.run('git', [
      'config',
      '--local',
      '--get-all',
      'wowgallery.queueRepository',
    ], workingDirectory: checkout.path);
    final root = config.stdout.toString().trim();
    if (config.exitCode != 0 ||
        !Directory(root).isAbsolute ||
        root.contains('\n') ||
        root.contains('\r')) {
      throw StateError(
        'Configure a single absolute wowgallery.queueRepository',
      );
    }
    final anchor = await Directory(root).resolveSymbolicLinks();
    final result = await Process.run('git', [
      'rev-parse',
      '--path-format=absolute',
      '--git-common-dir',
      '--show-toplevel',
    ], workingDirectory: anchor);
    if (result.exitCode != 0)
      throw StateError('Cannot identify repository resource scope');
    final paths = const LineSplitter().convert(result.stdout as String);
    if (paths.length != 2 ||
        !await FileSystemEntity.identical(paths.last, anchor)) {
      throw StateError('The resource anchor must be a checkout root');
    }
    final common = await Directory(paths.first).resolveSymbolicLinks();
    return ResourceQueue(Directory('$common/dev-execution'));
  }

  static Future<String> checkoutResource(Directory checkout) async {
    var path = await checkout.resolveSymbolicLinks();
    if (Platform.isWindows) path = path.toLowerCase().replaceAll('/', r'\');
    return 'checkout:$path';
  }

  static QueueSnapshot _snapshot(Map<String, dynamic> state) =>
      QueueSnapshot(state['paused'] as bool, [
        for (final job in state['jobs'] as List)
          QueueJob(Map<String, dynamic>.from(job as Map)),
      ]);

  Future<QueueSnapshot> snapshot() => _transaction(_snapshot);

  /// The writer replaces state.json atomically. Inventory reads that snapshot
  /// without taking a lease or initializing, repairing, or rewriting state.
  Future<QueueSnapshot?> readOnlySnapshot() async {
    try {
      final file = File('${directory.path}/state.json');
      final state = jsonDecode(await file.readAsString());
      if (state is! Map<String, dynamic> ||
          state['version'] != 1 ||
          state['paused'] is! bool ||
          state['jobs'] is! List) {
        return null;
      }
      final result = _snapshot(state);
      if (result.jobs.any(
        (job) =>
            job.value['status'] is! String ||
            job.value['resources'] is! List ||
            (job.value['resources'] as List).any(
              (resource) => resource is! String,
            ),
      )) {
        return null;
      }
      return result;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> pause() => _transaction((state) {
    state['paused'] = true;
    for (final job in (state['jobs'] as List).cast<Map<String, dynamic>>()) {
      if (job['status'] == 'queued') {
        job['status'] = 'cancelled';
        job['finishedUtc'] = DateTime.now().toUtc().toIso8601String();
      }
    }
  });

  Future<void> resume() => _transaction((state) => state['paused'] = false);

  Future<ResourceLease> acquire(
    Set<String> resources, {
    required String label,
    bool Function()? cancelled,
    Duration waitTimeout = const Duration(minutes: 30),
  }) async {
    if (resources.isEmpty ||
        resources.any((key) => key.isEmpty || key.contains('\n'))) {
      throw ArgumentError('Nonempty resource keys required');
    }
    final timer = Stopwatch()..start();
    final token =
        '$pid-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
    await _transaction((state) {
      if (state['paused'] as bool) throw const QueuePaused();
      (state['jobs'] as List).add(<String, dynamic>{
        'id': token,
        'pid': pid,
        'label': label,
        'resources': resources.toList()..sort(),
        'status': 'queued',
        'queuedUtc': DateTime.now().toUtc().toIso8601String(),
      });
    });
    String? queuedState;
    while (true) {
      bool? cancellationChecked;
      final status = await _transaction(
        (state) {
          final jobs = (state['jobs'] as List).cast<Map<String, dynamic>>();
          final index = jobs.indexWhere((job) => job['id'] == token);
          if (index < 0) throw StateError('Queue request disappeared');
          final job = jobs[index];
          if (job['status'] == 'cancelled') return 'cancelled';
          if (cancellationChecked ?? (cancelled?.call() ?? false)) {
            job['status'] = 'cancelled';
          } else if (timer.elapsed >= waitTimeout) {
            job['status'] = 'timedOut';
          } else {
            bool runningConflict(Set<String> keys) => jobs.any(
              (other) =>
                  {'running', 'interrupted'}.contains(other['status']) &&
                  (other['resources'] as List).any(keys.contains),
            );
            final blocked =
                runningConflict(resources) ||
                jobs.asMap().entries.any((entry) {
                  final other = entry.value;
                  if (other['id'] == token) return false;
                  final competes = (other['resources'] as List).any(
                    resources.contains,
                  );
                  return competes &&
                      entry.key < index &&
                      other['status'] == 'queued' &&
                      !runningConflict(
                        (other['resources'] as List).cast<String>().toSet(),
                      );
                });
            if (!blocked) {
              job['status'] = 'running';
              job['grantedUtc'] = DateTime.now().toUtc().toIso8601String();
              job['waitMs'] = timer.elapsedMilliseconds;
            }
          }
          if (job['status'] == 'cancelled' || job['status'] == 'timedOut') {
            job['finishedUtc'] = DateTime.now().toUtc().toIso8601String();
          }
          return job['status'] as String;
        },
        reuse: queuedState == null
            ? null
            : (
                serialized: queuedState!,
                value: 'queued',
                valid: () {
                  final value = cancelled?.call() ?? false;
                  cancellationChecked = value;
                  return !value && timer.elapsed < waitTimeout;
                },
              ),
        observe: (serialized, status) {
          queuedState = status == 'queued' ? serialized : null;
        },
      );
      if (status == 'running')
        return ResourceLease._(this, token, timer.elapsed);
      if (status == 'cancelled') throw const QueueCancelled();
      if (status == 'timedOut')
        throw TimeoutException('Timed out waiting for resources', waitTimeout);
      // Waiting must not repeatedly parse the retained history at frame cadence.
      // Recheck ownership under the same lock and preserve the caller's deadline.
      final remaining = waitTimeout - timer.elapsed;
      const interval = Duration(milliseconds: 500);
      if (remaining > Duration.zero) {
        await Future<void>.delayed(remaining < interval ? remaining : interval);
      }
    }
  }

  Future<T> withResources<T>(
    Set<String> resources, {
    required String label,
    required Future<T> Function(ResourceLease lease) action,
    bool Function()? cancelled,
    Duration waitTimeout = const Duration(minutes: 30),
  }) async {
    final lease = await acquire(
      resources,
      label: label,
      cancelled: cancelled,
      waitTimeout: waitTimeout,
    );
    var failed = true;
    try {
      final result = await action(lease);
      failed = false;
      return result;
    } finally {
      await lease.release(failed: failed);
    }
  }

  Future<T> _transaction<T>(
    T Function(Map<String, dynamic>) action, {
    ({String serialized, T value, bool Function() valid})? reuse,
    void Function(String serialized, T result)? observe,
  }) async {
    await directory.create(recursive: true);
    final resolved = await directory.resolveSymbolicLinks();
    final key = Platform.isWindows ? resolved.toLowerCase() : resolved;
    final previous = _transactions[key] ?? Future<void>.value();
    final completed = Completer<void>();
    _transactions[key] = completed.future;
    await previous;
    RandomAccessFile? lock;
    var locked = false;
    try {
      lock = await File('${directory.path}/state.lock')
          .open(mode: FileMode.append);
      await lock.lock(FileLock.blockingExclusive);
      locked = true;
      final file = File('${directory.path}/state.json');
      final marker = File('${directory.path}/initialized');
      final exists = await file.exists();
      if (!exists && await marker.exists()) {
        throw const FormatException(
          'Resource state disappeared; inspect interrupted owners',
        );
      }
      final original = exists ? await file.readAsString() : null;
      // Only a previously blocked result can be reused. The exact bytes and
      // local cancellation/deadline are rechecked while holding the same lock;
      // resource admission always takes the complete transaction below.
      if (reuse != null && original == reuse.serialized && reuse.valid()) {
        return reuse.value;
      }
      final state = original != null
          ? Map<String, dynamic>.from(jsonDecode(original) as Map)
          : <String, dynamic>{
              'version': 1,
              'paused': false,
              'jobs': <dynamic>[],
            };
      if (state['version'] != 1 ||
          state['paused'] is! bool ||
          state['jobs'] is! List) {
        throw const FormatException('Invalid resource queue state');
      }
      final result = action(state);
      final encoded = jsonEncode(state);
      if (encoded != original) {
        final temporary = File(
          '${directory.path}/state-$pid-${DateTime.now().microsecondsSinceEpoch}.tmp',
        );
        await temporary.writeAsString(encoded, flush: true);
        await temporary.rename(file.path);
      }
      if (!await marker.exists()) await marker.writeAsString('1', flush: true);
      observe?.call(encoded, result);
      return result;
    } finally {
      try {
        if (lock != null) {
          try {
            if (locked) await lock.unlock();
          } finally {
            await lock.close();
          }
        }
      } finally {
        completed.complete();
        if (identical(_transactions[key], completed.future))
          _transactions.remove(key);
      }
    }
  }
}

class ResourceLease {
  ResourceLease._(this._queue, this.id, this.waited);
  final ResourceQueue _queue;
  final String id;
  final Duration waited;
  bool _released = false;
  bool _quarantined = false;
  final _active = Stopwatch()..start();

  Future<void> requireActive() async {
    final snapshot = await _queue.readOnlySnapshot();
    if (_released ||
        _quarantined ||
        snapshot == null ||
        !snapshot.jobs.any(
          (job) =>
              job.value['id'] == id &&
              job.value['pid'] == pid &&
              job.status == 'running',
        )) {
      throw StateError('Resource lease is no longer active');
    }
  }

  Future<void> release({bool failed = false}) async {
    if (_released || _quarantined) return;
    await _queue._transaction((state) {
      final job = (state['jobs'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((job) => job['id'] == id);
      if (job['status'] != 'running' || job['pid'] != pid) {
        throw StateError('Only this resource owner may release its lease');
      }
      job['status'] = failed ? 'failed' : 'released';
      job['finishedUtc'] = DateTime.now().toUtc().toIso8601String();
      job['activeMs'] = _active.elapsedMilliseconds;
      job['totalMs'] = waited.inMilliseconds + _active.elapsedMilliseconds;
    });
    _released = true;
  }

  Future<void> quarantine(String reason) async {
    if (_released) throw StateError('Lease already released');
    await _queue._transaction((state) {
      final job = (state['jobs'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((job) => job['id'] == id);
      if (job['pid'] != pid || job['status'] != 'running')
        throw StateError('Not the current resource owner');
      job['status'] = 'interrupted';
      job['reason'] = reason;
    });
    _quarantined = true;
  }
}
