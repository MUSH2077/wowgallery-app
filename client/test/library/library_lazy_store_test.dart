import 'dart:io';
import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import '../../benchmark/library_capacity.dart';

class ObservedLibraryDatabase extends HostDatabase {
  ObservedLibraryDatabase(File file)
    : super(NativeDatabase.createInBackground(file));
  bool allowWholeRead = false;
  int wholeReads = 0;
  @override
  dynamic read(String scope) {
    if (scope == 'library') {
      wholeReads++;
      if (!allowWholeRead) {
        throw StateError('A page must not copy the full library');
      }
    }
    return super.read(scope);
  }
}

void main() {
  test(
    'same revision file replacement invalidates the old page cursor',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'library-file-epoch-',
      );
      final store = LocalFavoriteStore(directory);
      addTearDown(() async {
        store.dispose();
        await directory.delete(recursive: true);
      });
      await store.file.writeAsString(
        jsonEncode(capacityFixture(40)['library']),
      );
      await store.load();
      final query = LibraryListQuery();
      final first = await store.page(query, limit: 10);
      await store.file.writeAsString(
        jsonEncode(capacityFixture(20)['library']),
      );
      await store.reload();
      await expectLater(
        store.page(query, after: first.next),
        throwsA(isA<StaleLibraryListCursor>()),
      );
      expect((await store.page(query)).total, 20);
    },
  );
  test('file and SQLite selections expose the same paged records', () async {
    final directory = await Directory.systemTemp.createTemp(
      'library-adapters-',
    );
    final db = HostDatabase.open(File('${directory.path}/library.sqlite'));
    final sql = LocalFavoriteStore(directory, database: db);
    final files = LocalFavoriteStore(Directory('${directory.path}/files'));
    addTearDown(() async {
      sql.dispose();
      files.dispose();
      await db.close();
      await directory.delete(recursive: true);
    });
    final fixture = capacityFixture(100);
    await db.writeAll(fixture);
    await files.directory.create();
    await files.file.writeAsString(jsonEncode(fixture['library']));
    await sql.load();
    await files.load();
    for (final query in [
      LibraryListQuery(),
      LibraryListQuery(sort: LibraryListSort.oldest),
      LibraryListQuery(sort: LibraryListSort.title),
      LibraryListQuery(text: 'group 7'),
      LibraryListQuery(
        instanceId: 'capacity.one',
        starred: LibraryStarFilter.include,
      ),
      LibraryListQuery(sourceId: 'removed', categories: {'bucket-0', ''}),
    ]) {
      var a = await sql.page(query, limit: 13),
          b = await files.page(query, limit: 13);
      while (true) {
        expect(a.total, b.total);
        expect(
          a.items.map((v) => v.toJson()).toList(),
          b.items.map((v) => v.toJson()).toList(),
        );
        expect(a.next == null, b.next == null);
        if (a.next == null) break;
        a = await sql.page(query, after: a.next, limit: 13);
        b = await files.page(query, after: b.next, limit: 13);
      }
    }
  });
  test(
    'another store commits and restores refresh targeted reads and listeners',
    () async {
      final directory = await Directory.systemTemp.createTemp('library-live-');
      final db = HostDatabase.open(File('${directory.path}/library.sqlite'));
      final first = LocalFavoriteStore(directory, database: db);
      final second = LocalFavoriteStore(directory, database: db);
      addTearDown(() async {
        first.dispose();
        second.dispose();
        await db.close();
        await directory.delete(recursive: true);
      });
      final fixture = capacityFixture(40);
      await db.writeAll(fixture);
      await first.load();
      await second.load();
      await Future<void>.delayed(Duration.zero);
      var changes = 0;
      first.addListener(() => changes++);
      const ref = WorkRef('capacity.one', '1');
      final before = first.find(ref)!;
      await second.setStar(ref, !before.starred);
      await Future<void>.delayed(Duration.zero);
      expect(first.find(ref)!.starred, !before.starred);
      expect(changes, greaterThan(0));
      await db.writeAll(fixture);
      await Future<void>.delayed(Duration.zero);
      expect(first.find(ref)!.starred, before.starred);
      expect((await first.page(LibraryListQuery())).total, 40);
    },
  );
  test('loading, target reads and pages avoid a whole library copy', () async {
    final directory = await Directory.systemTemp.createTemp('library-lazy-');
    final db = ObservedLibraryDatabase(
      File('${directory.path}/library.sqlite'),
    );
    final store = LocalFavoriteStore(directory, database: db);
    addTearDown(() async {
      store.dispose();
      await db.close();
      await directory.delete(recursive: true);
    });
    await db.writeAll(capacityFixture(1000));
    await store.load();
    final first = await store.page(LibraryListQuery(), limit: 60);
    expect(first.total, 1000);
    expect(first.items, hasLength(60));
    const ref = WorkRef('capacity.one', '250');
    const other = WorkRef('capacity.two', '250');
    final initial = store.find(ref)!;
    final otherInitial = store.find(other)!.toJson();
    await store.setStar(ref, !initial.starred);
    expect(store.find(ref)!.starred, !initial.starred);
    expect(store.find(other)!.toJson(), otherInitial);
    await expectLater(
      store.page(LibraryListQuery(), after: first.next),
      throwsA(isA<StaleLibraryListCursor>()),
    );
    final options = await store.listOptions();
    expect(options.sources, hasLength(2));
    expect(options.categories, hasLength(4));
    expect(db.wholeReads, 0);
    db.allowWholeRead = true;
    expect(store.items, hasLength(1000));
    expect(db.wholeReads, 1);
  });
}
