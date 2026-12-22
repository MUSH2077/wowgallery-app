import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/library_migration.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/source_store.dart';

class FullStorageDatabase extends HostDatabase {
  FullStorageDatabase() : super(NativeDatabase.memory());
  bool failCommit = true;
  @override
  Future<void> writeAll(
    Map<String, dynamic> changes, {
    void Function()? beforeCommit,
  }) => failCommit
      ? Future.error(
          const FileSystemException(
            'No space left on device',
            'gallery.sqlite',
            OSError('Storage full', 28),
          ),
        )
      : super.writeAll(changes, beforeCommit: beforeCommit);
}

void main() {
  late Directory root;
  late SourceStore sources;
  late SharedPreferences preferences;
  const source = SourceInstance(
    id: 'fixture.default',
    pluginId: 'fixture',
    name: 'fixture',
  );
  setUp(() async {
    root = await Directory.systemTemp.createTemp('migration-failure-');
    SharedPreferences.setMockInitialValues({
      SourceStore.instancesKey: jsonEncode([source.toJson()]),
    });
    preferences = await SharedPreferences.getInstance();
    sources = SourceStore(
      preferences,
      SourceSecrets(
        read: (_) async => null,
        write: (_, _) async => fail('Migration cannot write credentials'),
        delete: (_) async => fail('Migration cannot delete credentials'),
      ),
    );
  });
  tearDown(() => root.delete(recursive: true));
  Future<CreatorLibraryStore> author() async {
    final store = CreatorLibraryStore(
      Directory('${root.path}/creator-library'),
    );
    await store.add('原作者');
    return store;
  }

  HostDatabase database() {
    final db = HostDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    return db;
  }

  test(
    'corrupt JSON without a backup cannot commit an empty replacement',
    () async {
      final legacy = await author();
      final backup = File('${legacy.file.path}.bak');
      if (await backup.exists()) await backup.delete();
      await legacy.file.writeAsString('{broken');
      final db = database();
      await expectLater(
        migrateHostLibrary(db, root, sources),
        throwsA(anything),
      );
      expect(await legacy.file.readAsString(), '{broken');
      expect(await db.snapshot(), isEmpty);
      expect(sources.instances.single.id, source.id);
      expect(db.read('migration'), isNull);
    },
  );

  test('corrupt primary recovers the last committed creator backup', () async {
    final legacy = await author();
    await legacy.rename(legacy.items.single.id, '新名称');
    final backup = jsonDecode(
      await File('${legacy.file.path}.bak').readAsString(),
    );
    await legacy.file.writeAsString('{broken');
    final db = database();
    await migrateHostLibrary(db, root, sources);
    expect(db.read('creators'), backup);
    expect(db.read('migration'), isNotNull);
  });

  test(
    'storage failure retains recovery input and retry reads current legacy data',
    () async {
      final legacy = await author();
      final id = legacy.items.single.id;
      final original = await legacy.file.readAsString();
      final db = FullStorageDatabase();
      addTearDown(db.close);
      await expectLater(
        migrateHostLibrary(db, root, sources),
        throwsA(isA<FileSystemException>()),
      );
      expect(await db.snapshot(), isEmpty);
      expect(await legacy.file.readAsString(), original);
      expect(
        await File('${root.path}/host-library/migration-v1.json').exists(),
        isTrue,
      );
      await legacy.rename(id, '恢复前的新名称');
      db.failCommit = false;
      await migrateHostLibrary(db, root, sources);
      expect(jsonMap(db.read('creators'))['items'].single['name'], '恢复前的新名称');
      expect(jsonMap(db.read('creators'))['items'].single['id'], id);
      expect(db.read('migration'), isNotNull);
    },
  );

  test(
    'late SQLite constraint failure rolls back every migrated domain',
    () async {
      final legacy = await author();
      final original = await legacy.file.readAsString();
      final key = 'wowgallery_gallery_local_v1:${source.id}';
      await preferences.setString(
        key,
        jsonEncode({
          'history': [
            {'id': 'same'},
            {'id': 'same'},
          ],
        }),
      );
      final db = database();
      await expectLater(
        migrateHostLibrary(db, root, sources),
        throwsA(anything),
      );
      expect(await db.snapshot(), isEmpty);
      expect(await db.select(db.hostCreators).get(), isEmpty);
      expect(db.read('migration'), isNull);
      expect(await legacy.file.readAsString(), original);
      await preferences.setString(
        key,
        jsonEncode({
          'history': [
            {'id': 'same'},
          ],
        }),
      );
      await migrateHostLibrary(db, root, sources);
      expect(
        (await db.select(db.hostCreators).get()).single.id,
        legacy.items.single.id,
      );
      expect(db.read('history:browse:${source.id}'), hasLength(1));
      expect(db.read('migration'), isNotNull);
    },
  );
}
