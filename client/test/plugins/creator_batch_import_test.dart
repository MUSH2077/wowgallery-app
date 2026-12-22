import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/creator_library_service.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:drift/native.dart';
import '../features/source_host_test.dart' show fixture;

CreatorImportItem item(
  String id, {
  String instance = 'sample.one',
  String? identity,
}) => CreatorImportItem(CreatorRef(instance, id), {
  'id': id,
  'name': 'Same name',
  'identity': {'namespace': 'fixture', 'id': identity ?? id, 'verified': true},
});

void main() {
  test(
    'blank creator names fall back to the reference and unusable IDs cannot corrupt storage',
    () async {
      final root = Directory.systemTemp.createTempSync('creator-batch-blank-');
      addTearDown(() => root.deleteSync(recursive: true));
      final store = CreatorLibraryStore(root);
      final service = CreatorLibraryService(store, await fixture());
      final result = await service.importCreators([
        CreatorImportItem(const CreatorRef('sample.one', 'blank'), {
          'id': 'blank',
          'name': ' ',
        }),
        CreatorImportItem(const CreatorRef('sample.one', 'lookup'), {
          'id': '   ',
          'name': 'Unknown',
        }),
      ]);
      expect(result.added, 1);
      expect(result.invalid, 1);
      expect(store.items.single.name, 'blank');
      final reopened = CreatorLibraryStore(root);
      await reopened.load();
      expect(reopened.items.single.name, 'blank');
      final single = await service.addFromCreator(
        const CreatorRef('sample.one', 'single'),
        {'id': 'single', 'displayName': ' ', 'name': 'Single creator'},
      );
      expect(store.find(single)!.name, 'Single creator');
    },
  );
  test(
    'invalid candidates are skipped and disk failure leaves the batch and undo unchanged',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'creator-batch-failure-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      var fail = false;
      final store = CreatorLibraryStore(
        root,
        writeFile: (file, value) async {
          if (fail) throw const FileSystemException('Simulated full disk');
          await file.writeAsString(value, flush: true);
        },
      );
      final service = CreatorLibraryService(store, await fixture());
      final first = await service.addFromCreator(
        item('prior').ref,
        item('prior').creator,
      );
      await store.rename(first, 'Keep this name');
      fail = true;
      final result = await service.importCreators([
        item('one'),
        item('two'),
        CreatorImportItem(const CreatorRef('sample.one', ''), {
          'name': 'Unknown',
        }),
        CreatorImportItem(const CreatorRef('sample.one', 'unsafe'), {
          'id': 'unsafe',
          'profileUrl': 'https://example.test/?token=private',
        }),
      ]);
      expect(result.added, 0);
      expect(result.invalid, 2);
      expect(result.failed, 2);
      expect(store.items, hasLength(1));
      expect(store.find(first)!.name, 'Keep this name');
      fail = false;
      await store.undo();
      expect(store.find(first)!.name, 'Same name');
      final retry = await service.importCreators([item('one'), item('two')]);
      expect(retry.added, 2);
    },
  );
  test(
    'concurrent single and batch imports serialize without duplicate creators',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'creator-batch-concurrent-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final store = CreatorLibraryStore(root);
      final service = CreatorLibraryService(store, await fixture());
      await Future.wait<Object>([
        service.importCreators([item('one'), item('two')]),
        service.addFromCreator(
          item('alias', instance: 'sample.two', identity: 'one').ref,
          item('alias', instance: 'sample.two', identity: 'one').creator,
        ),
      ]);
      expect(store.items, hasLength(2));
      expect(
        service.imported(
          item('alias', instance: 'sample.two', identity: 'one').ref,
          item('alias', instance: 'sample.two', identity: 'one').creator,
        ),
        isNotNull,
      );
    },
  );
  test(
    'production database batch commits once and survives reopening with one undo',
    () async {
      final root = Directory.systemTemp.createTempSync('creator-batch-db-');
      addTearDown(() => root.deleteSync(recursive: true));
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      await db.write('creators', {'items': [], 'settings': {}});
      final store = CreatorLibraryStore(root, database: db);
      final service = CreatorLibraryService(store, await fixture());
      await service.importCreators([item('one'), item('two')]);
      final reopened = CreatorLibraryStore(root, database: db);
      await reopened.load();
      expect(reopened.items, hasLength(2));
      await reopened.undo();
      expect(reopened.items, isEmpty);
    },
  );
  test(
    'batch import deduplicates stable identities and is one undoable commit',
    () async {
      final root = Directory.systemTemp.createTempSync('creator-batch-');
      addTearDown(() => root.deleteSync(recursive: true));
      final store = CreatorLibraryStore(root);
      final registry = await fixture();
      final service = CreatorLibraryService(store, registry);
      final prior = await service.addFromCreator(
        item('existing').ref,
        item('existing').creator,
      );
      await store.rename(prior, 'My edited name');
      final reads = registry.calls.length;
      final result = await service.importCreators([
        item('one'),
        item('two'),
        item('other-instance', instance: 'sample.two', identity: 'one'),
        item('existing'),
      ]);
      expect(result.added, 2);
      expect(result.existing, 2);
      expect(result.failed, 0);
      expect(store.items, hasLength(3));
      expect(store.find(prior)!.name, 'My edited name');
      expect(registry.calls.length, reads);
      await store.undo();
      expect(store.items, hasLength(1));
      expect(store.find(prior)!.name, 'My edited name');
      final reopened = CreatorLibraryStore(root);
      await reopened.load();
      expect(reopened.items, hasLength(1));
    },
  );
}
