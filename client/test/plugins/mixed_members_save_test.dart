import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/mixed_browse_scheme.dart';

void main() {
  test(
    'default draft applies only explicit edits and rejects changed identities',
    () async {
      final directory = await Directory.systemTemp.createTemp('mixed-draft-');
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final c = await store.add('Artist');
      final one = CreatorAccount.fromJson({
        'id': 'one',
        'instanceId': 'site',
        'creatorId': '1',
      });
      await store.bind(c.id, one);
      await store.setSetting('mixed/all', {
        'excludedAccounts': ['hidden'],
        'unrelated': 'preserve',
        'memberStreams': [
          {
            'creatorId': c.id,
            'accountId': 'hidden',
            'instanceId': 'gone',
            'remoteId': '2',
            'name': 'Hidden',
            'streams': ['old'],
          },
        ],
      });
      final scheme = MixedBrowseScheme(
        id: 'draft',
        name: 'Draft',
        members: [],
        sort: 'oldest',
      );
      await store.saveMixedDefaultDraft(
        scheme,
        authorChanges: {},
        accountChanges: {'one': false},
        streamChanges: {},
        expectedAccounts: [(creatorId: c.id, account: one)],
      );
      final draft = store.settings['mixed/defaultDraft'] as Map;
      expect(draft['excludedAccounts'], ['hidden', 'one']);
      expect(draft['unrelated'], 'preserve');
      expect((draft['memberStreams'] as List).single['accountId'], 'hidden');
      final movedTo = await store.add('Merged artist');
      await store.merge(movedTo.id, c.id);
      await expectLater(
        store.saveMixedDefaultDraft(
          scheme,
          authorChanges: {},
          accountChanges: {'one': true},
          streamChanges: {},
          expectedAccounts: [(creatorId: c.id, account: one)],
        ),
        throwsFormatException,
      );
      expect(
        (store.settings['mixed/defaultDraft'] as Map)['excludedAccounts'],
        ['hidden', 'one'],
      );
    },
  );
  test(
    'selecting one account under a legacy excluded author preserves effective sibling choices',
    () async {
      final directory = await Directory.systemTemp.createTemp('mixed-legacy-');
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final c = await store.add('Artist');
      for (final id in ['one', 'two', 'hidden']) {
        await store.bind(
          c.id,
          CreatorAccount.fromJson({
            'id': id,
            'instanceId': 'site',
            'creatorId': id,
          }),
        );
      }
      final accounts = store.find(c.id)!.accounts;
      await store.setSetting('mixed/all', {
        'excludedAuthors': [c.id],
      });
      await store.setMixedMembers(
        'mixed/all',
        c.id,
        [accounts.first],
        true,
        authorSelected: true,
        eligibleAccounts: accounts.where((a) => a.id != 'hidden').toList(),
      );
      final selection = store.mixedPreferences.selection('mixed/all');
      expect(selection.includesAuthor(c.id), true);
      expect(selection.includesAccount('one'), true);
      expect(selection.includesAccount('two'), false);
      expect(selection.includesAccount('hidden'), true);
      await store.setMixedMembers('mixed/all', c.id, [accounts.first], false);
      expect(
        store.mixedPreferences.selection('mixed/all').includesAuthor(c.id),
        true,
      );
      expect(
        store.mixedPreferences
            .selection('mixed/all')
            .includesAccount('future-account'),
        true,
      );
    },
  );
  test(
    'author batch commits once and preserves hidden choices and future authors',
    () async {
      final directory = await Directory.systemTemp.createTemp('mixed-members-');
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final creator = await store.add('Artist');
      for (final id in ['one', 'two', 'hidden']) {
        await store.bind(
          creator.id,
          CreatorAccount.fromJson({
            'id': id,
            'instanceId': 'site',
            'creatorId': id,
          }),
        );
      }
      await store.setScopedMember('mixed/all', 'accounts', 'hidden', false, []);
      var notifications = 0;
      store.addListener(() => notifications++);
      await store.setMixedMembers(
        'mixed/all',
        creator.id,
        store
            .find(creator.id)!
            .accounts
            .where((a) => a.id != 'hidden')
            .toList(),
        false,
        authorSelected: false,
      );
      expect(notifications, 1);
      final restarted = CreatorLibraryStore(directory);
      await restarted.load();
      expect(
        restarted.mixedPreferences
            .selection('mixed/all')
            .includesAuthor(creator.id),
        false,
      );
      expect(
        restarted.mixedPreferences
            .selection('mixed/all')
            .includesAccount('hidden'),
        false,
      );
      final added = await restarted.add('New artist');
      expect(
        restarted.mixedPreferences
            .selection('mixed/all')
            .includesAuthor(added.id),
        true,
      );
      expect(
        restarted.mixedPreferences
            .selection('mixed/all')
            .includesAccount('new-account'),
        true,
      );
    },
  );
}
