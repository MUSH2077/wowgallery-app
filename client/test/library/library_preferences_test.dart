import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/local_favorites.dart';

import '../../benchmark/library_capacity.dart';

void main() {
  late Directory directory;
  late HostDatabase db;
  late LocalFavoriteStore library;
  const target = WorkRef('capacity.one', '250');
  const other = WorkRef('capacity.two', '250');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('library-preferences-');
    db = HostDatabase.open(File('${directory.path}/library.sqlite'));
    await db.load();
    await db.writeAll(capacityFixture(1000));
    library = LocalFavoriteStore(directory, database: db);
    await library.load();
    await db.customStatement(
      'CREATE TABLE write_audit (entity TEXT, ref TEXT)',
    );
    for (final entity in ['host_works', 'host_media', 'host_work_categories']) {
      final ref = entity == 'host_works' ? 'ref' : 'work_ref';
      for (final operation in ['INSERT', 'UPDATE', 'DELETE']) {
        final row = operation == 'DELETE' ? 'OLD' : 'NEW';
        await db.customStatement('''
          CREATE TRIGGER audit_${entity}_$operation AFTER $operation ON $entity
          BEGIN INSERT INTO write_audit VALUES ('$entity', $row.$ref); END
        ''');
      }
    }
  });

  tearDown(() async {
    library.dispose();
    await db.close();
    await directory.delete(recursive: true);
  });

  test(
    'batch changes are atomic across full references and preserve unselected records',
    () async {
      final untouched = library
          .find(const WorkRef('capacity.one', '251'))!
          .toJson();
      await library.editMany([target, other], action: LibraryBatchAction.star);
      expect(library.find(target)!.starred, isTrue);
      expect(library.find(other)!.starred, isTrue);
      await library.editMany(
        [target, other],
        action: LibraryBatchAction.addCategory,
        categoryId: 'bucket-3',
      );
      expect(library.find(target)!.categoryIds, {'bucket-0', 'bucket-3'});
      expect(library.find(other)!.categoryIds, {'bucket-1', 'bucket-3'});
      final selected = [target, other];
      final unstar = library.editMany(
        selected,
        action: LibraryBatchAction.unstar,
      );
      selected.clear();
      await unstar;
      expect(library.find(target)!.starred, isFalse);
      expect(library.find(other)!.starred, isFalse);
      await library.editMany(
        [target, other],
        action: LibraryBatchAction.removeCategory,
        categoryId: 'bucket-3',
      );
      expect(library.find(target)!.categoryIds, {'bucket-0'});
      expect(library.find(other)!.categoryIds, {'bucket-1'});
      final unchanged = await db.snapshot();
      await expectLater(
        library.editMany([
          target,
          const WorkRef('missing', '0'),
        ], action: LibraryBatchAction.star),
        throwsFormatException,
      );
      expect(await db.snapshot(), unchanged);
      expect(
        library.find(const WorkRef('capacity.one', '251'))!.toJson(),
        untouched,
      );
      final before = await db.snapshot();
      await db.customStatement(
        "CREATE TRIGGER reject_batch BEFORE UPDATE ON host_documents WHEN NEW.scope = 'library' BEGIN SELECT RAISE(ABORT, 'batch failure'); END",
      );
      await expectLater(
        library.editMany([target, other], action: LibraryBatchAction.remove),
        throwsA(anything),
      );
      expect(await db.snapshot(), before);
      expect(library.find(target), isNotNull);
      await db.customStatement('DROP TRIGGER reject_batch');
      await library.editMany([
        target,
        other,
      ], action: LibraryBatchAction.remove);
      expect(library.find(target), isNull);
      expect(library.find(other), isNull);
      expect(
        library.find(const WorkRef('capacity.one', '251'))!.toJson(),
        untouched,
      );
    },
  );
  test(
    'category edits change only target membership and survive reopening',
    () async {
      final before = library.find(target)!.toJson();
      await library.setCategories(target, {'bucket-1', 'bucket-2'});
      expect(library.find(target)!.categoryIds, {'bucket-1', 'bucket-2'});
      expect(library.find(other)!.categoryIds, {'bucket-1'});
      expect(library.find(target)!.toJson(), {
        ...before,
        'categoryIds': ['bucket-1', 'bucket-2'],
      });
      final writes = await db.customSelect('SELECT * FROM write_audit').get();
      expect(
        writes.where((r) => r.read<String>('entity') == 'host_works'),
        hasLength(1),
      );
      expect(
        writes.where((r) => r.read<String>('entity') == 'host_work_categories'),
        hasLength(3),
      );
      expect(
        writes.every((r) => r.read<String>('ref') == library.find(target)!.key),
        true,
      );
      expect(
        writes.any((r) => r.read<String>('entity') == 'host_media'),
        false,
      );
      await db.customStatement('DELETE FROM write_audit');
      await library.setCategory(target, 'bucket-1', false);
      final delta = await db.customSelect('SELECT * FROM write_audit').get();
      expect(
        delta.where((r) => r.read<String>('entity') == 'host_work_categories'),
        hasLength(1),
      );
      await db.close();
      db = HostDatabase.open(File('${directory.path}/library.sqlite'));
      await db.load();
      final restored = LocalFavoriteStore(directory, database: db);
      try {
        await restored.load();
        expect(restored.find(target)!.categoryIds, {'bucket-2'});
        expect(restored.find(other)!.categoryIds, {'bucket-1'});
      } finally {
        restored.dispose();
      }
    },
  );

  test(
    'failed star commit leaves caches and exports unchanged; next write works',
    () async {
      final before = await db.snapshot();
      var notifications = 0;
      library.addListener(() => notifications++);
      await db.customStatement('''
      CREATE TRIGGER reject_document BEFORE UPDATE ON host_documents
      WHEN NEW.scope = 'library'
      BEGIN SELECT RAISE(ABORT, 'test commit failure'); END
    ''');
      await expectLater(library.toggleStar(target), throwsA(anything));
      expect(library.find(target)!.starred, false);
      expect(await db.snapshot(), before);
      expect(db.read('library'), before['library']);
      expect(notifications, 0);
      expect(await db.customSelect('SELECT * FROM write_audit').get(), isEmpty);
      await db.customStatement('DROP TRIGGER reject_document');
      await library.toggleStar(target);
      expect(library.find(target)!.starred, true);
      expect(notifications, 1);
    },
  );

  test(
    'category transaction failure rolls back joins and cached state',
    () async {
      final before = await db.snapshot();
      var notifications = 0;
      library.addListener(() => notifications++);
      await db.customStatement('''
      CREATE TRIGGER reject_category BEFORE INSERT ON host_work_categories
      WHEN NEW.category_id = 'bucket-2'
      BEGIN SELECT RAISE(ABORT, 'test membership failure'); END
    ''');
      await expectLater(
        library.setCategories(target, {'bucket-1', 'bucket-2'}),
        throwsA(anything),
      );
      expect(await db.snapshot(), before);
      expect(db.read('library'), before['library']);
      expect(library.find(target)!.categoryIds, {'bucket-0'});
      expect(notifications, 0);
      expect(await db.customSelect('SELECT * FROM write_audit').get(), isEmpty);
      await db.customStatement('DROP TRIGGER reject_category');
      await library.setCategories(target, {'bucket-1', 'bucket-2'});
      expect(library.find(target)!.categoryIds, {'bucket-1', 'bucket-2'});
      expect(notifications, 1);
    },
  );

  test(
    'queued selections detach input and reject deleted categories without losing other edits',
    () async {
      final second = LocalFavoriteStore(directory, database: db);
      try {
        await second.load();
        final ids = {'bucket-1', 'bucket-2'};
        final setting = library.setCategories(target, ids);
        ids.clear();
        await Future.wait([
          setting,
          second.setCategory(target, 'bucket-3', true),
          library.toggleStar(target),
        ]);
        expect(library.find(target)!.categoryIds, {
          'bucket-1',
          'bucket-2',
          'bucket-3',
        });
        expect(library.find(target)!.starred, true);
        await second.deleteCategory('bucket-2');
        final before = await db.snapshot();
        await expectLater(
          library.setCategory(target, 'bucket-2', true),
          throwsFormatException,
        );
        expect(await db.snapshot(), before);
        await library.setCategory(target, 'bucket-1', false);
        expect(library.find(target)!.categoryIds, {'bucket-3'});
        expect(library.find(target)!.starred, true);
        expect(library.find(other)!.categoryIds, {'bucket-1'});
        await expectLater(
          library.setCategories(const WorkRef('missing', '250'), {'bucket-1'}),
          throwsFormatException,
        );
        await library.setCategories(target, {});
        expect(library.find(target)!.categoryIds, isEmpty);
      } finally {
        second.dispose();
      }
    },
  );

  test(
    'two stores serialize toggles and refresh after a full library change',
    () async {
      final second = LocalFavoriteStore(directory, database: db);
      try {
        await second.load();
        await Future.wait([
          library.toggleStar(target),
          second.toggleStar(target),
          library.setStar(other, true),
        ]);
        await second.reload();
        expect(second.find(target)!.starred, false);
        expect(second.find(other)!.starred, true);
        final category = await second.createCategory('new category');
        await library.toggleStar(target);
        expect(library.categories[category], 'new category');
        expect(library.find(other)!.starred, true);
        expect(jsonMap(db.read('library'))['revision'], 5);
      } finally {
        second.dispose();
      }
    },
  );

  test(
    'legacy ref key order and unknown metadata survive preference changes',
    () async {
      final value = capacityFixture(10)['library'] as Map<String, dynamic>;
      final items = value['items'] as List;
      items.first['ref'] = {'id': '0', 'instanceId': 'capacity.one'};
      items.first['futureMetadata'] = {
        'keep': [1, 'value'],
      };
      await db.write('library', value);
      await library.setStar(const WorkRef('capacity.one', '0'), true);
      await library.setCategories(const WorkRef('capacity.one', '0'), {
        'bucket-3',
      });
      await library.editMany([
        const WorkRef('capacity.one', '0'),
      ], action: LibraryBatchAction.star);
      final snapshot = jsonMap((await db.snapshot())['library']);
      final changed = jsonMaps(snapshot['items']).first;
      expect(changed['futureMetadata'], {
        'keep': [1, 'value'],
      });
      expect(changed['starred'], true);
      expect(changed['categoryIds'], ['bucket-3']);
      expect(changed['ref'], {'id': '0', 'instanceId': 'capacity.one'});
      await library.setStar(const WorkRef('capacity.one', '0'), false);
      expect(library.find(const WorkRef('capacity.one', '0'))!.starred, false);
    },
  );

  test(
    'starring writes only the selected work and survives a database reopen',
    () async {
      final before = library.find(target)!.toJson();
      await library.toggleStar(target);
      expect(library.find(target)!.starred, true);
      expect(library.find(other)!.starred, false);
      expect(library.find(target)!.toJson(), {...before, 'starred': true});
      final writes = await db.customSelect('SELECT * FROM write_audit').get();
      // This is a storage contract: unrelated entity rows must not be rewritten.
      expect(writes.map((r) => r.data).toList(), [
        {'entity': 'host_works', 'ref': library.find(target)!.key},
      ]);
      await db.close();
      db = HostDatabase.open(File('${directory.path}/library.sqlite'));
      await db.load();
      final restored = LocalFavoriteStore(directory, database: db);
      try {
        await restored.load();
        expect(restored.find(target)!.toJson(), {...before, 'starred': true});
        expect(restored.find(other)!.starred, false);
      } finally {
        restored.dispose();
      }
    },
  );
}
