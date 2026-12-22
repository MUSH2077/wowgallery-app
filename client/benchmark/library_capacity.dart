// Explicit benchmark only. The shipping main never imports this library.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/local_favorites.dart';

const capacityMarker = 'WOWGALLERY_LIBRARY_CAPACITY';

/// Deterministic metadata only: no credentials, URLs, media files or real accounts.
Map<String, dynamic> capacityFixture(int works) {
  if (works < 10 || works > 50000 || works.isOdd) {
    throw ArgumentError.value(works, 'works');
  }
  return {
    'creators': {
      'schemaVersion': 1,
      'revision': 0,
      'settings': <String, dynamic>{},
      'items': [
        for (var i = 0; i < (works / 10).ceil(); i++)
          {
            'id': 'creator-$i',
            'name': 'Creator $i',
            'aliases': ['Alias $i'],
            'accounts': [
              {
                'id': 'account-$i',
                'instanceId': i.isEven ? 'capacity.one' : 'capacity.two',
                'creatorId': '$i',
                'name': 'Source creator $i',
              },
            ],
          },
      ],
    },
    'library': {
      'schemaVersion': 1,
      'revision': 0,
      'categories': {for (var i = 0; i < 4; i++) 'bucket-$i': 'Category $i'},
      'items': [
        for (var i = 0; i < works; i++)
          {
            'ref': {
              'instanceId': i.isEven ? 'capacity.one' : 'capacity.two',
              'id': '${i ~/ 2}',
            },
            'title': 'Work ${i.toString().padLeft(6, '0')} group ${i % 20}',
            'creator': 'Creator ${i ~/ 10}',
            'sourceName': i.isEven ? 'Capacity one' : 'Capacity two',
            'pluginId': 'capacity-fixture',
            'savedAt': '2020-01-01T00:00:00.000Z',
            'starred': false,
            'tags': ['tag-${i % 16}', 'group-${i % 20}'],
            'categoryIds': ['bucket-${i % 4}'],
            'snapshot': {
              'id': '${i ~/ 2}',
              'title': 'Work $i',
              'creator': {'id': '${i ~/ 10}', 'name': 'Creator ${i ~/ 10}'},
              'assets': [
                {
                  'id': 'page-0',
                  'mimeType': 'image/jpeg',
                  'width': 1600,
                  'height': 1200,
                },
              ],
            },
          },
      ],
    },
  };
}

