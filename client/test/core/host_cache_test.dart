import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late HostCacheManager cache;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('host-cache-test-');
    cache = HostCacheManager(root);
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });
  Future<File> file(String name, int bytes) =>
      File('${root.path}/$name').writeAsBytes(List.filled(bytes, 1));
  test(
    'a large index retains changes queued while the writer drains',
    () async {
      for (var i = 0; i < 180; ++i) {
        cache.register(
          File('${root.path}/source-$i'),
          CacheCategory.browsing,
          instanceId: 'one',
        );
      }
      final keep = await file('source-180', 7);
      final discard = await file('source-181', 3);
      cache.register(keep, CacheCategory.browsing, instanceId: 'one');
      cache.register(discard, CacheCategory.browsing, instanceId: 'one');
      await cache.forget(discard);
      cache.register(keep, CacheCategory.browsing, instanceId: 'two');
      await cache.flushOwnership();
      expect(cache.ownershipReadable, isTrue);
      final persisted = await File(
        '${root.path}/.wowgallery-cache-owners.json',
      ).readAsString();
      final owners = jsonDecode(persisted)['files'] as Map;
      expect(owners, hasLength(181));
      expect(owners['source-180'], 'two');
      expect(owners, isNot(contains('source-181')));
    },
  );

  test(
    'failed and externally removed media do not leave permanent attribution',
    () async {
      for (var i = 0; i < 40; i++) {
        final aborted = File('${root.path}/source-$i');
        cache.register(aborted, CacheCategory.browsing, instanceId: 'one');
        await cache.forget(aborted);
      }
      final removed = await file('source-100', 1);
      cache.register(removed, CacheCategory.browsing, instanceId: 'one');
      await removed.delete();
      await cache.pruneAttribution();
      await cache.flushOwnership();
      expect((await cache.inspectByInstance()).isEmpty, true);
      expect(
        await File('${root.path}/.wowgallery-cache-owners.json').length(),
        lessThan(100),
      );
    },
  );
  test(
    'attribution survives restart and scoped preview protects leases and changed files',
    () async {
      final a = await file('source-media-owned-123', 9);
      final b = await file('source-media-other-123', 7);
      final legacy = await file('source-media-legacy-123', 5);
      cache.register(a, CacheCategory.browsing, instanceId: 'one');
      cache.register(b, CacheCategory.browsing, instanceId: 'two');
      await cache.flushOwnership();
      cache = HostCacheManager(root);
      final usage = await cache.inspectByInstance();
      expect(usage['one']![CacheCategory.browsing]!.bytes, 9);
      expect(usage[null]![CacheCategory.browsing]!.bytes, 5);
      final preview = await cache.previewClear({
        CacheCategory.browsing,
      }, instanceId: 'one');
      expect(preview.bytes, 9);
      final lease = cache.retain(a);
      expect((await cache.applyPreview(preview)).skipped, 1);
      lease.release();
      final changed = await cache.previewClear({
        CacheCategory.browsing,
      }, instanceId: 'one');
      await a.writeAsBytes([1, 2]);
      expect((await cache.applyPreview(changed)).skipped, 1);
      expect(await b.exists(), true);
      expect(await legacy.exists(), true);
      expect(
        (await cache.applyPreview(
          await cache.previewClear({CacheCategory.browsing}, instanceId: 'one'),
        )).deletedFiles,
        1,
      );
    },
  );
  test(
    'budget preview is non-destructive and never adopts unknown files',
    () async {
      await file('source-123', 10);
      final personal = await file('personal-photo.jpg', 50);
      final preview = await cache.previewClear({
        CacheCategory.browsing,
      }, retainBytes: 4);
      expect(preview.bytes, 10);
      expect(await personal.exists(), true);
      expect((await cache.applyPreview(preview)).deletedBytes, 10);
      expect(await personal.exists(), true);
    },
  );
  test('clear owns only host temporary files and skips a live lease', () async {
    final active = await file('source-media-abc-123', 11);
    final idle = await file('source-123', 7);
    final unrelated = await file('personal-photo.jpg', 13);
    final lease = cache.retain(active);
    final usage = await cache.inspect();
    expect(usage[CacheCategory.browsing]!.bytes, 18);
    final result = await cache.clear({CacheCategory.browsing});
    expect(result.deletedBytes, 7);
    expect(result.skipped, 1);
    expect(result.failures, isEmpty);
    expect(await active.exists(), true);
    expect(await idle.exists(), false);
    expect(await unrelated.exists(), true);
    lease.release();
    lease.release();
    expect((await cache.clear({CacheCategory.browsing})).deletedBytes, 11);
  });
  test(
    'fingerprint SQLite accounting recognizes only fixed direct files after restart',
    () async {
      final directory = await Directory(
        '${root.path}/asset-fingerprints',
      ).create();
      final leases = <CacheLease>[];
      for (final suffix in ['', '-journal', '-wal', '-shm']) {
        final value = await File(
          '${directory.path}/features.sqlite3$suffix',
        ).writeAsBytes([1, 2]);
        leases.add(cache.retain(value));
      }
      final unknown = await File(
        '${directory.path}/private.sqlite3',
      ).writeAsString('keep');
      final nested = await Directory('${directory.path}/nested').create();
      final protected = await File(
        '${nested.path}/features.sqlite3',
      ).writeAsString('keep');
      expect((await cache.inspect())[CacheCategory.browsing]!.bytes, 8);
      expect((await cache.clear({CacheCategory.browsing})).skipped, 4);
      for (final lease in leases) {
        lease.release();
      }
      cache = HostCacheManager(root);
      expect(
        (await cache.inspectByInstance())[null]![CacheCategory.browsing]!.files,
        4,
      );
      expect((await cache.clear({CacheCategory.browsing})).deletedBytes, 8);
      expect(await unknown.readAsString(), 'keep');
      expect(await protected.readAsString(), 'keep');
    },
  );
  test(
    'restart recognizes legacy files; registered export files are separate',
    () async {
      final browsing = await file('source-document-123.image', 5);
      final export = await file('wowgallery-export-123.gif', 9);
      final deleted = <String>[];
      cache.onDeleted.add(deleted.add);
      expect((await cache.clear({CacheCategory.sharing})).deletedBytes, 9);
      expect(deleted.map(p.normalize).toList(), [p.normalize(export.path)]);
      expect(await browsing.exists(), true);
      cache = HostCacheManager(root);
      expect((await cache.inspect())[CacheCategory.browsing]!.bytes, 5);
    },
  );
  test('does not follow links or accept outside paths', () async {
    final outside = await Directory.systemTemp.createTemp('cache-outside-');
    try {
      final protected = await File(
        '${outside.path}/source-9',
      ).writeAsString('keep');
      expect(
        () => cache.register(protected, CacheCategory.browsing),
        throwsArgumentError,
      );
      if (!Platform.isWindows) {
        await Link('${root.path}/source-99').create(protected.path);
      }
      await cache.clear({CacheCategory.browsing});
      expect(await protected.readAsString(), 'keep');
    } finally {
      await outside.delete(recursive: true);
    }
  });
  test('reports partial deletion failure and continues', () async {
    await file('source-1', 3);
    await file('source-2', 4);
    cache = HostCacheManager(
      root,
      deleteFile: (file) async {
        if (file.path.endsWith('source-1')) {
          throw const FileSystemException('busy');
        }
        await file.delete();
      },
    );
    final result = await cache.clear({CacheCategory.browsing});
    expect(result.deletedBytes, 4);
    expect(result.failures.length, 1);
  });
  test(
    'sharing session protects actual share copies and leaves support data alone',
    () async {
      final sharing = await Directory('${root.path}/share_plus').create();
      final clipboard = await Directory('${root.path}/clipboard').create();
      final copy = await File(
        '${sharing.path}/source-media-abc-123.jpg',
      ).writeAsString('copy');
      final document = await File(
        '${sharing.path}/source-document-123.image',
      ).writeAsString('doc');
      final clip = await File(
        '${clipboard.path}/01234567-0123-0123-0123-012345678901.png',
      ).writeAsString('clip');
      final unknown = await File(
        '${sharing.path}/personal.png',
      ).writeAsString('keep');
      for (final name in [
        'host-library',
        'creator-library',
        'local-favorites',
        'source-plugins',
        'saved-media',
      ]) {
        final directory = await Directory('${root.path}/$name').create();
        await File('${directory.path}/source-1').writeAsString('protected');
      }
      final lease = cache.retainSharingSession();
      expect((await cache.inspect())[CacheCategory.sharing]!.bytes, 11);
      final blocked = await cache.clear(CacheCategory.values.toSet());
      expect(blocked.deletedFiles, 0);
      expect(blocked.skipped, 3);
      lease.release();
      final cleared = await HostCacheManager(
        root,
      ).clear({CacheCategory.sharing});
      expect(cleared.deletedBytes, 11);
      for (final file in [copy, document, clip]) {
        expect(await file.exists(), false);
      }
      expect(await unknown.exists(), true);
      expect(
        (await directoryUsage(Directory('${root.path}/source-plugins'))).bytes,
        9,
      );
    },
  );
  test(
    'deleting rejects new readers, concurrent taps share a pass, and invalidates references',
    () async {
      final idle = await file('source-1', 7);
      final entered = Completer<void>(), finish = Completer<void>();
      cache = HostCacheManager(
        root,
        deleteFile: (file) async {
          entered.complete();
          await finish.future;
          await file.delete();
        },
      );
      final references = <String, File>{p.normalize(idle.path): idle};
      cache.onDeleted.add((path) => references.remove(p.normalize(path)));
      final first = cache.clear({CacheCategory.browsing});
      await entered.future;
      expect(() => cache.retain(idle), throwsA(isA<FileSystemException>()));
      final second = cache.clear({CacheCategory.browsing});
      expect(identical(first, second), true);
      finish.complete();
      expect((await first).deletedBytes, 7);
      expect(references, isEmpty);
    },
  );
}
