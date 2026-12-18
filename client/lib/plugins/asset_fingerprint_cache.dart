import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import 'asset_fingerprints.dart';
import 'plugin_runtime.dart';

enum FingerprintCacheWriteStatus { stored, obsolete, budgetExceeded }

class FingerprintCacheObsolete implements Exception {
  const FingerprintCacheObsolete();
}

class FingerprintCacheSchemaMismatch implements Exception {
  const FingerprintCacheSchemaMismatch();
}

/// A host-supplied lifecycle guard, not evidence of media authorization.
class FingerprintCacheTicket {
  FingerprintCacheTicket._(
    this._owner,
    this._epoch,
    this.cancellation,
    this.isCurrent,
  );
  final AssetFingerprintCache _owner;
  final int _epoch;
  final PluginCancellation cancellation;
  final bool Function() isCurrent;
}

/// Disposable feature data only. Creator corrections and decisions live elsewhere.
/// Production SQL runs in Drift's background isolate. One operation is admitted
/// at a time; callers retain their media lease and bound their own wait budget.
class AssetFingerprintCache {
  AssetFingerprintCache._(
    this._executors,
    this._file,
    this.maxEntries,
    this.maxBytes,
  ) {
    if (maxEntries < 1 ||
        maxEntries > 2048 ||
        maxBytes < 1 ||
        maxBytes > 4 * 1024 * 1024) {
      throw ArgumentError('Feature cache limits exceed the bounded capacity');
    }
    _database = _newDatabase();
  }
  static const encodingVersion = 'fingerprint-json-utf8-v1';
  static const maxFeatureBytes = 2048;
  static const maxDiskBytes = 16 * 1024 * 1024;
  final QueryExecutor Function() _executors;
  final File? _file;
  final int maxEntries, maxBytes;
  late _FingerprintDatabase _database;
  final String _receiptPrefix = List.generate(
    16,
    (_) => Random.secure().nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
  var _epoch = 0, _receiptCounter = 0;
  var _closed = false, _poisoned = false;
  Completer<void>? _active;
  Future<void>? _closing;

  _FingerprintDatabase _newDatabase() => _FingerprintDatabase(
    _executors(),
    allowMemoryJournal: _file == null,
    maxEntries: maxEntries,
    maxBytes: maxBytes,
  );

  static Future<AssetFingerprintCache> open(
    Directory parent, {
    int maxEntries = 2048,
    int maxBytes = 4 * 1024 * 1024,
  }) async {
    final folder = Directory(
      p.join(parent.absolute.path, 'asset-fingerprints'),
    );
    final type = await FileSystemEntity.type(folder.path, followLinks: false);
    if (type != FileSystemEntityType.directory &&
        type != FileSystemEntityType.notFound) {
      throw StateError('Feature cache directory must be owned storage');
    }
    await folder.create(recursive: true);
    final file = File(p.join(folder.path, 'features.sqlite3'));
    await _checkOwnedFile(file);
    return AssetFingerprintCache._(
      () => NativeDatabase.createInBackground(file),
      file,
      maxEntries,
      maxBytes,
    );
  }

  /// Executor injection is only for synthetic fault tests, never plugin input.
  @visibleForTesting
  factory AssetFingerprintCache.testing(
    QueryExecutor Function() executors, {
    int maxEntries = 2048,
    int maxBytes = 4 * 1024 * 1024,
  }) => AssetFingerprintCache._(executors, null, maxEntries, maxBytes);

  static Future<void> _checkOwnedFile(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.notFound) {
      throw StateError('Feature cache file must be owned storage');
    }
  }

  FingerprintCacheTicket ticket({
    required PluginCancellation cancellation,
    required bool Function() isCurrent,
  }) => FingerprintCacheTicket._(this, _epoch, cancellation, isCurrent);

  void invalidatePendingWrites() => _epoch++;

  bool _valid(FingerprintCacheTicket ticket) =>
      identical(ticket._owner, this) &&
      ticket._epoch == _epoch &&
      !_closed &&
      !ticket.cancellation.isCancelled &&
      ticket.isCurrent();