/// File-backed production stores in a fresh owned directory, never app data.
/// Timer delay measures event-loop availability, not Flutter/display frames.
Future<Map<String, dynamic>> measureLibraryCapacity({
  required int works,
  required int repeats,
  void Function(Map<String, dynamic>)? checkpoint,
}) async {
  if (repeats < 1 || repeats > 5) throw ArgumentError.value(repeats, 'repeats');
  final directory = await Directory.systemTemp.createTemp(
    'wowgallery-capacity-',
  );
  final file = File('${directory.path}/library.sqlite');
  HostDatabase? database;
  final measurements = <Map<String, dynamic>>[];
  final target = WorkRef('capacity.one', '${works ~/ 4}');
  final counterpart = WorkRef('capacity.two', target.id);
  int? rss() {
    try {
      return ProcessInfo.currentRss;
    } on UnsupportedError {
      return null;
    }
  }

  Future<T> measured<T>(String operation, FutureOr<T> Function() action) async {
    checkpoint?.call({
      'event': 'begin',
      'works': works,
      'operation': operation,
    });
    final clock = Stopwatch()..start();
    var last = clock.elapsedMicroseconds, maximumGap = 0;
    final timer = Timer.periodic(const Duration(milliseconds: 10), (_) {
      final now = clock.elapsedMicroseconds;
      maximumGap = max(maximumGap, now - last);
      last = now;
    });
    final before = rss();
    final watch = Stopwatch();
    try {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      maximumGap = 0;
      last = clock.elapsedMicroseconds;
      watch.start();
      final result = await action();
      watch.stop();
      final after = rss();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final row = <String, dynamic>{
        'operation': operation,
        'elapsedMicros': watch.elapsedMicroseconds,
        'maximumTimerGapMicros': maximumGap,
        'timerPeriodMicros': 10000,
        'rssBeforeBytes': before,
        'rssAfterBytes': after,
      };
      measurements.add(row);
      checkpoint?.call({'event': 'complete', 'works': works, ...row});
      return result;
    } finally {
      timer.cancel();
    }
  }

  Future<Map<String, dynamic>> seed() async {
    final fixture = capacityFixture(works);
    final raw = utf8.encode(jsonEncode(fixture));
    final info = {
      'jsonBytes': raw.length,
      'sha256': sha256.convert(raw).toString(),
    };
    await measured('seed-write-all', () => database!.writeAll(fixture));
    return info;
  }

  try {
    database = HostDatabase.open(file);
    await database.load();
    await measured('event-loop-control', () => Future<void>.value());
    final fixture = await seed();
    final library = LocalFavoriteStore(directory, database: database);
    final creators = CreatorLibraryStore(directory, database: database);
    try {
      for (var i = 0; i < repeats; i++) {
        await measured('library-load', library.load);
        await measured(
          'detached-library-read',
          () => database!.read('library'),
        );
        // The previous round may have moved a work between categories. Query
        // the stored state independently, outside the timed in-memory filter.
        final expectedVisible =
            (await database
                    .customSelect(
                      "SELECT COUNT(*) AS n FROM host_work_categories WHERE category_id = 'bucket-0'",
                    )
                    .getSingle())
                .read<int>('n');
        await measured('list-snapshot-filter-sort', () {
          final visible =
              library.items
                  .where(
                    (item) =>
                        item.title.toLowerCase().contains('work') &&
                        item.categoryIds.contains('bucket-0'),
                  )
                  .toList()
                ..sort((a, b) => a.title.compareTo(b.title));
          if (visible.length != expectedVisible) {
            throw StateError('Filter count');
          }
        });
        await measured('toggle-star', () => library.toggleStar(target));
        await measured(
          'change-categories',
          () => library.setCategories(
            target,
            i.isEven ? {'bucket-1', 'bucket-2'} : {'bucket-0'},
          ),
        );
        await measured('creators-load', creators.load);
        await measured(
          'rename-creator',
          () => creators.rename('creator-0', 'Renamed $i'),
        );
        await measured(
          'bind-creator-account',
          () => creators.bind(
            'creator-0',
            CreatorAccount.fromJson({
              'id': 'binding-$i',
              'instanceId': 'capacity.one',
              'creatorId': '0',
              'name': 'Bound $i',
            }),
          ),
        );
      }
      if (library.items.length != works ||
          library.find(counterpart)!.starred ||
          library.find(target)!.starred != repeats.isOdd) {
        throw StateError('Isolation/count');
      }
      if ((await database.customSelect('PRAGMA foreign_key_check').get())
          .isNotEmpty) {
        throw StateError('Foreign key violation');
      }
      final count = await database
          .customSelect('SELECT COUNT(*) AS n FROM host_works')
          .getSingle();
      if (count.read<int>('n') != works) throw StateError('SQL work count');
      await database.close();
      database = null;
      database = HostDatabase.open(file);
      await measured('database-reopen-load', database.load);
      final restored = LocalFavoriteStore(directory, database: database);
      final restoredCreators = CreatorLibraryStore(
        directory,
        database: database,
      );
      try {
        await measured('restored-library-load', restored.load);
        final expectedCategories = repeats.isOdd
            ? {'bucket-1', 'bucket-2'}
            : {'bucket-0'};
        final actualCategories = restored.find(target)!.categoryIds;
        final otherCategories = restored.find(counterpart)!.categoryIds;
        if (restored.items.length != works ||
            restored.find(counterpart)!.starred ||
            restored.find(target)!.starred != repeats.isOdd ||
            actualCategories.length != expectedCategories.length ||
            !actualCategories.containsAll(expectedCategories) ||
            otherCategories.length != 1 ||
            !otherCategories.contains('bucket-${(2 * (works ~/ 4) + 1) % 4}')) {
          throw StateError('Durability/isolation');
        }
        await measured('restored-creators-load', restoredCreators.load);
        final allCreators = restoredCreators.items;
        // Recreate the expected records only after all timed operations. Compare
        // untouched authors as complete public records, including display fields.
        final expectedCreators = jsonMaps(
          jsonMap(capacityFixture(works)['creators'])['items'],
        );
        if (allCreators.length != (works / 10).ceil() ||
            allCreators.singleWhere((c) => c.id == 'creator-0').name !=
                'Renamed ${repeats - 1}' ||
            allCreators.any((c) {
              final index = int.parse(c.id.substring('creator-'.length));
              return c.accounts.length != 1 ||
                  c.accounts.single.id !=
                      (index == 0
                          ? 'binding-${repeats - 1}'
                          : 'account-$index') ||
                  c.accounts.single.creatorId != '$index' ||
                  c.accounts.single.instanceId !=
                      (index.isEven ? 'capacity.one' : 'capacity.two');
            })) {
          throw StateError('Creator durability/bindings');
        }
        final rebound = restoredCreators.find('creator-0')!;
        if (rebound.primaryAccount != 'binding-${repeats - 1}' ||
            rebound.accounts.single.name != 'Bound ${repeats - 1}') {
          throw StateError('Creator binding replacement');
        }
        for (final creator in allCreators.where((c) => c.id != 'creator-0')) {
          final index = int.parse(creator.id.substring('creator-'.length));
          if (jsonEncode(creator.toJson()) !=
              jsonEncode(
                LibraryCreator.fromJson(expectedCreators[index]).toJson(),
              )) {
            throw StateError('Unrelated creator changed');
          }
        }
      } finally {
        restored.dispose();
        restoredCreators.dispose();
      }
      return {
        'works': works,
        'creators': (works / 10).ceil(),
        'repeats': repeats,
        'fixture': fixture,
        'measurements': measurements,
        'databaseBytes': await file.length(),
        'integrityVerified': true,
        'integrityChecks': [
          'work-count',
          'foreign-keys',
          'reopened-star-and-exact-categories',
          'duplicate-id-source-isolation',
          'reopened-creator-count-and-final-name',
          'reopened-creator-account-bindings',
          'reopened-creator-binding-replacement',
          'reopened-unrelated-creators-unchanged',
        ],
        'reopenWithPriorStoreCachesRetained': true,
        'syntheticMetadataOnly': true,
        'fileBackedBackgroundSqlite': true,
        'fullWidgetOrDisplayTiming': false,
        'forcedGc': false,
      };
    } finally {
      library.dispose();
      creators.dispose();
    }
  } finally {
    await database?.close();
    final actual = await directory.resolveSymbolicLinks();
    final parent = await Directory.systemTemp.resolveSymbolicLinks();
    if (!actual.startsWith('$parent${Platform.pathSeparator}') ||
        !directory.uri.pathSegments
            .where((s) => s.isNotEmpty)
            .last
            .startsWith('wowgallery-capacity-')) {
      throw StateError(
        'Refusing cleanup outside the owned temporary directory',
      );
    }
    await directory.delete(recursive: true);
  }
}
