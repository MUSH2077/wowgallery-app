import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import '../../benchmark/library_capacity.dart';

void main() {
  late Directory root;
  late Map<String, dynamic> fixture;
  late HostDatabase db;
  late LocalFavoriteStore store;
  var nextCase = 0;
  const first = WorkRef('capacity.one', '0');
  const other = WorkRef('capacity.two', '0');

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('library-root-contract-');
    fixture = capacityFixture(10020);
    final library = fixture['library'] as Map;
    library['futureRoot'] = {
      'text': '保留😀\u0000\\\n"',
      'number': 1234567890123,
    };
    final item = (library['items'] as List).first as Map;
    item['ref'] = {'id': '0', 'instanceId': 'capacity.one'};
    item['futureItem'] = {
      'nested': [null, true, '𝄞\u0000\\"'],
    };
    final seed = HostDatabase.open(File('${root.path}/template.sqlite'));
    try {
      await seed.writeAll(fixture);
    } finally {
      await seed.close();
    }
  });
  tearDownAll(() async {
    final resolved = await root.resolveSymbolicLinks();
    final temp = await Directory.systemTemp.resolveSymbolicLinks();
    if (!p.equals(p.dirname(resolved), temp) ||
        !p.basename(resolved).startsWith('library-root-contract-')) {
      throw StateError('Unowned contract directory');
    }
    await root.delete(recursive: true);
  });
  setUp(() async {
    final file = await File(
      '${root.path}/template.sqlite',
    ).copy('${root.path}/case-${nextCase++}.sqlite');
    db = HostDatabase.open(file);
    await db.load();
    store = LocalFavoriteStore(root, database: db);
    await store.load();
  });
  tearDown(() async {
    store.dispose();
    await db.close();
  });

  test(
    'reopened root retains unknown data and detached targeted writes',
    () async {
      final target = db.readLibraryItem(first)!;
      (target['futureItem'] as Map)['nested'] = ['changed copy'];
      expect(db.readLibraryItem(first)!['futureItem'], {
        'nested': [null, true, '𝄞\u0000\\"'],
      });
      final copy = db.read('library') as Map;
      (copy['futureRoot'] as Map)['text'] = 'changed copy';
      expect(db.read('library'), fixture['library']);
      await store.setStar(first, true);
      expect(store.find(first)!.starred, true);
      expect(store.find(other)!.starred, false);
      await store.setCategories(first, {'bucket-1', 'bucket-2'});
      final committed = (await db.snapshot())['library'] as Map;
      expect(db.read('library'), committed);
      expect(store.find(first)!.categoryIds, {'bucket-1', 'bucket-2'});
      expect(store.find(other)!.categoryIds, {'bucket-1'});
      expect(
        committed['futureRoot'],
        (fixture['library'] as Map)['futureRoot'],
      );
      expect((committed['items'] as List).first['futureItem'], {
        'nested': [null, true, '𝄞\u0000\\"'],
      });
      expect((committed['items'] as List).first['ref'], first.toJson());
      await db.writeAll(fixture);
      await db.load();
      expect(await db.snapshot(), fixture);
      expect(store.find(first)!.starred, false);
    },
  );

  test('failed large-root writes retain cache and allow retry', () async {
    final before = await db.snapshot();
    final generation = db.libraryGeneration;
    await db.customStatement('''
      CREATE TRIGGER reject_document BEFORE UPDATE ON host_documents
      WHEN NEW.scope = 'library'
      BEGIN SELECT RAISE(ABORT, 'test commit failure'); END
    ''');
    await expectLater(store.setStar(first, true), throwsA(anything));
    expect(store.find(first)!.starred, false);
    expect(db.read('library'), before['library']);
    expect(await db.snapshot(), before);
    expect(db.libraryGeneration, generation);
    await db.customStatement('DROP TRIGGER reject_document');
    await store.setStar(first, true);
    final starred = await db.snapshot();
    expect(db.read('library'), starred['library']);
    expect(store.find(first)!.starred, true);

    await db.customStatement('''
      CREATE TRIGGER reject_category BEFORE INSERT ON host_work_categories
      WHEN NEW.category_id = 'bucket-2'
      BEGIN SELECT RAISE(ABORT, 'test membership failure'); END
    ''');
    await expectLater(
      store.setCategories(first, {'bucket-2'}),
      throwsA(anything),
    );
    expect(store.find(first)!.categoryIds, {'bucket-0'});
    expect(db.read('library'), starred['library']);
    expect(await db.snapshot(), starred);
    await db.customStatement('DROP TRIGGER reject_category');
    await store.setCategories(first, {'bucket-2'});
    expect(store.find(first)!.categoryIds, {'bucket-2'});
    expect(db.read('library'), (await db.snapshot())['library']);
    expect(store.find(other)!.starred, false);
    expect(store.find(other)!.categoryIds, {'bucket-1'});
  });

  test(
    'reload invalidates existing cursors without changing complete roots',
    () async {
      final query = LibraryListQuery();
      final page = await store.page(query, limit: 20);
      final generation = db.libraryGeneration;
      await db.load();
      expect(db.libraryGeneration, greaterThan(generation));
      await expectLater(
        store.page(query, after: page.next),
        throwsA(isA<StaleLibraryListCursor>()),
      );
      expect(await db.snapshot(), fixture);
      expect(store.categories, (fixture['library'] as Map)['categories']);
    },
  );

  test(
    'dirty legacy document is authoritative for synchronous target reads',
    () async {
      await db.customStatement(
        "UPDATE host_documents SET payload = json_set(payload, '\$.items[0].title', 'Legacy root title') WHERE scope = 'library'",
      );
      await db.load();
      expect(db.readLibraryItem(first)!['title'], 'Legacy root title');
      expect(
        ((db.read('library') as Map)['items'] as List).first['title'],
        'Legacy root title',
      );
      // Repairing the list projection does not rewrite normalized work payloads.
      await db.libraryPage(LibraryListQuery());
      await db.load();
      expect(db.readLibraryItem(first)!['title'], 'Legacy root title');
      expect(db.read('library'), (await db.snapshot())['library']);
    },
  );

  test('an incomplete clean projection cannot hide a root record', () async {
    await db.customStatement(
      'DELETE FROM host_library_list_v1 WHERE position = 1',
    );
    await db.load();
    expect(db.readLibraryItem(other)!['ref'], other.toJson());
    expect((db.read('library')['items'] as List), hasLength(10020));
    expect(await db.snapshot(), fixture);
  });

  test(
    'opaque legacy items retain their original values in large roots',
    () async {
      for (final opaque in [true, 'legacy opaque record']) {
        final rootValue = db.read('library') as Map<String, dynamic>;
        (rootValue['items'] as List)[10019] = opaque;
        await db.write('library', rootValue);
        await db.load();
        expect(db.read('library'), rootValue);
        expect((await db.snapshot())['library'], rootValue);
        expect(db.readLibraryItem(first)!['ref'], first.toJson());
      }
    },
  );

  test(
    'small legacy roots retain missing items and explicit empty items',
    () async {
      for (final rootValue in [
        {'schemaVersion': 1, 'revision': 8, 'categories': {}, 'future': 'keep'},
        {'schemaVersion': 1, 'revision': 9, 'categories': {}, 'items': []},
      ]) {
        await db.write('library', rootValue);
        await db.load();
        expect(db.read('library'), rootValue);
        expect(db.readLibraryItem(first), isNull);
      }
      expect(db.schemaVersion, 4);
    },
  );
}