  Future<T> _run<T>(
    Future<T> Function() operation, {
    bool recovering = false,
  }) async {
    if (_closed) {
      throw StateError('Feature cache is closed');
    }
    if (_poisoned && !recovering) {
      throw StateError('Feature cache requires rebuilding');
    }
    if (_active != null) {
      throw StateError('Feature cache is busy');
    }
    final active = Completer<void>();
    _active = active;
    try {
      return await operation();
    } on DriftRemoteException catch (error, stack) {
      // Native beforeOpen failures cross both directions of Drift's protocol.
      // Normalize only our exact schema error; retain every other failure.
      Object cause = error;
      for (var depth = 0; depth < 8 && cause is DriftRemoteException; depth++) {
        cause = cause.remoteCause;
      }
      if (cause is FingerprintCacheSchemaMismatch) {
        Error.throwWithStackTrace(cause, stack);
      }
      rethrow;
    } finally {
      _active = null;
      active.complete();
    }
  }

  Future<AssetFingerprint?> lookup(
    String cachedInputDigest, {
    required FingerprintCacheTicket ticket,
  }) => _run(() async {
    if (!_valid(ticket)) {
      throw const FingerprintCacheObsolete();
    }
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(cachedInputDigest)) {
      throw const FormatException('Invalid cached input digest');
    }
    final row = await _database
        .customSelect(
          '''
      SELECT CASE WHEN bytes BETWEEN 1 AND $maxFeatureBytes
        AND bytes = length(CAST(payload AS BLOB)) THEN payload END AS payload
      FROM fingerprint_features WHERE digest = ? AND algorithm = ? AND encoding = ?
    ''',
          variables: [
            Variable(cachedInputDigest),
            Variable(AssetFingerprint.algorithmVersion),
            Variable(encodingVersion),
          ],
        )
        .getSingleOrNull();
    if (!_valid(ticket)) {
      throw const FingerprintCacheObsolete();
    }
    if (row == null) {
      return null;
    }
    final payload = row.readNullable<String>('payload');
    if (payload == null) {
      throw const FormatException('Feature cache payload exceeds its budget');
    }
    final decoded = jsonDecode(payload);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid feature cache object');
    }
    final feature = AssetFingerprint.fromJson(decoded);
    if (feature.byteDigest != cachedInputDigest) {
      throw const FormatException('Feature cache receipt does not match input');
    }
    return feature;
  });

  Future<FingerprintCacheWriteStatus> store(
    AssetFingerprint feature, {
    required FingerprintCacheTicket ticket,
  }) => _run(() async {
    if (!_valid(ticket)) {
      return FingerprintCacheWriteStatus.obsolete;
    }
    final checked = AssetFingerprint.fromJson(feature.toJson());
    final payload = jsonEncode(checked.toJson());
    final bytes = utf8.encode(payload).length;
    if (bytes > maxFeatureBytes || bytes > maxBytes) {
      return FingerprintCacheWriteStatus.budgetExceeded;
    }
    final receipt = '$_receiptPrefix:${++_receiptCounter}';
    try {
      await _database.transaction(() async {
        if (!_valid(ticket)) {
          throw const FingerprintCacheObsolete();
        }
        final order = await _database
            .customSelect(
              'SELECT COALESCE(MAX(sequence), 0) + 1 AS next FROM fingerprint_features',
            )
            .getSingle();
        if (!_valid(ticket)) {
          throw const FingerprintCacheObsolete();
        }
        await _database.customStatement(
          '''
          INSERT INTO fingerprint_features
            (digest, algorithm, encoding, payload, bytes, sequence, receipt)
          VALUES (?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(digest, algorithm, encoding) DO UPDATE SET
            payload = excluded.payload, bytes = excluded.bytes,
            sequence = excluded.sequence, receipt = excluded.receipt
        ''',
          [
            checked.byteDigest,
            checked.algorithm,
            encodingVersion,
            payload,
            bytes,
            order.read<int>('next'),
            receipt,
          ],
        );
        await _database.trim();
        if (!_valid(ticket)) {
          throw const FingerprintCacheObsolete();
        }
      });
    } on FingerprintCacheObsolete {
      return FingerprintCacheWriteStatus.obsolete;
    }
    if (!_valid(ticket)) {
      try {
        await _database.customStatement(
          '''
          DELETE FROM fingerprint_features
          WHERE digest = ? AND algorithm = ? AND encoding = ? AND receipt = ?
        ''',
          [checked.byteDigest, checked.algorithm, encodingVersion, receipt],
        );
      } catch (_) {
        // Cleanup failure is observable and this object cannot expose the row.
        _poisoned = true;
        rethrow;
      }
      return FingerprintCacheWriteStatus.obsolete;
    }
    return FingerprintCacheWriteStatus.stored;
  });

  Future<({int entries, int featureBytes})> usage() => _run(() async {
    final row = await _database.customSelect('''
      SELECT COUNT(*) AS entries, COALESCE(SUM(length(CAST(payload AS BLOB))), 0) AS bytes
      FROM fingerprint_features
    ''').getSingle();
    return (
      entries: row.read<int>('entries'),
      featureBytes: row.read<int>('bytes'),
    );
  });

  /// Explicitly discards only this disposable cache after closing its executor.
  /// Failed opening is lazy, so the object remains available for this recovery.
  Future<void> rebuild() => _run(() async {
    invalidatePendingWrites();
    _poisoned = true;
    await _database.close();
    if (_file case final file?) {
      for (final suffix in ['', '-journal', '-wal', '-shm']) {
        final target = File('${file.path}$suffix');
        await _checkOwnedFile(target);
        if (await target.exists()) {
          await target.delete();
        }
      }
    }
    _database = _newDatabase();
    await _database.customSelect('SELECT 1').get();
    _poisoned = false;
  }, recovering: true);

  Future<void> close() {
    if (_closing case final closing?) {
      return closing;
    }
    _closed = true;
    invalidatePendingWrites();
    final active = _active?.future;
    return _closing = () async {
      if (active != null) {
        await active;
      }
      await _database.close();
    }();
  }
}

