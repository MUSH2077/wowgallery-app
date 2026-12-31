import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
// ignore: depend_on_referenced_packages
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/manga_detail_cache.dart';

void main() {
  SourceWork sampleBook({
    required String instanceId,
    required String id,
    String title = 'Book',
    int chapterCount = 2,
  }) => SourceWork.fromJson(instanceId, {
    'id': id,
    'type': 'manga',
    'title': title,
    'mediaComplete': false,
    'rating': 'r18',
    'assets': [
      {
        'id': 'cover',
        'kind': 'image',
        'thumbnailResource': {
          'kind': 'http',
          'locator': 'https://secret.invalid/cover.jpg',
          'headers': {'Cookie': 'secret=1'},
        },
      },
    ],
    'extensions': {
      'chapters': [
        for (var i = 1; i <= chapterCount; i++)
          {'id': '$id:ch:$i', 'title': 'Ch $i', 'pageCount': 10 + i},
      ],
    },
  });

  test(
    'upgrades schema v4 database to v5 without losing existing data',
    () async {
      final dir = await Directory.systemTemp.createTemp('manga-cache-mig-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/host.sqlite');

      // Create a minimal v4 database file.
      final v4 = raw_sqlite.sqlite3.open(file.path);
      v4.execute('''
      CREATE TABLE host_documents (scope TEXT PRIMARY KEY, payload TEXT NOT NULL);
      INSERT INTO host_documents VALUES ('keep', '{"ok":true}');
      PRAGMA user_version = 4;
    ''');
      v4.dispose();

      final db = HostDatabase(NativeDatabase(file));
      addTearDown(db.close);
      final doc = await db
          .customSelect(
            "SELECT payload FROM host_documents WHERE scope = 'keep'",
          )
          .getSingle();
      expect(doc.read<String>('payload'), '{"ok":true}');

      final table = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'manga_detail_cache'",
          )
          .getSingleOrNull();
      expect(table, isNotNull);
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), 5);
    },
  );

  test(
    'sanitizes payloads and isolates by instance and account scope',
    () async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final cache = MangaDetailCache(db);

      await cache.write(
        'src.a',
        'acct-1',
        sampleBook(instanceId: 'src.a', id: '1'),
      );
      final raw = await db
          .customSelect('SELECT payload FROM manga_detail_cache')
          .getSingle();
      final text = raw.read<String>('payload');
      expect(text, isNot(contains('secret.invalid')));
      expect(text, isNot(contains('Cookie')));
      expect(jsonDecode(text)['extensions']['chapters'], hasLength(2));

      expect(await cache.read('src.a', 'acct-1', '1'), isNotNull);
      expect(await cache.read('src.a', 'acct-2', '1'), isNull);
      expect(await cache.read('src.b', 'acct-1', '1'), isNull);

      await cache.clearInstance('src.a');
      expect(await cache.read('src.a', 'acct-1', '1'), isNull);
    },
  );

  test('deletes entry on eviction and enforces maxEntries LRU cap', () async {
    final db = HostDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final cache = MangaDetailCache(db);

    for (var i = 0; i < MangaDetailCache.maxEntries + 5; i++) {
      await cache.write(
        'src.a',
        'acct-1',
        sampleBook(instanceId: 'src.a', id: '$i', title: 'B$i'),
        now: DateTime.fromMillisecondsSinceEpoch(1000 + i),
      );
    }
    final count =
        (await db
                .customSelect('SELECT COUNT(*) AS c FROM manga_detail_cache')
                .getSingle())
            .read<int>('c');
    expect(count, MangaDetailCache.maxEntries);
    expect(await cache.read('src.a', 'acct-1', '0'), isNull);
    expect(
      await cache.read('src.a', 'acct-1', '${MangaDetailCache.maxEntries + 4}'),
      isNotNull,
    );

    await db.customUpdate(
      "UPDATE manga_detail_cache SET payload = '{bad-json' WHERE work_id = ?",
      variables: [Variable('${MangaDetailCache.maxEntries + 4}')],
      updates: {},
    );
    expect(
      await cache.read('src.a', 'acct-1', '${MangaDetailCache.maxEntries + 4}'),
      isNull,
    );
  });
}
