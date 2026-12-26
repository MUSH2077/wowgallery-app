import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/library_migration.dart';
import 'package:wowgallery/plugins/source_downloads.dart';

import '../features/source_host_test.dart' show fixture;
import 'source_download_commit_test.dart' show imageWork;
import 'source_downloads_test.dart' show PausedQueue;

void main() {
  test(
    'SQLite rolls back a multi-page download and its index across reopen',
    () async {
      final registry = await fixture();
      final root = await Directory.systemTemp.createTemp('download-rollback-');
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/library.sqlite');
      var db = HostDatabase.open(file);
      addTearDown(() => db.close());
      await migrateHostLibrary(db, root, registry.store);

      SourceDownloadStore store() =>
          SourceDownloadStore(registry.store.preferences, database: db);
      // Only suppress media dispatch. The real queue and SQLite writer commit
      // the records and replace the download index in the same transaction.
      final queue = PausedQueue(registry, store());
      addTearDown(queue.dispose);
      await queue.enqueue(imageWork('kept'), assetIds: {'page-0'});
      final original = queue.value.single;
      final index = await db.select(db.hostDownloads).get();
      expect(index.single.id, original.id);

      // Fail only after the three new index rows and the document were written.
      await db.customStatement('''
      CREATE TRIGGER reject_batch AFTER UPDATE OF payload ON host_documents
      WHEN NEW.scope = 'downloads' AND
           (SELECT COUNT(*) FROM host_downloads WHERE work_id = 'pending') = 3
      BEGIN SELECT RAISE(ABORT, 'synthetic batch rollback'); END
    ''');
      final work = imageWork('pending');
      await expectLater(
        queue.enqueue(work),
        throwsA(
          predicate<Object>(
            (error) => error.toString().contains('synthetic batch rollback'),
            'the injected SQLite rollback',
          ),
        ),
      );
      expect(queue.value.single.toJson(), original.toJson());
      expect(store().load().single.toJson(), original.toJson());
      expect(await db.select(db.hostDownloads).get(), index);

      await db.close();
      db = HostDatabase.open(file);
      await db.load();
      final restored = PausedQueue(registry, store());
      addTearDown(restored.dispose);
      expect(restored.value.single.toJson(), original.toJson());
      expect(await db.select(db.hostDownloads).get(), index);

      await db.customStatement('DROP TRIGGER reject_batch');
      expect((await restored.enqueue(work)).added, 3);
      final rows = store().load();
      expect(rows.first.toJson(), original.toJson());
      expect(rows.skip(1).map((row) => row.ref.id), [
        'page-0',
        'page-1',
        'page-2',
      ]);
      final indexed = await db.select(db.hostDownloads).get();
      expect(
        indexed.map((row) => row.id),
        unorderedEquals(rows.map((row) => row.id)),
      );
    },
  );
}
