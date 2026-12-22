import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/library/host_database.dart';
import '../../benchmark/library_capacity.dart';

class PageSelects extends QueryInterceptor {
  final rows = <(String, List<Object?>)>[];
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (statement.startsWith('SELECT w.payload')) {
      rows.add((statement, [...args]));
    }
    return super.runSelect(executor, statement, args);
  }
}

void main() {
  test(
    'continuation pages seek the ordered index without a temporary sort',
    () async {
      final dir = await Directory.systemTemp.createTemp('projection-plan-');
      final audit = PageSelects();
      final db = HostDatabase(
        NativeDatabase.createInBackground(
          File('${dir.path}/library.sqlite'),
        ).interceptWith(audit),
      );
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      await db.writeAll(capacityFixture(1000));
      for (final sort in LibraryListSort.values) {
        final query = LibraryListQuery(sort: sort);
        final first = await db.libraryPage(query);
        audit.rows.clear();
        final second = await db.libraryPage(query, after: first.next);
        expect(second.records, hasLength(60));
        final (sql, arguments) = audit.rows.single;
        audit.rows.clear();
        final plan = await db
            .customSelect(
              'EXPLAIN QUERY PLAN $sql',
              variables: [for (final arg in arguments) Variable(arg!)],
            )
            .get();
        final details = plan.map((row) => row.read<String>('detail')).toList();
        expect(
          details.any((detail) => detail.startsWith('SEARCH p ')),
          true,
          reason: '$sort: $details',
        );
        expect(
          details.any((detail) => detail.contains('TEMP B-TREE')),
          false,
          reason: '$sort: $details',
        );
      }
    },
  );
}
