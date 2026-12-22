import 'dart:io';
import 'dart:convert';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/library/host_database.dart';

void main() {
  test('equal sort values have stable nonduplicated keyset pages', () async {
    final directory = await Directory.systemTemp.createTemp('library-ties-');
    final db = HostDatabase.open(File('${directory.path}/library.sqlite'));
    addTearDown(() async {
      await db.close();
      await directory.delete(recursive: true);
    });
    await db.write('library', {
      'schemaVersion': 1,
      'categories': <String, String>{},
      'items': [
        for (var i = 0; i < 135; i++)
          {
            'ref': {'instanceId': i.isEven ? 'one' : 'two', 'id': '$i'},
            'title': 'Same',
            'savedAt': 'Same',
            'snapshot': {},
          },
      ],
    });
    for (final sort in LibraryListSort.values) {
      final query = LibraryListQuery(sort: sort);
      var page = await db.libraryPage(query, limit: 17);
      final seen = <String>[];
      while (true) {
        seen.addAll(page.records.map((v) => '${v['ref']['id']}'));
        if (page.next == null) break;
        page = await db.libraryPage(query, after: page.next, limit: 17);
      }
      expect(seen, [for (var i = 134; i >= 0; i--) '$i']);
    }
  });
  Future<HostDatabase> sample() async {
    final directory = await Directory.systemTemp.createTemp('library-filters-');
    final db = HostDatabase.open(File('${directory.path}/library.sqlite'));
    addTearDown(() async {
      await db.close();
      await directory.delete(recursive: true);
    });
    await db.write('library', {
      'schemaVersion': 1,
      'revision': 0,
      'categories': {'red': 'Red', 'blue': 'Blue'},
      'items': [
        {
          'ref': {'instanceId': 'one', 'id': '1'},
          'title': 'First',
          'sourceName': 'One',
          'creator': 'Name',
          'snapshot': {
            'creator': {'id': 'handle'},
          },
          'starred': true,
          'categoryIds': ['red'],
          'savedAt': '2021',
        },
        {
          'ref': {'instanceId': 'two', 'id': '1'},
          'title': 'Second',
          'sourceName': 'Two',
          'creator': 'Name2',
          'snapshot': {
            'creator': {'id': 'handle'},
          },
          'starred': false,
          'categoryIds': ['blue'],
          'savedAt': '2022',
        },
        {
          'ref': {'instanceId': 'one', 'id': '2'},
          'title': 'Third',
          'sourceName': 'One',
          'snapshot': {},
          'categoryIds': <String>[],
          'savedAt': '2023',
        },
      ],
    });
    return db;
  }

  Future<List<String>> ids(HostDatabase db, LibraryListQuery q) async =>
      (await db.libraryPage(q)).records
          .map((v) => '${v['ref']['instanceId']}:${v['ref']['id']}')
          .toList();

  test(
    'composed selections retain instance, OR categories and legacy defaults',
    () async {
      final db = await sample();
      expect(
        await ids(db, LibraryListQuery(starred: LibraryStarFilter.include)),
        ['one:2', 'one:1'],
      );
      expect(
        await ids(db, LibraryListQuery(starred: LibraryStarFilter.exclude)),
        ['two:1'],
      );
      expect(
        await ids(db, LibraryListQuery(instanceId: 'one', sourceId: 'two')),
        isEmpty,
      );
      expect(await ids(db, LibraryListQuery(sourceId: 'removed')), [
        'one:2',
        'two:1',
        'one:1',
      ]);
      expect(await ids(db, LibraryListQuery(categories: {'red', 'blue'})), [
        'two:1',
        'one:1',
      ]);
      expect(await ids(db, LibraryListQuery(categories: {'', 'red'})), [
        'one:2',
        'one:1',
      ]);
      expect(await ids(db, LibraryListQuery(categories: {'removed'})), [
        'one:2',
        'two:1',
        'one:1',
      ]);
      expect(await ids(db, LibraryListQuery(author: 'one:handle')), ['one:1']);
      final options = await db.libraryListOptions();
      expect(options.sources.keys, ['one', 'two']);
      expect(options.authors, {
        'two:handle': 'Name2 · Two',
        'one:handle': 'Name · One',
      });
    },
  );
  test(
    'committed preferences invalidate cursors without crossing instances',
    () async {
      final db = await sample();
      final q = LibraryListQuery();
      final first = await db.libraryPage(q, limit: 1);
      await db.writeLibraryPreferences(
        const WorkRef('one', '1'),
        starred: false,
        categoryIds: {'blue'},
      );
      await expectLater(
        db.libraryPage(q, after: first.next),
        throwsA(isA<StaleLibraryListCursor>()),
      );
      expect(
        await ids(db, LibraryListQuery(starred: LibraryStarFilter.include)),
        ['one:2'],
      );
      expect(await ids(db, LibraryListQuery(categories: {'blue'})), [
        'two:1',
        'one:1',
      ]);
      await expectLater(
        db.libraryPage(
          LibraryListQuery(text: 'x'),
          after: (await db.libraryPage(q, limit: 1)).next,
        ),
        throwsA(isA<StaleLibraryListCursor>()),
      );
    },
  );
  test(
    'failed document commit rolls back both indexed and projected preferences',
    () async {
      final db = await sample();
      await db.customStatement(
        "CREATE TRIGGER fail_list_commit BEFORE UPDATE ON host_documents WHEN NEW.scope = 'library' BEGIN SELECT RAISE(ABORT, 'fixture full disk'); END",
      );
      final first = await db.libraryPage(LibraryListQuery(), limit: 1);
      await expectLater(
        db.writeLibraryPreferences(const WorkRef('one', '1'), starred: false),
        throwsA(isA<Exception>()),
      );
      expect(
        await ids(db, LibraryListQuery(starred: LibraryStarFilter.include)),
        ['one:2', 'one:1'],
      );
      expect(
        (await db.libraryPage(LibraryListQuery(), after: first.next)).records,
        hasLength(2),
      );
    },
  );
  test(
    'legacy writes dirty the projection and are rebuilt after cache reload',
    () async {
      final db = await sample();
      final value = await db.snapshot();
      final library = jsonMap(value['library']);
      final works = jsonMaps(library['items']);
      works.first['starred'] = false;
      library['items'] = works;
      // Simulate an older host, which updates original tables and documents only.
      await db.customStatement(
        "UPDATE host_works SET starred = 0, payload = json_set(payload, '\$.starred', json('false')) WHERE instance_id = 'one' AND work_id = '1'",
      );
      await db.customStatement(
        "UPDATE host_documents SET payload = ? WHERE scope = 'library'",
        [jsonEncode(library)],
      );
      await db.load();
      expect(
        await ids(db, LibraryListQuery(starred: LibraryStarFilter.include)),
        ['one:2'],
      );
      expect(db.schemaVersion, 4);
    },
  );
  test(
    'paged title order preserves UTF16 order and literal Unicode search',
    () async {
      final directory = await Directory.systemTemp.createTemp('library-page-');
      final database = HostDatabase.open(
        File('${directory.path}/library.sqlite'),
      );
      addTearDown(() async {
        await database.close();
        await directory.delete(recursive: true);
      });
      final titles = ['A', 'a', '\u{10000}', '\uE000', 'Ärger', 'APPLE_%'];
      await database.write('library', {
        'schemaVersion': 1,
        'categories': <String, String>{},
        'items': [
          for (var i = 0; i < titles.length; i++)
            {
              'ref': {'instanceId': 'one', 'id': '$i'},
              'title': titles[i],
              'creator': '',
              'tags': <String>[],
              'savedAt': '2020-01-01',
              'snapshot': <String, dynamic>{},
            },
        ],
      });
      final query = LibraryListQuery(sort: LibraryListSort.title);
      var page = await database.libraryPage(query, limit: 2);
      expect(page.total, 6);
      final ids = <String>[];
      while (true) {
        ids.addAll(page.records.map((v) => '${v['ref']['id']}'));
        if (page.next == null) break;
        page = await database.libraryPage(query, after: page.next, limit: 2);
      }
      expect(ids, ['0', '5', '1', '4', '2', '3']);
      final unicode = await database.libraryPage(
        LibraryListQuery(text: 'ärger'),
      );
      expect(unicode.records.single['ref']['id'], '4');
      final literal = await database.libraryPage(LibraryListQuery(text: '_%'));
      expect(literal.records.single['ref']['id'], '5');
    },
  );
}
