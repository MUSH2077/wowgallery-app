import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wowgallery/plugins/asset_fingerprint_cache.dart';
import 'package:wowgallery/plugins/asset_fingerprints.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

// Synthetic feature receipts isolate cache behavior from fingerprint accuracy.
AssetFingerprint _feature(int seed) {
  final input = img.encodePng(
    img.fill(
      img.Image(width: 1, height: 1),
      color: img.ColorRgb8(seed, seed, seed),
    ),
  );
  return AssetFingerprint.fromJson({
    'algorithm': AssetFingerprint.algorithmVersion,
    'digest': sha256.convert(input).toString(),
    'hash': '0000000000000000',
    'width': 1,
    'height': 1,
    'rgb': base64Encode(List.filled(768, seed)),
  });
}

FingerprintCacheTicket _ticket(AssetFingerprintCache cache) =>
    cache.ticket(cancellation: PluginCancellation(), isCurrent: () => true);

// A protocol-shaped fault for checking that unrelated errors keep identity.
class _TransportError implements DriftRemoteException {
  const _TransportError(this.remoteCause);
  @override
  final Object remoteCause;
  @override
  StackTrace? get remoteStackTrace => null;
  @override
  String toString() => remoteCause.toString();
}

class _Gate extends QueryInterceptor {
  var holdAfterInsert = false, holdAfterRead = false, holdAfterCommit = false;
  var failAfterPrune = false, failCleanup = false;
  Object? pruneFailure;
  final entered = Completer<void>(), release = Completer<void>();
  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (failCleanup && statement.contains('AND receipt = ?')) {
      throw const FileSystemException('Synthetic cache cleanup failure');
    }
    await super.runCustom(executor, statement, args);
    if (failAfterPrune && statement.contains('ROW_NUMBER()')) {
      throw pruneFailure ??
          const FileSystemException('Synthetic cache write failure');
    }
    if (statement.contains('INSERT INTO fingerprint_features')) {
      if (holdAfterInsert) {
        holdAfterInsert = false;
        entered.complete();
        await release.future;
      }
    }
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final result = await super.runSelect(executor, statement, args);
    if (holdAfterRead && statement.contains('SELECT CASE')) {
      holdAfterRead = false;
      entered.complete();
      await release.future;
    }
    return result;
  }

  @override
  Future<void> commitTransaction(TransactionExecutor executor) async {
    await super.commitTransaction(executor);
    if (holdAfterCommit) {
      holdAfterCommit = false;
      entered.complete();
      await release.future;
    }
  }
}

class _RawUser implements QueryExecutorUser {
  @override
  int get schemaVersion => 1;
  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {}
}