/// Dedicated schema; no generated host tables or authoritative library data.
class _FingerprintDatabase extends GeneratedDatabase {
  _FingerprintDatabase(
    super.executor, {
    required this.allowMemoryJournal,
    required this.maxEntries,
    required this.maxBytes,
  });
  final bool allowMemoryJournal;
  final int maxEntries, maxBytes;
  static const applicationId = 0x57474650;

  Future<void> trim() => customStatement(
    '''
    DELETE FROM fingerprint_features WHERE (digest, algorithm, encoding) IN (
      SELECT digest, algorithm, encoding FROM (
        SELECT digest, algorithm, encoding,
          ROW_NUMBER() OVER (ORDER BY sequence DESC) AS position,
          SUM(length(CAST(payload AS BLOB))) OVER (ORDER BY sequence DESC) AS total
        FROM fingerprint_features
      ) WHERE position > ? OR total > ?
    )
  ''',
    [maxEntries, maxBytes],
  );
  @override
  int get schemaVersion => 1;
  @override
  Iterable<TableInfo> get allTables => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      final tables = await customSelect(
        "SELECT COUNT(*) AS n FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'",
      ).getSingle();
      final owner = await customSelect('PRAGMA application_id').getSingle();
      if (tables.read<int>('n') != 0 || owner.data.values.single != 0) {
        throw const FingerprintCacheSchemaMismatch();
      }
      await transaction(() async {
        await customStatement('''
          CREATE TABLE fingerprint_features (
            digest TEXT NOT NULL CHECK(length(digest) = 64),
            algorithm TEXT NOT NULL, encoding TEXT NOT NULL,
            payload TEXT NOT NULL,
            bytes INTEGER NOT NULL CHECK(bytes BETWEEN 1 AND ${AssetFingerprintCache.maxFeatureBytes}
              AND bytes = length(CAST(payload AS BLOB))),
            sequence INTEGER NOT NULL UNIQUE, receipt TEXT NOT NULL,
            PRIMARY KEY(digest, algorithm, encoding)
          ) WITHOUT ROWID
        ''');
        await customStatement('PRAGMA application_id = $applicationId');
      });
    },
    onUpgrade: (_, _, _) async => throw const FingerprintCacheSchemaMismatch(),
    beforeOpen: (_) async {
      final owner = await customSelect('PRAGMA application_id').getSingle();
      if (owner.data.values.single != applicationId) {
        throw const FingerprintCacheSchemaMismatch();
      }
      final pageSize =
          (await customSelect(
                'PRAGMA page_size',
              ).getSingle()).data.values.single
              as int;
      final pages = AssetFingerprintCache.maxDiskBytes ~/ pageSize;
      final actual = (await customSelect(
        'PRAGMA max_page_count = $pages',
      ).getSingle()).data.values.single;
      if (actual != pages) {
        throw StateError('Feature cache exceeds the disk capacity');
      }
      final mode = (await customSelect(
        'PRAGMA journal_mode = DELETE',
      ).getSingle()).data.values.single;
      if (mode != 'delete' && !(allowMemoryJournal && mode == 'memory')) {
        throw StateError(
          'Feature cache cannot establish its bounded journal mode',
        );
      }
      await customStatement('PRAGMA cache_size = -1024');
      await customStatement('PRAGMA mmap_size = 0');
      await customStatement('PRAGMA busy_timeout = 250');
      await trim();
    },
  );
}
