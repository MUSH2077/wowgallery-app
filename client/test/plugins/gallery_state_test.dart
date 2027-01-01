import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  late SourceStore store;
  late GalleryState gallery;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    for (final id in ['one', 'two']) {
      await store.save(
        SourceInstance(
          id: id,
          pluginId: 'fixture',
          name: id,
          config: const {'detailQuality': 'original'},
          navigation: const {'gridDensity': 'comfortable'},
        ),
      );
    }
    gallery = GalleryState(store);
  });
  test(
    'recording a visit refreshes history and seen but not grid projection',
    () async {
      var visits = 0, badges = 0, grids = 0;
      gallery.addListener(() => visits++);
      gallery.seen.addListener(() => badges++);
      gallery.presentation.addListener(() => grids++);
      await gallery.record(SourceWork.fromJson('one', {'id': 'w'}));
      expect((visits, badges, grids), (1, 1, 0));
      await gallery.block('one', 'work', 'w');
      expect(grids, 1);
      gallery.patch(const WorkRef('one', 'w'), {'title': 'new'});
      expect(grids, 2);
    },
  );

  test(
    'history can prepare a single verified video part without retaining URLs',
    () async {
      Future<String?> revisit(
        List<String> ids, {
        bool complete = true,
        String? hint,
      }) async {
        final work = SourceWork.fromJson('one', {
          'id': 'movie',
          'type': 'video',
          'pageCount': ids.length,
          'mediaComplete': complete,
          'assets': [
            for (final id in ids)
              {
                'id': id,
                'kind': 'http',
                'mediaKind': 'video',
                'formatCatalog': true,
                'pageUrl': 'https://example.org/private',
              },
          ],
          if (hint != null) 'initialPlaybackAssetId': hint,
          'playbackSequence': {'assetIds': ids, 'autoAdvance': true},
        });
        await gallery.record(work);
        final row = jsonMaps(gallery.local('one')['history']).single;
        expect(row.toString(), isNot(contains('example.org')));
        expect(row, isNot(contains('playbackSequence')));
        return SourceWork.fromJson('one', row).initialPlaybackAssetId;
      }

      expect(await revisit(['123']), '123');
      expect(await revisit(['123', '456']), isNull);
      expect(await revisit(['123'], complete: false), isNull);
      expect(await revisit(['123'], hint: '456'), isNull);
      expect(await revisit(['123'], hint: '123'), '123');
      expect(await revisit(['bad?code']), isNull);
    },
  );

  test(
    'saving the active page twice does not re-notify every source',
    () async {
      var saves = 0;
      store.addListener(() => saves++);
      Future<void> save(String key, num offset) =>
          gallery.savePage('one', key, {
            'offset': offset,
            'filters': {
              'tags': ['a'],
            },
          }, withSection: (current) => {...current, 'destination': key});
      await save('top', 0);
      await save('top', 0);
      expect(saves, 1);
      await save('top', 43);
      await save('latest', 0);
      await save('top', 43);
      expect(saves, 4);
      expect(gallery.page('one', 'top')['offset'], 43);
      expect((store.find('one').navigation['pages'] as Map).keys, [
        'latest',
        'top',
      ]);
    },
  );

  test(
    'single marks identify their work only during the commit notification',
    () async {
      const work = WorkRef('one', 'marked');
      final updates = <WorkRef?>[];
      gallery.seen.addListener(() => updates.add(gallery.seen.changedRef));
      await gallery.seen.mark(work, true);
      expect(gallery.seen.changedRef, isNull);
      await gallery.seen.mark(work, false, current: () => false);
      await gallery.seen.clear('one');
      expect(updates, [work, null]);
    },
  );

  test(
    'display reuses an untouched snapshot but never writes a patch into it',
    () {
      final work = SourceWork.fromJson('one', {'id': 'w', 'title': 'original'});
      expect(gallery.forDisplay(work), same(work));
      gallery.patch(work.ref, {'title': 'patched'});
      expect(gallery.forDisplay(work).title, 'patched');
      expect(work.title, 'original');
      expect(
        gallery.forDisplay(SourceWork.fromJson('two', work.data)).title,
        'original',
      );
    },
  );

  test(
    'display migration is read-only and writes are merged per instance',
    () async {
      expect(gallery.display('one')['detailQuality'], 'original');
      expect(gallery.display('one')['densityPortrait'], 'comfortable');
      expect(store.find('one').navigation.containsKey('gallery'), false);
      await Future.wait([
        gallery.setDisplay('one', 'layout', 'list'),
        gallery.setDisplay('one', 'showTitle', false),
      ]);
      gallery.displayOverrides('one').clear();
      expect(gallery.display('one'), containsPair('layout', 'list'));
      expect(gallery.display('one'), containsPair('showTitle', false));
      expect(gallery.display('two')['layout'], 'masonry');
    },
  );
  test(
    'page and section share a single save without dropping settings',
    () async {
      var notifications = 0;
      store.addListener(() => notifications++);
      await gallery.savePage('one', 'popular', {
        'offset': 730,
      }, withSection: (nav) => {...nav, 'destination': 'popular'});
      expect(notifications, 1);
      expect(gallery.page('one', 'popular'), {'offset': 730});
      expect(store.find('one').navigation['destination'], 'popular');
      expect(store.find('one').navigation['gridDensity'], 'comfortable');
    },
  );

  test(
    'projection responds to restored rules and instance-specific patches',
    () async {
      final work = SourceWork.fromJson('one', {'id': 'same'});
      final key = gallery.workVisibilityKey('one');
      expect(gallery.hidden(work), isFalse);
      await store.preferences.setString(
        'wowgallery_gallery_local_v1:one',
        '{"blocked":[{"kind":"work","value":"same"}]}',
      );
      expect(gallery.workVisibilityKey('one'), isNot(key));
      expect(gallery.hidden(work), isTrue);
      final filtered = gallery.workVisibilityKey('one');
      gallery.patch(work.ref, {'title': 'new'});
      expect(gallery.workVisibilityKey('one'), isNot(filtered));
      expect(gallery.present(work).title, 'new');
      expect(
        gallery.present(SourceWork.fromJson('two', work.data)).title,
        'same',
      );
      gallery.invalidate('one');
      expect(gallery.present(work).title, 'same');
      await store.preferences.remove('wowgallery_gallery_local_v1:one');
      expect(gallery.hidden(work), isFalse);
    },
  );

  test(
    'history only persists references and can be disabled; rules are scoped',
    () async {
      final work = SourceWork.fromJson('one', {
        'id': '7',
        'title': 'Title',
        'assets': [
          {'id': 'a', 'originalUrl': 'https://private.test/token'},
        ],
        'creator': {'id': 'c', 'name': 'Artist', 'avatarUrl': 'private'},
        'tags': [
          {'name': 'sky'},
        ],
      });
      await gallery.record(work);
      expect(gallery.local('one').toString(), isNot(contains('private')));
      await gallery.block('one', 'tag', 'sky');
      expect(gallery.hidden(work), true);
      expect(gallery.hidden(SourceWork.fromJson('two', work.data)), false);
      await gallery.updateLocal(
        'one',
        (state) => {...state, 'recordHistory': false},
      );
      await gallery.record(SourceWork.fromJson('one', {'id': '8'}));
      expect(jsonMaps(gallery.local('one')['history']).length, 1);
    },
  );
  test(
    'history is deduplicated and capped at the most recent 1000 refs',
    () async {
      await gallery.updateLocal(
        'one',
        (state) => {
          ...state,
          'history': List.generate(
            1000,
            (i) => {'id': '$i', 'title': 'Work $i'},
          ),
        },
      );
      await gallery.record(
        SourceWork.fromJson('one', {'id': 'new', 'title': 'New'}),
      );
      final records = jsonMaps(gallery.local('one')['history']);
      expect(records.length, 1000);
      expect(records.first['id'], 'new');
      expect(records.any((v) => v['id'] == '999'), false);
      await gallery.record(
        SourceWork.fromJson('one', {'id': '0', 'title': 'Again'}),
      );
      expect(
        jsonMaps(gallery.local('one')['history']).where((v) => v['id'] == '0'),
        hasLength(1),
      );
    },
  );
  test(
    'controls use exact operation and entry and preserve legacy packages',
    () {
      final caps = SourceCapabilities.fromJson({
        'browseSpecs': [
          {
            'entry': 'ranking',
            'filters': [
              {'key': 'date'},
            ],
            'sorts': [
              {'value': 'day'},
              {'value': 'week'},
            ],
            'defaults': {'sort': 'day'},
          },
          {
            'operation': 'search',
            'filters': [
              {'key': 'target'},
            ],
          },
        ],
      });
      expect(caps.controls('browse', 'home').filters, isEmpty);
      expect(
        caps.controls('browse', 'ranking').normalize({
          'date': '2026-01-01',
          'target': 'wrong',
        }),
        {'sort': 'day', 'date': '2026-01-01'},
      );
      final old = SourceCapabilities.fromJson({
        'filters': [
          {'key': 'q'},
        ],
      });
      expect(old.controls('browse', 'home').filters, hasLength(1));
      expect(old.controls('creatorWorks', null).filters, isEmpty);
    },
  );
}
