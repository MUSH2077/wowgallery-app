import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/library_statistics.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/plugins/creator_library.dart';

void main() {
  test(
    'inventory aggregates source references and hosts separately without remote reads',
    () async {
      final root = await Directory.systemTemp.createTemp('inventory-');
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await db.close();
        await root.delete(recursive: true);
      });
      await db.load();
      await db.writeAll({
        'creators': {'items': [], 'settings': {}},
        'library': {
          'schemaVersion': 1,
          'revision': 0,
          'items': [],
          'categories': {},
        },
      });
      final library = LocalFavoriteStore(root, database: db);
      final creators = CreatorLibraryStore(root, database: db);
      final author = await creators.add('One host');
      for (final id in ['a', 'b']) {
        await creators.bind(
          author.id,
          CreatorAccount.fromJson({
            'id': id,
            'instanceId': id,
            'creatorId': 'artist',
          }),
        );
        await library.add(
          SourceWork.fromJson(id, {
            'id': 'same',
            'title': 'Work',
            'assets': [
              {'id': '1'},
              {'id': '2'},
            ],
          }),
          SourceInstance(id: id, pluginId: 'fixture', name: id),
        );
      }
      await library.setStar(const WorkRef('a', 'same'), false);
      final report = await db.libraryStatistics();
      expect(report.totals[LibraryMetric.creators], 1);
      expect(report.totals[LibraryMetric.accounts], 2);
      expect(report.totals[LibraryMetric.works], 2);
      expect(report.totals[LibraryMetric.media], 4);
      expect(report.totals[LibraryMetric.starred], 1);
      expect(report.byInstance['a']![LibraryMetric.works], 1);
      expect(report.byInstance['b']![LibraryMetric.creators], 1);
      final category = await library.createCategory('Synthetic category');
      await library.setCategories(const WorkRef('a', 'same'), {category});
      final distribution = await db.libraryStatistics();
      expect(distribution.categoryWorks[category]!.works, 1);
      final page = await library.page(LibraryListQuery(categories: {category}));
      expect(page.total, distribution.categoryWorks[category]!.works);
      await db.write('history:browse:a', [
        {'id': 'one', 'title': 'One', 'visitedAt': '2026-10-26T10:00:00Z'},
        {'id': 'two', 'title': 'Two', 'visitedAt': '2026-10-25T10:00:00Z'},
      ]);
      await db.write('history:browse:b', [
        {'id': 'private', 'visitedAt': '2026-10-26T10:00:00Z'},
      ]);
      final personal = await db.personalHistory({'a'});
      expect(personal.works, 2);
      expect(personal.dates, {'2026-10-26': 1, '2026-10-25': 1});
      expect(personal.recent.map((row) => row.instance).toSet(), {'a'});
      final midnight = DateTime(2026, 10, 26, 0, 30);
      await db.write('history:browse:a', [
        {'id': 'midnight', 'visitedAt': midnight.toUtc().toIso8601String()},
      ]);
      expect((await db.personalHistory({'a'})).dates, {'2026-10-26': 1});
      await db.write('history:browse:a', [
        {'id': 'midnight', 'visitedAt': midnight.toUtc().toIso8601String()},
        {
          'id': 'noon',
          'visitedAt': DateTime(2026, 10, 26, 12).toUtc().toIso8601String(),
        },
        {'id': 'invalid', 'visitedAt': 'not-a-date'},
      ]);
      final sameDay = await db.personalHistory({'a'});
      expect(sameDay.works, 3);
      expect(sameDay.dates, {'2026-10-26': 2});
      await db.write('history:browse:a', []);
      expect((await db.personalHistory({'a'})).works, 0);
    },
  );
}
