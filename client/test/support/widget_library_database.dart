import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/library_migration.dart';
import 'package:wowgallery/plugins/source_store.dart';

/// Keep the database file across connections, but never reuse a store or its cache.
class WidgetLibraryDatabase {
  WidgetLibraryDatabase(this.directory);

  final Directory directory;
  File get _file => File('${directory.path}/library.sqlite');
  late HostDatabase database;

  Future<void> open(WidgetTester tester, SourceStore sources) async {
    await tester.runAsync(() async {
      database = HostDatabase.open(_file);
      addTearDown(() => tester.runAsync(database.close));
      await migrateHostLibrary(database, directory, sources);
    });
  }

  Future<void> reopen() async {
    await database.close();
    database = HostDatabase.open(_file);
    await database.load();
  }
}
