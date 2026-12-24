import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:drift/native.dart';
import 'package:wowgallery/library/host_database.dart';

void main() {
  test('creator lookup preserves aliases, instance scope and edits', () async {
    final directory = await Directory.systemTemp.createTemp('creator-lookup-');
    addTearDown(() => directory.delete(recursive: true));
    final library = CreatorLibraryStore(directory);
    final account = CreatorAccount.fromJson({
      'id': 'one',
      'instanceId': 'a',
      'creatorId': 'new',
      'previousCreatorIds': ['old'],
    });
    final creator = await library.add('First');
    await library.bind(creator.id, account);
    expect(library.forRef(const CreatorRef('a', 'old'))?.id, creator.id);
    expect(library.forRef(const CreatorRef('b', 'old')), isNull);
    expect(library.owner(account)?.id, creator.id);
    expect(library.owner(account, except: creator.id), isNull);
    expect(library.owner(account.copy({'creatorId': 'edited'})), isNull);
    await library.remove(creator.id);
    expect(library.owner(account), isNull);
    expect(library.forRef(const CreatorRef('a', 'new')), isNull);
  });

  test(
    'only successful new creator writes schedule admission mapping',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'creator-mapping-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final scheduled = <String>[];
      var fail = false;
      final library = CreatorLibraryStore(
        directory,
        onCreatorAdded: (id, _) => scheduled.add(id),
        writeFile: (file, raw) async {
          if (fail) throw const FileSystemException('disk full');
          await file.writeAsString(raw, flush: true);
        },
      );
      final manual = await library.add('Manual');
      final account = CreatorAccount.fromJson({
        'id': 'source-123',
        'instanceId': 'source',
        'creatorId': '123',
      });
      final batch = await library.addAccounts([
        ('Source', account),
        ('Duplicate', account),
      ]);
      expect(scheduled, [manual.id, batch.first.id]);
      await library.load();
      await library.rename(manual.id, 'Renamed');
      await library.setSetting('mapNewCreators', false);
      await library.add('Opted out');
      fail = true;
      await expectLater(
        library.add('Uncommitted'),
        throwsA(isA<FileSystemException>()),
      );
      expect(scheduled, [manual.id, batch.first.id]);
    },
  );

  test(
    'image choices survive reopening the production host database',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'creator-image-db-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.load();
      await db.write('creators', {'items': [], 'settings': {}});
      final store = CreatorLibraryStore(directory, database: db);
      final creator = await store.add('Database creator');
      await store.bind(
        creator.id,
        CreatorAccount.fromJson({
          'id': 'one',
          'instanceId': 'source',
          'creatorId': '1',
        }),
      );
      await store.setImageAccount(creator.id, CreatorImageKind.header, 'one');
      final reopened = CreatorLibraryStore(directory, database: db);
      await reopened.load();
      expect(reopened.find(creator.id)!.headerAccountId, 'one');
      expect(reopened.find(creator.id)!.avatarAccountId, isNull);
      await reopened.undo();
      expect(reopened.find(creator.id)!.headerAccountId, isNull);
      expect(reopened.find(creator.id)!.accounts.single.id, 'one');
    },
  );
  test(
    'image choices follow splits, target merges, account removal and undo',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'creator-image-links-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final creator = await store.add('A');
      for (final id in ['one', 'two', 'three']) {
        await store.bind(
          creator.id,
          CreatorAccount.fromJson({
            'id': id,
            'instanceId': 'source',
            'creatorId': id,
          }),
        );
      }
      await store.setImageAccount(creator.id, CreatorImageKind.avatar, 'two');
      await store.setImageAccount(creator.id, CreatorImageKind.header, 'one');
      final split = await store.split(creator.id, {'two'}, 'B');
      expect(store.find(creator.id)!.avatarAccountId, isNull);
      expect(store.find(creator.id)!.headerAccountId, 'one');
      expect(store.find(split)!.avatarAccountId, 'two');
      expect(store.find(split)!.headerAccountId, isNull);
      await store.merge(creator.id, split);
      expect(store.find(creator.id)!.avatarAccountId, isNull);
      expect(store.find(creator.id)!.headerAccountId, 'one');
      await store.undo();
      expect(store.find(split)!.avatarAccountId, 'two');
      await store.removeAccount(creator.id, 'one');
      expect(store.find(creator.id)!.headerAccountId, isNull);
      expect(
        store.find(creator.id)!.imageAccount(CreatorImageKind.header)!.id,
        'three',
      );
      await store.undo();
      expect(store.find(creator.id)!.headerAccountId, 'one');
    },
  );

  test(
    'failed or stale image saves retain the old choice and resetting one leaves the other',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'creator-image-failure-',
      );
      addTearDown(() => directory.delete(recursive: true));
      var fail = false;
      final store = CreatorLibraryStore(
        directory,
        writeFile: (file, raw) async {
          if (fail) throw const FileSystemException('disk full');
          await file.writeAsString(raw, flush: true);
        },
      );
      final creator = await store.add('A');
      for (final id in ['one', 'two']) {
        await store.bind(
          creator.id,
          CreatorAccount.fromJson({
            'id': id,
            'instanceId': 'source',
            'creatorId': id,
          }),
        );
      }
      await store.setImageAccount(creator.id, CreatorImageKind.avatar, 'two');
      await store.setImageAccount(creator.id, CreatorImageKind.header, 'two');
      fail = true;
      await expectLater(
        store.setImageAccount(creator.id, CreatorImageKind.avatar, 'one'),
        throwsA(isA<FileSystemException>()),
      );
      expect(store.find(creator.id)!.avatarAccountId, 'two');
      fail = false;
      await expectLater(
        store.setImageAccount(
          creator.id,
          CreatorImageKind.avatar,
          'one',
          isCurrent: () => false,
        ),
        throwsFormatException,
      );
      final old = store.find(creator.id)!.accounts.first;
      await store.bind(creator.id, old.copy({'creatorId': 'changed'}));
      await expectLater(
        store.setImageAccount(
          creator.id,
          CreatorImageKind.avatar,
          'one',
          expectedAccount: old,
        ),
        throwsFormatException,
      );
      expect(store.find(creator.id)!.avatarAccountId, 'two');
      await store.setImageAccount(creator.id, CreatorImageKind.avatar, null);
      expect(store.find(creator.id)!.avatarAccountId, isNull);
      expect(store.find(creator.id)!.headerAccountId, 'two');
    },
  );
  test(
    'creator image sources persist independently without changing the primary account',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'creator-images-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final creator = await store.add('Local name');
      for (final id in ['one', 'two']) {
        await store.bind(
          creator.id,
          CreatorAccount.fromJson({
            'id': id,
            'instanceId': 'source.$id',
            'creatorId': '42',
          }),
        );
      }
      await store.update(creator.id, {
        'avatarAccountId': 'two',
        'headerAccountId': 'one',
      });
      final restored = CreatorLibraryStore(directory);
      await restored.load();
      final saved = restored.find(creator.id)!;
      expect(saved.toJson()['avatarAccountId'], 'two');
      expect(saved.toJson()['headerAccountId'], 'one');
      expect(saved.primaryAccount, 'one');
      expect(saved.name, 'Local name');
    },
  );
  test(
    'scoped display fields merge in the write queue without discarding creator undo',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'creator-fields-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final library = CreatorLibraryStore(directory);
      await library.add('A');
      await Future.wait([
        library.setScopedSetting('mixed/all', 'showTitle', false),
        library.setScopedSetting('mixed/all', 'layout', 'grid'),
      ]);
      expect(jsonMap(library.settings['mixed/all']), {
        'showTitle': false,
        'layout': 'grid',
      });
      expect(library.canUndo, true);
      await Future.wait([
        library.setScopedMember('mixed/all', 'accounts', 'A', false, [
          'A',
          'B',
          'C',
        ]),
        library.setScopedMember('mixed/all', 'accounts', 'B', false, [
          'A',
          'B',
          'C',
        ]),
      ]);
      expect(jsonMap(library.settings['mixed/all'])['excludedAccounts'], [
        'A',
        'B',
      ]);
      expect(jsonMap(library.settings['mixed/all'])['accounts'], isNull);
      await library.undo();
      expect(library.items, isEmpty);
      expect(jsonMap(library.settings['mixed/all'])['layout'], 'grid');
      final restored = CreatorLibraryStore(directory);
      await restored.load();
      expect(jsonMap(restored.settings['mixed/all'])['showTitle'], false);
    },
  );
  test(
    'late mapping cannot overwrite edits or bind another author account',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'wow-creators-cas-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final a = await store.add('A'), b = await store.add('B');
      final snapshot = a.toJson();
      await store.rename(a.id, 'manual');
      expect(store.find(a.id)!.manualEdits.first['fields'], contains('name'));
      expect(
        await store.updateIfUnchanged(a.id, jsonEncode(snapshot), {
          'name': 'remote',
        }),
        false,
      );
      expect(store.find(a.id)!.name, 'manual');
      final account = CreatorAccount.fromJson({
        'id': 'account',
        'instanceId': 'source',
        'creatorId': '7',
        'namespace': 'site',
        'accountId': '7',
        'verified': true,
      });
      final current = jsonEncode(store.find(a.id)!.toJson());
      await store.bind(b.id, account);
      expect(
        await store.updateIfUnchanged(a.id, current, {
          'accounts': [account.toJson()],
        }),
        true,
      );
      expect(store.find(a.id)!.accounts.single.status, 'conflict');
      await expectLater(store.bind(a.id, account), throwsFormatException);
      await store.bind(a.id, account, shared: true);
      expect(store.find(a.id)!.accounts.single.shared, true);
      expect(store.find(b.id)!.accounts.single.shared, true);
      final restored = CreatorLibraryStore(directory);
      await restored.load();
      final before = restored.find(b.id)!;
      await restored.updateIfUnchanged(b.id, jsonEncode(before.toJson()), {
        'accounts': before.accounts.map((v) => v.toJson()).toList(),
      });
      expect(restored.find(b.id)!.accounts.single.status, 'ready');
      await restored.removeAccount(a.id, account.id);
      final renamed = account.copy({'url': 'https://twitter.com/new_name'});
      expect(restored.find(a.id)!.acceptsAutoAccount(renamed), false);
      expect(restored.find(a.id)!.manualEdits, isNotEmpty);
      await restored.load();
      expect(restored.find(a.id)!.acceptsAutoAccount(renamed), false);
    },
  );
  test(
    'accounts without public URLs do not replace unrelated bindings',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'wow-creators-empty-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final creator = await store.add('A');
      for (final id in ['1', '2']) {
        await store.bind(
          creator.id,
          CreatorAccount.fromJson({
            'id': id,
            'instanceId': 'server',
            'creatorId': id,
          }),
        );
      }
      expect(store.find(creator.id)!.accounts.length, 2);
      await store.bind(
        creator.id,
        CreatorAccount.fromJson({
          'id': '3',
          'instanceId': 'server',
          'creatorId': '1',
        }),
      );
      expect(store.find(creator.id)!.accounts.length, 2);
      expect(store.find(creator.id)!.primaryAccount, '3');
    },
  );
  test(
    'legacy creator works remains usable without claiming link discovery',
    () {
      final description = SourceDescription.fromJson({
        'operations': ['creator', 'creatorWorks'],
      });
      expect(
        description.creatorIntegration.streams.single.operation,
        'creatorWorks',
      );
      expect(description.creatorIntegration.discoveryOperation, isNull);
    },
  );
  test(
    'host authors and explicit edits survive concurrent saves and restart',
    () async {
      final directory = await Directory.systemTemp.createTemp('wow-creators-');
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final creator = await store.add('作者');
      await Future.wait([
        store.bind(
          creator.id,
          CreatorAccount.fromJson({
            'id': 'one',
            'instanceId': 'pixiv.default',
            'creatorId': '42',
            'namespace': 'pixiv',
            'accountId': '42',
            'name': '作者',
            'url': 'https://www.pixiv.net/users/42',
            'verified': true,
          }),
        ),
        store.rename(creator.id, '手动名称'),
      ]);
      final restored = CreatorLibraryStore(directory);
      await restored.load();
      expect(restored.items.single.name, '手动名称');
      expect(restored.items.single.accounts.single.ref, isA<CreatorRef>());
      expect(restored.items.single.id, creator.id);
      expect(await store.file.readAsString(), isNot(contains('headers')));
    },
  );
  test(
    'failed writes do not mutate authors and recovery can undo a merge after restart',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'wow-creators-failure-',
      );
      addTearDown(() => directory.delete(recursive: true));
      var fail = false;
      final store = CreatorLibraryStore(
        directory,
        writeFile: (file, raw) async {
          if (fail) throw const FileSystemException('disk full');
          await file.writeAsString(raw, flush: true);
        },
      );
      final a = await store.add('A'), b = await store.add('B');
      fail = true;
      await expectLater(
        store.rename(a.id, 'lost'),
        throwsA(isA<FileSystemException>()),
      );
      expect(store.find(a.id)!.name, 'A');
      fail = false;
      await store.merge(a.id, b.id);
      final restored = CreatorLibraryStore(directory);
      await restored.load();
      expect(restored.items.length, 1);
      await restored.undo();
      expect(restored.items.length, 2);
      await restored.file.rename('${restored.file.path}.bak');
      final recovered = CreatorLibraryStore(directory);
      await recovered.load();
      expect(recovered.items.length, 2);
    },
  );
}
