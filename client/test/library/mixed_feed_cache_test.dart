import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/mixed_feed_cache.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  test(
    'cache scope survives process restart and changes with credentials',
    () async {
      final slots = <String, String>{};
      SourceSecrets reopen() => SourceSecrets(
        read: (key) async => slots[key],
        write: (key, value) async {
          slots[key] = value;
        },
        delete: (key) async {
          slots.remove(key);
        },
      );
      final first = reopen();
      await first.write('sample.one', 'password', 'owner-one');
      final initial = await first.browsingCacheScope(
        'sample.one',
        ['password'],
        ['instance'],
      );
      final reopened = reopen();
      expect(
        await reopened.browsingCacheScope(
          'sample.one',
          ['password'],
          ['instance'],
        ),
        initial,
      );
      await reopened.write('sample.one', 'password', 'owner-two');
      expect(
        await reopen().browsingCacheScope(
          'sample.one',
          ['password'],
          ['instance'],
        ),
        isNot(initial),
      );
    },
  );

  test(
    'version two upgrade preserves library records and opens an empty feed cache',
    () async {
      final directory = await Directory.systemTemp.createTemp('feed-upgrade-');
      addTearDown(() => directory.delete(recursive: true));
      final path = File('${directory.path}/library.sqlite');
      final original = HostDatabase.open(path);
      await original.write('creators', {
        'items': [
          {'id': 'saved', 'name': 'Kept creator'},
        ],
        'settings': {},
      });
      await original.customStatement('DROP TABLE mixed_feed_pages');
      await original.customStatement('PRAGMA user_version = 2');
      await original.close();
      final migrated = HostDatabase.open(path);
      addTearDown(migrated.close);
      await migrated.load();
      expect(
        ((migrated.read('creators') as Map)['items'] as List).single['id'],
        'saved',
      );
      expect(await MixedFeedCache(migrated).usage(), 0);
    },
  );

  test(
    'mixed feed snapshots survive reopening, scope checks and managed cleanup',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mixed-feed-cache-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = File('${directory.path}/cache.sqlite');
      final db = HostDatabase.open(path);
      final cache = MixedFeedCache(db);
      await cache.write(
        key: 'stream',
        instance: 'instance',
        scope: 'first-account',
        head: true,
        byteBudget: () => 4096,
        current: () => true,
        works: [
          SourceWork.fromJson('instance', {
            'id': 42,
            'type': 'manga',
            'cover': {
              'id': 'jacket',
              'width': 320,
              'height': 480,
              'thumbnailUrl': 'https://example.com/?private',
            },
            'title': 'Cached title',
            'descriptionHtml':
                '<img src="https://example.com/?signature=private">',
            'extensions': {'embedded': 'html with private media'},
            'headers': {'Authorization': 'private'},
            'assets': [
              {
                'id': '0',
                'mimeType': 'image/png',
                'thumbnailUrl': 'https://example.com/?signature=private',
              },
            ],
          }),
        ],
      );
      await db.close();
      final reopened = HostDatabase.open(path);
      addTearDown(reopened.close);
      final restored = MixedFeedCache(reopened);
      expect(await restored.read('stream', 'different-account'), isNull);
      final page = (await restored.read('stream', 'first-account'))!;
      expect(page.headAt, isNotNull);
      expect(page.works.single, {
        'id': '42',
        'type': 'manga',
        'cover': {'id': 'jacket', 'width': 320, 'height': 480},
        'title': 'Cached title',
        'mediaComplete': true,
        'creator': <String, dynamic>{},
        'assets': [
          {'id': '0', 'mimeType': 'image/png'},
        ],
      });
      await reopened.customStatement(
        "INSERT INTO mixed_feed_pages SELECT 'bad', instance_id, "
        "authorization_scope, head_at, updated_at, bytes, '{' FROM mixed_feed_pages WHERE stream_key = 'stream'",
      );
      expect(
        await restored.readBatch({'stream'}, 'different-account'),
        isEmpty,
      );
      final batch = await restored.readBatch({
        'bad',
        'missing',
        'stream',
      }, 'first-account');
      expect(batch.keys, ['stream']);
      expect(batch['stream']!.works, page.works);
      expect(await restored.usage(), greaterThan(0));
      await restored.trim(0);
      expect(await restored.read('stream', 'first-account'), isNull);
      expect(await restored.usage(), 0);
    },
  );
}
