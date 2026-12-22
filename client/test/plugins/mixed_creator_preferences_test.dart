import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/mixed_creator_preferences.dart';

SourceCreatorIntegration integration({bool? source, bool? manga}) =>
    SourceDescription.fromJson({
      'operations': ['creatorWorks'],
      'creatorIntegration': {
        if (source != null) 'mixedDefaultEnabled': source,
        'streams': [
          {'id': 'illust', 'operation': 'creatorWorks'},
          {
            'id': 'manga',
            'operation': 'creatorWorks',
            if (manga != null) 'mixedDefaultEnabled': manga,
          },
        ],
      },
    }).creatorIntegration;

void main() {
  test(
    'default migration grows with new creators and durable explicit exclusions',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mixed-selection-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final old = await store.add('old');
      await store.setScopedSetting('mixed/all', 'authors', [old.id]);
      await store.setScopedSetting('mixed/all', 'accounts', ['old-account']);
      await store.setScopedSetting('mixed/individual', 'authors', [old.id]);
      await store.setMixedParticipation('one', entryId: 'manga', value: false);
      await store.migrateDefaultMixedSelection();
      final added = await store.add('new');
      expect(
        store.mixedPreferences.selection('mixed/all').includesAuthor(added.id),
        true,
      );
      expect(
        store.mixedPreferences
            .selection('mixed/all')
            .includesAccount('new-account'),
        true,
      );
      expect(
        store.mixedPreferences
            .selection('mixed/individual')
            .includesAuthor(added.id),
        false,
      );
      await store.setScopedMember(
        'mixed/all',
        'authors',
        old.id,
        false,
        store.items.map((c) => c.id),
      );
      await store.setScopedMember(
        'mixed/all',
        'accounts',
        'excluded-account',
        false,
        [],
      );
      final restarted = CreatorLibraryStore(directory);
      await restarted.load();
      await restarted.migrateDefaultMixedSelection();
      expect(
        restarted.mixedPreferences
            .selection('mixed/all')
            .includesAuthor(old.id),
        false,
      );
      expect(
        restarted.mixedPreferences
            .selection('mixed/all')
            .includesAuthor(added.id),
        true,
      );
      expect(
        restarted.mixedPreferences
            .selection('mixed/all')
            .includesAccount('excluded-account'),
        false,
      );
      expect(
        restarted.mixedPreferences
            .streams('one', integration())
            .map((s) => s.id),
        ['illust'],
      );
      await restarted.setScopedSetting('mixed/all', 'authors', null);
      expect(
        restarted.mixedPreferences
            .selection('mixed/all')
            .includesAuthor(old.id),
        true,
      );
    },
  );

  test(
    'legacy declarations participate while publisher defaults can opt out',
    () {
      final prefs = MixedCreatorPreferences({});
      expect(prefs.streams('one', integration()).map((s) => s.id), [
        'illust',
        'manga',
      ]);
      expect(prefs.streams('one', integration(manga: false)).map((s) => s.id), [
        'illust',
      ]);
      expect(prefs.streams('one', integration(source: false)), isEmpty);
    },
  );
  test(
    'source defaults and author overrides survive restart without affecting other instances',
    () async {
      final directory = await Directory.systemTemp.createTemp('mixed-prefs-');
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final author = await store.add('author');
      await store.setMixedParticipation('one', value: false);
      await store.setMixedParticipation('one', entryId: 'manga', value: false);
      await store.setMixedParticipation(
        'one',
        creatorId: author.id,
        value: true,
      );
      expect(
        store.mixedPreferences
            .streams('one', integration(), creatorId: author.id)
            .map((s) => s.id),
        ['illust'],
      );
      await store.setMixedParticipation(
        'one',
        creatorId: author.id,
        entryId: 'manga',
        value: true,
      );
      final restored = CreatorLibraryStore(directory);
      await restored.load();
      expect(
        restored.mixedPreferences
            .streams('one', integration(), creatorId: author.id)
            .map((s) => s.id),
        ['illust', 'manga'],
      );
      expect(
        restored.mixedPreferences.streams(
          'one',
          integration(),
          creatorId: 'other',
        ),
        isEmpty,
      );
      expect(restored.mixedPreferences.streams('two', integration()).length, 2);
      await restored.setMixedParticipation(
        'one',
        creatorId: author.id,
        reset: true,
      );
      expect(
        restored.mixedPreferences.streams(
          'one',
          integration(),
          creatorId: author.id,
        ),
        isEmpty,
      );
      expect(restored.find(author.id)!.name, 'author');
    },
  );
  test(
    'concurrent entry edits do not overwrite each other and resets retain undo',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mixed-prefs-concurrent-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = CreatorLibraryStore(directory);
      final author = await store.add('before');
      await store.rename(author.id, 'after');
      await Future.wait([
        store.setMixedParticipation('one', entryId: 'illust', value: false),
        store.setMixedParticipation('one', entryId: 'manga', value: false),
      ]);
      expect(store.mixedPreferences.streams('one', integration()), isEmpty);
      await store.setMixedParticipation('one', reset: true);
      expect(store.mixedPreferences.streams('one', integration()).length, 2);
      await store.undo();
      expect(store.find(author.id)!.name, 'before');
    },
  );
}
