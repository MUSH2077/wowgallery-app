import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/creator_library.dart';

import '../../benchmark/library_capacity.dart';

void main() {
  late Directory directory;
  late HostDatabase db;
  late CreatorLibraryStore creators;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('creator-changes-');
    db = HostDatabase.open(File('${directory.path}/library.sqlite'));
    await db.load();
    await db.writeAll(capacityFixture(1000));
    creators = CreatorLibraryStore(directory, database: db);
    await creators.load();
    await db.customStatement('CREATE TABLE write_audit (entity TEXT, id TEXT)');
    for (final entity in [
      'host_creators',
      'host_accounts',
      'host_creator_accounts',
    ]) {
      final id = entity == 'host_creator_accounts' ? 'creator_id' : 'id';
      for (final operation in ['INSERT', 'UPDATE', 'DELETE']) {
        final row = operation == 'DELETE' ? 'OLD' : 'NEW';
        await db.customStatement('''
          CREATE TRIGGER audit_${entity}_$operation AFTER $operation ON $entity
          BEGIN INSERT INTO write_audit VALUES ('$entity', $row.$id); END
        ''');
      }
    }
  });

  tearDown(() async {
    creators.dispose();
    await db.close();
    await directory.delete(recursive: true);
  });

  test(
    'failed binding restores account ownership and the queue can retry',
    () async {
      final before = await db.snapshot();
      var notifications = 0;
      creators.addListener(() => notifications++);
      await db.customStatement('''
      CREATE TRIGGER reject_join BEFORE INSERT ON host_creator_accounts
      WHEN NEW.account_id = 'replacement'
      BEGIN SELECT RAISE(ABORT, 'test binding commit failure'); END
    ''');
      final account = CreatorAccount.fromJson({
        'id': 'replacement',
        'instanceId': 'capacity.one',
        'creatorId': '0',
      });
      await expectLater(creators.bind('creator-0', account), throwsA(anything));
      expect(await db.snapshot(), before);
      expect(db.read('creators'), before['creators']);
      expect(creators.find('creator-0')!.accounts.single.id, 'account-0');
      expect(creators.canUndo, false);
      expect(notifications, 0);
      expect(await db.customSelect('SELECT * FROM write_audit').get(), isEmpty);
      await db.customStatement('DROP TRIGGER reject_join');
      await creators.bind('creator-0', account);
      expect(notifications, 1);
      await creators.removeAccount('creator-0', 'replacement');
      expect(
        await db
            .customSelect(
              "SELECT * FROM host_accounts WHERE id = 'replacement'",
            )
            .get(),
        isEmpty,
      );
      await creators.undo();
      expect(creators.find('creator-0')!.accounts.single.id, 'replacement');
      expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
    },
  );

  test(
    'shared binding preserves the last owner representation until the final unlink',
    () async {
      final state = jsonMap(db.read('creators'));
      final items = state['items'] as List;
      final original = jsonMaps(items.first['accounts']).single;
      items[1]['accounts'] = [
        {...original, 'name': 'Peer name', 'status': 'conflict'},
      ];
      await db.write('creators', state);
      final incoming = CreatorAccount.fromJson({
        ...original,
        'name': 'Target name',
      });
      final before = await db.snapshot();
      await expectLater(
        creators.bind('creator-0', incoming),
        throwsFormatException,
      );
      expect(await db.snapshot(), before);
      await creators.bind('creator-0', incoming, shared: true);
      expect(creators.find('creator-0')!.accounts.single.shared, true);
      expect(creators.find('creator-1')!.accounts.single.shared, true);
      expect(creators.find('creator-1')!.accounts.single.status, 'ready');
      final global = await db
          .customSelect(
            "SELECT payload FROM host_accounts WHERE id = 'account-0'",
          )
          .getSingle();
      expect(
        jsonMap(jsonDecode(global.read<String>('payload')))['name'],
        'Peer name',
      );
      await db.customStatement('DELETE FROM write_audit');
      await creators.bind(
        'creator-0',
        incoming.copy({'name': 'Target second edit'}),
        shared: true,
      );
      final writes = await db.customSelect('SELECT * FROM write_audit').get();
      expect(writes.map((r) => r.data).toList(), [
        {'entity': 'host_creators', 'id': 'creator-0'},
      ]);
      await creators.removeAccount('creator-0', 'account-0');
      expect(
        await db
            .customSelect("SELECT * FROM host_accounts WHERE id = 'account-0'")
            .get(),
        hasLength(1),
      );
      await creators.removeAccount('creator-1', 'account-0');
      expect(
        await db
            .customSelect("SELECT * FROM host_accounts WHERE id = 'account-0'")
            .get(),
        isEmpty,
      );
      await creators.undo();
      expect(creators.find('creator-0')!.accounts, isEmpty);
      expect(creators.find('creator-1')!.accounts.single.name, 'Peer name');
    },
  );

  test(
    'sparse account edits preserve unrelated payloads and rejection survives another store',
    () async {
      final state = jsonMap(db.read('creators'));
      final accounts = (state['items'] as List).first['accounts'] as List;
      accounts.first['futureField'] = {'keep': 9};
      accounts.add({
        'id': 'extra',
        'instanceId': 'capacity.two',
        'creatorId': 'extra',
        'name': 'Unchanged',
        'futureField': ['keep'],
      });
      await db.write('creators', state);
      final account = CreatorAccount.fromJson({
        ...jsonMap(accounts.first),
        'name': 'Changed',
      });
      await db.customStatement('DELETE FROM write_audit');
      await creators.bind('creator-0', account);
      final saved = jsonMaps(
        jsonMaps(
          jsonMap((await db.snapshot())['creators'])['items'],
        ).first['accounts'],
      );
      expect(saved.firstWhere((a) => a['id'] == 'account-0')['futureField'], {
        'keep': 9,
      });
      expect(saved.firstWhere((a) => a['id'] == 'extra'), {
        'id': 'extra',
        'instanceId': 'capacity.two',
        'creatorId': 'extra',
        'name': 'Unchanged',
        'futureField': ['keep'],
      });
      final writes = await db.customSelect('SELECT * FROM write_audit').get();
      expect(
        writes
            .where((r) => r.read<String>('entity') == 'host_accounts')
            .map((r) => r.read<String>('id')),
        ['account-0'],
      );
      final second = CreatorLibraryStore(directory, database: db);
      try {
        await second.load();
        await Future.wait([
          creators.rename('creator-0', 'Manual'),
          second.rejectAccount('creator-0', account),
        ]);
        await creators.rename('creator-0', 'Final');
        expect(creators.find('creator-0')!.accounts.single.id, 'extra');
        expect(creators.find('creator-0')!.acceptsAutoAccount(account), false);
        await creators.undo();
        expect(creators.find('creator-0')!.name, 'Manual');
        expect(creators.find('creator-0')!.accounts.single.id, 'extra');
      } finally {
        second.dispose();
      }
    },
  );

  test(
    'shared binding across many authors is atomic and keeps one original undo',
    () async {
      final state = jsonMap(db.read('creators'));
      final items = state['items'] as List;
      for (var i = 0; i < 35; i++) {
        items[i]['accounts'] = [
          {
            'id': 'shared-many',
            'instanceId': 'capacity.one',
            'creatorId': 'shared',
            'name': 'Owner $i',
          },
        ];
      }
      await db.write('creators', state);
      final before = await db.snapshot();
      final account = CreatorAccount.fromJson({
        'id': 'shared-many',
        'instanceId': 'capacity.one',
        'creatorId': 'shared',
        'name': 'Target',
      });
      await db.customStatement('''
      CREATE TRIGGER reject_later_document BEFORE UPDATE ON host_documents
      WHEN NEW.scope = 'creators' AND json_extract(NEW.payload, '\$.items[34].accounts[0].shared') = 1
      BEGIN SELECT RAISE(ABORT, 'test late shared commit failure'); END
    ''');
      await expectLater(
        creators.bind('creator-0', account, shared: true),
        throwsA(anything),
      );
      expect(await db.snapshot(), before);
      expect(db.read('creators'), before['creators']);
      await db.customStatement('DROP TRIGGER reject_later_document');
      await creators.bind('creator-0', account, shared: true);
      expect(
        creators.items.take(35).every((c) => c.accounts.single.shared),
        true,
      );
      await creators.undo();
      expect(
        creators.items.take(35).every((c) => !c.accounts.single.shared),
        true,
      );
      expect(creators.find('creator-34')!.accounts.single.name, 'Owner 34');
      expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      final unchanged = await db.snapshot();
      expect(() => db.writeCreatorChanges({}), throwsArgumentError);
      expect(await db.snapshot(), unchanged);
    },
  );

  test(
    'binding replacement writes only the target author, account and joins',
    () async {
      final other = creators.find('creator-1')!.toJson();
      await creators.bind(
        'creator-0',
        CreatorAccount.fromJson({
          'id': 'replacement',
          'instanceId': 'capacity.one',
          'creatorId': '0',
          'name': 'Bound name',
        }),
      );
      final author = creators.find('creator-0')!;
      expect(author.accounts.single.id, 'replacement');
      expect(author.accounts.single.name, 'Bound name');
      expect(author.primaryAccount, 'replacement');
      expect(creators.find('creator-1')!.toJson(), other);
      final writes = await db.customSelect('SELECT * FROM write_audit').get();
      expect(
        writes
            .where((r) => r.read<String>('entity') == 'host_creators')
            .map((r) => r.read<String>('id')),
        ['creator-0'],
      );
      expect(
        writes
            .where((r) => r.read<String>('entity') == 'host_accounts')
            .map((r) => r.read<String>('id'))
            .toSet(),
        {'account-0', 'replacement'},
      );
      expect(
        writes
            .where((r) => r.read<String>('entity') == 'host_creator_accounts')
            .map((r) => r.read<String>('id')),
        ['creator-0', 'creator-0'],
      );
      await creators.reload();
      expect(creators.find('creator-0')!.accounts.single.id, 'replacement');
      await creators.undo();
      expect(creators.find('creator-0')!.accounts.single.id, 'account-0');
      expect(creators.find('creator-0')!.primaryAccount, isNull);
    },
  );

  test(
    'failed rename retains state and undo, and the write queue recovers',
    () async {
      await creators.rename('creator-0', 'Previous edit');
      final before = await db.snapshot();
      var notifications = 0;
      creators.addListener(() => notifications++);
      await db.customStatement('DELETE FROM write_audit');
      await db.customStatement('''
      CREATE TRIGGER reject_document BEFORE UPDATE ON host_documents
      WHEN NEW.scope = 'creators'
      BEGIN SELECT RAISE(ABORT, 'test author commit failure'); END
    ''');
      await expectLater(
        creators.rename('creator-0', 'Lost edit'),
        throwsA(anything),
      );
      expect(creators.find('creator-0')!.name, 'Previous edit');
      expect(creators.canUndo, true);
      expect(await db.snapshot(), before);
      expect(db.read('creators'), before['creators']);
      expect(notifications, 0);
      expect(await db.customSelect('SELECT * FROM write_audit').get(), isEmpty);
      await db.customStatement('DROP TRIGGER reject_document');
      await creators.rename('creator-0', 'Successful edit');
      expect(notifications, 1);
      await creators.undo();
      expect(creators.find('creator-0')!.name, 'Previous edit');
    },
  );

  test(
    'multiple stores refresh edits and retain undo across settings changes',
    () async {
      final second = CreatorLibraryStore(directory, database: db);
      try {
        await second.load();
        await Future.wait([
          creators.rename('creator-0', 'First edit'),
          second.rename('creator-0', 'Second edit'),
        ]);
        await second.setScopedSetting('mixed/all', 'showTitle', false);
        await creators.undo();
        expect(creators.find('creator-0')!.name, 'First edit');
        expect(jsonMap(creators.settings['mixed/all'])['showTitle'], false);
        await second.rename('creator-1', 'Another author');
        await creators.rename('creator-0', 'Final edit');
        expect(creators.find('creator-1')!.name, 'Another author');
      } finally {
        second.dispose();
      }
    },
  );

  test(
    'rename preserves unknown metadata and identical edits do not replace undo',
    () async {
      final raw = jsonMap(db.read('creators'));
      raw['futureMetadata'] = {'keep': true};
      (raw['items'] as List).first['futureField'] = ['keep', 7];
      await db.write('creators', raw);
      await creators.rename('creator-0', 'Renamed');
      final saved = jsonMap((await db.snapshot())['creators']);
      expect(saved['futureMetadata'], {'keep': true});
      expect(jsonMaps(saved['items']).first['futureField'], ['keep', 7]);
      final before = await db.snapshot();
      await db.customStatement('DELETE FROM write_audit');
      var notifications = 0;
      creators.addListener(() => notifications++);
      await creators.rename('creator-0', 'Renamed');
      await expectLater(
        creators.rename('missing', 'Name'),
        throwsFormatException,
      );
      await expectLater(
        creators.rename('creator-0', '  '),
        throwsFormatException,
      );
      expect(await db.snapshot(), before);
      expect(await db.customSelect('SELECT * FROM write_audit').get(), isEmpty);
      expect(notifications, 0);
    },
  );

  test(
    'rename writes only the target author and retains undo after reopening',
    () async {
      final other = creators.find('creator-1')!.toJson();
      await creators.rename('creator-0', ' Manual name ');
      expect(creators.find('creator-0')!.name, 'Manual name');
      expect(creators.find('creator-0')!.manualName, true);
      expect(creators.find('creator-0')!.manualEdits.first['fields'], ['name']);
      expect(creators.find('creator-1')!.toJson(), other);
      expect(creators.canUndo, true);
      final writes = await db.customSelect('SELECT * FROM write_audit').get();
      // Explicit storage contract: a rename must not rewrite unrelated rows.
      expect(writes.map((r) => r.data).toList(), [
        {'entity': 'host_creators', 'id': 'creator-0'},
      ]);
      final undo = jsonMap(jsonMap((await db.snapshot())['creators'])['undo']);
      expect(jsonMaps(undo['items']).first['name'], 'Creator 0');
      await db.close();
      db = HostDatabase.open(File('${directory.path}/library.sqlite'));
      await db.load();
      final reopened = CreatorLibraryStore(directory, database: db);
      try {
        await reopened.load();
        expect(reopened.find('creator-0')!.name, 'Manual name');
        expect(reopened.canUndo, true);
        await reopened.undo();
        expect(reopened.find('creator-0')!.name, 'Creator 0');
        expect(reopened.find('creator-1')!.toJson(), other);
        expect(reopened.find('creator-0')!.accounts.single.id, 'account-0');
      } finally {
        reopened.dispose();
      }
    },
  );
}