void main() {
  late Directory root;
  late AssetFingerprintCache cache;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('fingerprint-cache-');
    cache = await AssetFingerprintCache.open(root);
  });
  tearDown(() async {
    await cache.close();
    await root.delete(recursive: true);
  });

  test(
    'actual input digest and policy version survive close and reopen',
    () async {
      final feature = _feature(25);
      final oldTicket = _ticket(cache);
      expect(
        await cache.store(feature, ticket: oldTicket),
        FingerprintCacheWriteStatus.stored,
      );
      await cache.close();
      cache = await AssetFingerprintCache.open(root);
      expect(
        await cache.store(feature, ticket: oldTicket),
        FingerprintCacheWriteStatus.obsolete,
      );
      expect(
        (await cache.lookup(
          feature.byteDigest,
          ticket: _ticket(cache),
        ))?.toJson(),
        feature.toJson(),
      );
      expect(
        await cache.lookup(_feature(26).byteDigest, ticket: _ticket(cache)),
        null,
      );
      expect((await cache.usage()).entries, 1);
    },
  );

  test(
    'entry capacity evicts old features without losing newer receipts',
    () async {
      await cache.close();
      cache = await AssetFingerprintCache.open(root, maxEntries: 2);
      final a = _feature(1), b = _feature(2), c = _feature(3);
      for (final feature in [a, b, c]) {
        expect(
          await cache.store(feature, ticket: _ticket(cache)),
          FingerprintCacheWriteStatus.stored,
        );
      }
      expect(await cache.lookup(a.byteDigest, ticket: _ticket(cache)), null);
      expect(
        (await cache.lookup(b.byteDigest, ticket: _ticket(cache)))?.byteDigest,
        b.byteDigest,
      );
      expect(
        (await cache.lookup(c.byteDigest, ticket: _ticket(cache)))?.byteDigest,
        c.byteDigest,
      );
      expect((await cache.usage()).entries, 2);
      final d = _feature(4);
      await cache.store(b, ticket: _ticket(cache));
      await cache.store(d, ticket: _ticket(cache));
      expect(await cache.lookup(c.byteDigest, ticket: _ticket(cache)), null);
      expect(
        (await cache.lookup(b.byteDigest, ticket: _ticket(cache)))?.byteDigest,
        b.byteDigest,
      );
      expect((await cache.usage()).entries, 2);
    },
  );

  test(
    'invalidated worker tickets cannot store into a later context',
    () async {
      final old = _ticket(cache), feature = _feature(7);
      cache.invalidatePendingWrites();
      expect(
        await cache.store(feature, ticket: old),
        FingerprintCacheWriteStatus.obsolete,
      );
      expect((await cache.usage()).entries, 0);
      expect(
        await cache.store(feature, ticket: _ticket(cache)),
        FingerprintCacheWriteStatus.stored,
      );
      expect(
        (await cache.lookup(
          feature.byteDigest,
          ticket: _ticket(cache),
        ))?.byteDigest,
        feature.byteDigest,
      );
      final cancelled = cache.ticket(
        cancellation: PluginCancellation()..cancel(),
        isCurrent: () => true,
      );
      expect(
        await cache.store(feature, ticket: cancelled),
        FingerprintCacheWriteStatus.obsolete,
      );
      final obsolete = cache.ticket(
        cancellation: PluginCancellation(),
        isCurrent: () => false,
      );
      expect(
        await cache.store(feature, ticket: obsolete),
        FingerprintCacheWriteStatus.obsolete,
      );
      await expectLater(
        cache.lookup(feature.byteDigest, ticket: obsolete),
        throwsA(isA<FingerprintCacheObsolete>()),
      );
    },
  );

  test(
    'byte capacity and oversized single entries do not overrun the budget',
    () async {
      await cache.close();
      final a = _feature(11), b = _feature(12);
      final entryBytes = utf8.encode(jsonEncode(a.toJson())).length;
      cache = await AssetFingerprintCache.open(root, maxBytes: entryBytes + 64);
      await cache.store(a, ticket: _ticket(cache));
      await cache.store(b, ticket: _ticket(cache));
      expect(await cache.lookup(a.byteDigest, ticket: _ticket(cache)), null);
      expect((await cache.usage()).entries, 1);
      expect(
        (await cache.usage()).featureBytes,
        lessThanOrEqualTo(entryBytes + 64),
      );
      await cache.close();
      cache = await AssetFingerprintCache.open(root, maxBytes: 1);
      expect(
        await cache.store(a, ticket: _ticket(cache)),
        FingerprintCacheWriteStatus.budgetExceeded,
      );
      expect((await cache.usage()).entries, 0);
    },
  );

  test(
    'repeated input reuses one record and invalid digests are explicit',
    () async {
      final feature = _feature(30);
      await cache.store(feature, ticket: _ticket(cache));
      await cache.store(feature, ticket: _ticket(cache));
      expect((await cache.usage()).entries, 1);
      await expectLater(
        cache.lookup('../source/path', ticket: _ticket(cache)),
        throwsFormatException,
      );
    },
  );

  test('algorithm and encoding namespaces are both part of the key', () async {
    await cache.close();
    late QueryExecutor raw;
    cache = AssetFingerprintCache.testing(() => raw = NativeDatabase.memory());
    final feature = _feature(31);
    await cache.store(feature, ticket: _ticket(cache));
    await raw.runCustom(
      "UPDATE fingerprint_features SET algorithm = 'future-algorithm'",
    );
    expect(
      await cache.lookup(feature.byteDigest, ticket: _ticket(cache)),
      null,
    );
    await cache.store(feature, ticket: _ticket(cache));
    await raw.runCustom(
      "UPDATE fingerprint_features SET encoding = 'future-encoding'",
    );
    expect(
      await cache.lookup(feature.byteDigest, ticket: _ticket(cache)),
      null,
    );
    expect((await cache.usage()).entries, 2);
  });

  test(
    'failed writes roll back inserts and eviction, then permit retry',
    () async {
      await cache.close();
      final gate = _Gate();
      cache = AssetFingerprintCache.testing(
        () => NativeDatabase.memory().interceptWith(gate),
        maxEntries: 1,
      );
      final a = _feature(40), b = _feature(41);
      await cache.store(a, ticket: _ticket(cache));
      gate.failAfterPrune = true;
      await expectLater(
        cache.store(b, ticket: _ticket(cache)),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        (await cache.lookup(a.byteDigest, ticket: _ticket(cache)))?.byteDigest,
        a.byteDigest,
      );
      expect(await cache.lookup(b.byteDigest, ticket: _ticket(cache)), null);
      final unrelated = _TransportError(
        StateError('FingerprintCacheSchemaMismatch'),
      );
      gate.pruneFailure = unrelated;
      await expectLater(
        cache.store(b, ticket: _ticket(cache)),
        throwsA(same(unrelated)),
      );
      Object tooDeep = const FingerprintCacheSchemaMismatch();
      for (var depth = 0; depth < 9; depth++) {
        tooDeep = _TransportError(tooDeep);
      }
      gate.pruneFailure = tooDeep;
      await expectLater(
        cache.store(b, ticket: _ticket(cache)),
        throwsA(same(tooDeep)),
      );
      expect(
        (await cache.lookup(a.byteDigest, ticket: _ticket(cache)))?.byteDigest,
        a.byteDigest,
      );
      gate.failAfterPrune = false;
      expect(
        await cache.store(b, ticket: _ticket(cache)),
        FingerprintCacheWriteStatus.stored,
      );
      expect((await cache.usage()).entries, 1);
    },
  );

  test(
    'an invalidated in-flight transaction rolls back without a backlog',
    () async {
      await cache.close();
      final gate = _Gate();
      cache = AssetFingerprintCache.testing(
        () => NativeDatabase.memory().interceptWith(gate),
      );
      await cache.usage();
      gate.holdAfterInsert = true;
      final feature = _feature(50);
      final active = cache.store(feature, ticket: _ticket(cache));
      await gate.entered.future.timeout(const Duration(seconds: 2));
      await expectLater(cache.usage(), throwsStateError);
      await expectLater(
        cache.lookup(feature.byteDigest, ticket: _ticket(cache)),
        throwsStateError,
      );
      await expectLater(cache.rebuild(), throwsStateError);
      cache.invalidatePendingWrites();
      gate.release.complete();
      expect(await active, FingerprintCacheWriteStatus.obsolete);
      expect((await cache.usage()).entries, 0);
    },
  );

  test('late committed results are withdrawn by their own receipt', () async {
    await cache.close();
    final gate = _Gate();
    cache = AssetFingerprintCache.testing(
      () => NativeDatabase.memory().interceptWith(gate),
    );
    await cache.usage();
    gate.holdAfterCommit = true;
    final feature = _feature(51);
    final active = cache.store(feature, ticket: _ticket(cache));
    await gate.entered.future.timeout(const Duration(seconds: 2));
    cache.invalidatePendingWrites();
    gate.release.complete();
    expect(await active, FingerprintCacheWriteStatus.obsolete);
    expect(
      await cache.lookup(feature.byteDigest, ticket: _ticket(cache)),
      null,
    );
  });

  test('late cleanup cannot remove a different connection receipt', () async {
    await cache.close();
    final file = File('${root.path}/asset-fingerprints/features.sqlite3');
    final gate = _Gate();
    cache = AssetFingerprintCache.testing(
      () => NativeDatabase(file).interceptWith(gate),
    );
    await cache.usage();
    final other = await AssetFingerprintCache.open(root);
    try {
      final feature = _feature(53);
      gate.holdAfterCommit = true;
      final active = cache.store(feature, ticket: _ticket(cache));
      await gate.entered.future.timeout(const Duration(seconds: 2));
      await other.store(feature, ticket: _ticket(other));
      cache.invalidatePendingWrites();
      gate.release.complete();
      expect(await active, FingerprintCacheWriteStatus.obsolete);
      expect(
        (await other.lookup(
          feature.byteDigest,
          ticket: _ticket(other),
        ))?.byteDigest,
        feature.byteDigest,
      );
      expect((await cache.usage()).entries, 1);
    } finally {
      if (!gate.release.isCompleted) gate.release.complete();
      await other.close();
    }
  });

  test('failed withdrawal poisons the object until explicit rebuild', () async {
    await cache.close();
    final gate = _Gate();
    cache = AssetFingerprintCache.testing(
      () => NativeDatabase.memory().interceptWith(gate),
    );
    await cache.usage();
    gate.holdAfterCommit = true;
    gate.failCleanup = true;
    final feature = _feature(52);
    final active = cache.store(feature, ticket: _ticket(cache));
    await gate.entered.future.timeout(const Duration(seconds: 2));
    cache.invalidatePendingWrites();
    final failure = expectLater(active, throwsA(isA<FileSystemException>()));
    gate.release.complete();
    await failure;
    await expectLater(cache.usage(), throwsStateError);
    await cache.rebuild();
    expect((await cache.usage()).entries, 0);
    expect(
      await cache.store(feature, ticket: _ticket(cache)),
      FingerprintCacheWriteStatus.stored,
    );
  });

  test(
    'deferred reads cannot publish after cancellation or context changes',
    () async {
      for (final cancelOnly in [true, false]) {
        await cache.close();
        final gate = _Gate();
        cache = AssetFingerprintCache.testing(
          () => NativeDatabase.memory().interceptWith(gate),
        );
        final feature = _feature(60);
        await cache.store(feature, ticket: _ticket(cache));
        gate.holdAfterRead = true;
        var current = true;
        final cancellation = PluginCancellation();
        final ticket = cache.ticket(
          cancellation: cancellation,
          isCurrent: () => current,
        );
        final active = cache.lookup(feature.byteDigest, ticket: ticket);
        await gate.entered.future.timeout(const Duration(seconds: 2));
        if (cancelOnly) {
          cancellation.cancel();
        } else {
          current = false;
        }
        final failure = expectLater(
          active,
          throwsA(isA<FingerprintCacheObsolete>()),
        );
        gate.release.complete();
        await failure;
        expect(
          (await cache.lookup(
            feature.byteDigest,
            ticket: _ticket(cache),
          ))?.byteDigest,
          feature.byteDigest,
          reason: 'cancelOnly=$cancelOnly',
        );
      }
    },
  );

  test(
    'close waits for active transaction cleanup and rejects later work',
    () async {
      await cache.close();
      final gate = _Gate();
      cache = AssetFingerprintCache.testing(
        () => NativeDatabase.memory().interceptWith(gate),
      );
      await cache.usage();
      gate.holdAfterInsert = true;
      final active = cache.store(_feature(61), ticket: _ticket(cache));
      await gate.entered.future.timeout(const Duration(seconds: 2));
      var closed = false;
      final closing = cache.close().then((_) => closed = true);
      await Future<void>.delayed(Duration.zero);
      expect(closed, false);
      gate.release.complete();
      expect(await active, FingerprintCacheWriteStatus.obsolete);
      await closing;
      await expectLater(cache.usage(), throwsStateError);
    },
  );

  test(
    'corrupt rows fail explicitly and rebuilding preserves unrelated files',
    () async {
      await cache.close();
      late QueryExecutor raw;
      cache = AssetFingerprintCache.testing(
        () => raw = NativeDatabase.memory(),
      );
      final feature = _feature(70);
      await cache.store(feature, ticket: _ticket(cache));
      await raw.runCustom(
        'UPDATE fingerprint_features SET payload = ?, bytes = ?',
        ['[]', 2],
      );
      await expectLater(
        cache.lookup(feature.byteDigest, ticket: _ticket(cache)),
        throwsFormatException,
      );
      await cache.rebuild();
      expect((await cache.usage()).entries, 0);
      await cache.close();
      cache = await AssetFingerprintCache.open(root);
      await cache.usage();
      await cache.close();
      final file = File('${root.path}/asset-fingerprints/features.sqlite3');
      final unrelated = File('${root.path}/library.sqlite3');
      await unrelated.writeAsBytes([1, 3, 5, 7]);
      await file.writeAsBytes(utf8.encode('not a sqlite database'));
      cache = await AssetFingerprintCache.open(root);
      await expectLater(
        cache.usage(),
        throwsA(
          predicate<Object>(
            (error) => error.toString().contains('not a database'),
          ),
        ),
      );
      await cache.rebuild();
      expect((await cache.usage()).entries, 0);
      expect(await unrelated.readAsBytes(), [1, 3, 5, 7]);
      expect(
        await cache.store(feature, ticket: _ticket(cache)),
        FingerprintCacheWriteStatus.stored,
      );
    },
  );

  test(
    'future database versions are preserved without automatic replacement',
    () async {
      await cache.usage();
      await cache.close();
      final file = File('${root.path}/asset-fingerprints/features.sqlite3');
      final raw = NativeDatabase(file, enableMigrations: false);
      await raw.ensureOpen(_RawUser());
      await raw.runCustom('PRAGMA user_version = 99');
      await raw.close();
      final before = sha256.convert(await file.readAsBytes()).toString();
      cache = await AssetFingerprintCache.open(root);
      final opening = cache.usage().catchError((
        Object error,
        StackTrace stack,
      ) {
        final types = <String>[];
        Object cause = error;
        for (var depth = 0; depth < 8; depth++) {
          types.add(cause.runtimeType.toString());
          if (cause is! DriftRemoteException) break;
          cause = cause.remoteCause;
        }
        stderr.writeln(
          'fingerprint-cache-schema-error-types: ${types.join(' -> ')}',
        );
        Error.throwWithStackTrace(error, stack);
      });
      await expectLater(
        opening,
        throwsA(isA<FingerprintCacheSchemaMismatch>()),
      );
      await cache.close();
      expect(sha256.convert(await file.readAsBytes()).toString(), before);
    },
  );

  test('oversized damaged rows are rejected before payload transfer', () async {
    await cache.close();
    // This synthetic damaged schema lacks constraints. The production schema
    // keeps its CHECKs; no validation is disabled to make this fixture pass.
    final raw = NativeDatabase.memory();
    await raw.ensureOpen(_RawUser());
    await raw.runCustom('''CREATE TABLE fingerprint_features (
      digest TEXT, algorithm TEXT, encoding TEXT, payload TEXT, bytes INTEGER
    )''');
    final feature = _feature(80);
    final payload = jsonEncode({...feature.toJson(), 'padding': 'x' * 4096});
    await raw
        .runCustom('INSERT INTO fingerprint_features VALUES (?, ?, ?, ?, ?)', [
          feature.byteDigest,
          feature.algorithm,
          AssetFingerprintCache.encodingVersion,
          payload,
          utf8.encode(payload).length,
        ]);
    cache = AssetFingerprintCache.testing(() => raw);
    await expectLater(
      cache.lookup(feature.byteDigest, ticket: _ticket(cache)),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('exceeds'),
        ),
      ),
    );
  });

  test(
    'native page limit bounds the dedicated database file capacity',
    () async {
      await cache.close();
      late QueryExecutor raw;
      cache = AssetFingerprintCache.testing(
        () => raw = NativeDatabase.memory(),
      );
      await cache.usage();
      final pages =
          (await raw.runSelect(
                'PRAGMA max_page_count',
                [],
              )).single.values.single
              as int;
      final size =
          (await raw.runSelect('PRAGMA page_size', [])).single.values.single
              as int;
      expect(
        pages * size,
        lessThanOrEqualTo(AssetFingerprintCache.maxDiskBytes),
      );
    },
  );
}
