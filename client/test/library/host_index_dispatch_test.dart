import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/library/host_database.dart';

import '../../benchmark/library_capacity.dart';

class WriteDispatches extends QueryInterceptor {
  int count = 0;
  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    count++;
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    count++;
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    count++;
    return super.runBatched(executor, statements);
  }
}

void main() {
  test('1K work index avoids a separate backend write for every row', () async {
    final directory = await Directory.systemTemp.createTemp(
      'host-index-budget-',
    );
    final dispatches = WriteDispatches();
    final db = HostDatabase(
      NativeDatabase.createInBackground(
        File('${directory.path}/library.sqlite'),
      ).interceptWith(dispatches),
    );
    try {
      await db.load();
      dispatches.count = 0;
      await db.write('library', capacityFixture(1000)['library']);
      final writes = dispatches.count;
      expect((db.read('library') as Map)['items'], hasLength(1000));
      expect(await db.select(db.hostWorks).get(), hasLength(1000));
      expect(await db.select(db.hostMedia).get(), hasLength(1000));
      expect(await db.select(db.hostWorkCategories).get(), hasLength(1000));
      expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      // Broad round-trip budget, independent of the chosen batch size.
      expect(writes, lessThan(125));
    } finally {
      await db.close();
      await directory.delete(recursive: true);
    }
  });
  test(
    'late index failure rolls back flushed rows and all changed scopes',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'host-index-rollback-',
      );
      final file = File('${directory.path}/library.sqlite');
      var db = HostDatabase.open(file);
      final initial = capacityFixture(10);
      try {
        await db.load();
        await db.writeAll(initial);
        final invalid = capacityFixture(1000);
        final items = (invalid['library'] as Map)['items'] as List;
        items.last['categoryIds'] = ['missing-category'];
        await expectLater(
          db.writeAll(invalid),
          throwsA(
            predicate((e) => '$e'.contains('FOREIGN KEY constraint failed')),
          ),
        );
        expect(db.read('library'), initial['library']);
        expect(db.read('creators'), initial['creators']);
        // Recovery must also work on the failed writer, before reopening it.
        await db.writeAll(initial);
        await db.close();
        db = HostDatabase.open(file);
        await db.load();
        expect(db.read('library'), initial['library']);
        expect(db.read('creators'), initial['creators']);
        expect(await db.select(db.hostWorks).get(), hasLength(10));
        expect(await db.select(db.hostMedia).get(), hasLength(10));
        expect(await db.select(db.hostCreators).get(), hasLength(1));
        expect(
          await db.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
        await db.writeAll(capacityFixture(20));
        expect(await db.select(db.hostWorks).get(), hasLength(20));
      } finally {
        await db.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
