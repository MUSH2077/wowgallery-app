import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/global_search_controller.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/saved_search.dart';
import 'saved_search_test.dart' show description;

SourceSearchProvider source(String id, {bool authors = false}) =>
    SourceSearchProvider(
      SourceInstance(id: id, pluginId: 'fixture', name: id),
      SourceDescription.fromJson({
        'operations': ['search'],
        'search': {
          'targets': [
            {'id': 'works', 'label': '作品'},
            if (authors)
              {
                'id': 'creators',
                'label': '作者',
                'parameters': {'resultType': 'creators'},
              },
          ],
        },
      }),
    );
Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  test(
    'search cards and cursors retain only the originating session',
    () async {
      var context = 'one';
      var requests = 0;
      final response = Completer<Map<String, dynamic>>();
      final controller = GlobalSearchController((id, params, token) async {
        requests++;
        if (requests == 2) return response.future;
        return {
          'items': [
            {'id': 'video', 'assets': []},
          ],
          'cursor': 'next',
        };
      }, previewContextFor: (id) => '$id/$context');
      addTearDown(controller.dispose);
      controller.submit('cat', 'works', [source('a')]);
      await settle();
      final group = controller.groups.single;
      expect(group.previewContext, 'a/one');
      expect(group.page!.works.single.id, 'video');
      context = 'two';
      controller.more('a');
      await settle();
      expect(requests, 1);
      expect(group.status, SearchGroupStatus.permission);
      expect(group.previewContext, isNull);
      expect(group.page, isNull);
      controller.retry('a');
      context = 'three';
      response.complete({'items': []});
      await settle();
      expect(group.status, SearchGroupStatus.permission);
      expect(group.page, isNull);
      expect(group.previewContext, isNull);
      controller.retry('a');
      await settle();
      expect(group.previewContext, 'a/three');
    },
  );

  test(
    'loaded default sort stays in presentation and never enters remote request',
    () async {
      final requests = <Map<String, dynamic>>[];
      final controller = GlobalSearchController((id, params, token) async {
        requests.add(params);
        return {'items': []};
      });
      addTearDown(controller.dispose);
      final provider = SourceSearchProvider(
        source('a').instance,
        SourceDescription.fromJson({
          'operations': ['search'],
          'browseSpecs': [
            {
              'operation': 'search',
              'sorts': [
                {
                  'value': 'score',
                  'label': 'Score',
                  'scope': 'loaded',
                  'dataKey': 'score',
                },
              ],
              'defaults': {'sort': 'score'},
            },
          ],
        }),
      );
      controller.prepareSaved(
        SavedSearch(
          id: 's',
          name: 'n',
          query: 'cat',
          object: 'works',
          sources: [
            SavedSearchSource(instanceId: 'a', conditions: {'sort': 'score'}),
          ],
        ),
        [provider],
      );
      controller.runPrepared();
      await settle();
      expect(controller.groups.single.parameters('cat')['sort'], 'score');
      expect(requests.single.containsKey('sort'), false);
      expect((requests.single['filters'] as Map).containsKey('sort'), false);
    },
  );
  test(
    'new saved run rejects late account/session results and preserves loaded-only conditions',
    () async {
      final old = Completer<Map<String, dynamic>>();
      final calls = <Map<String, dynamic>>[];
      final tokens = <PluginCancellation>[];
      final controller = GlobalSearchController((id, params, token) async {
        calls.add(params);
        tokens.add(token);
        if (params['query'] == 'old') return old.future;
        return {
          'items': [
            {'id': 'fresh', 'special': true},
          ],
        };
      });
      addTearDown(controller.dispose);
      final provider = SourceSearchProvider(
        source('a').instance,
        SourceDescription.fromJson({
          'operations': ['search'],
          'browseSpecs': [
            {
              'operation': 'search',
              'filters': [
                {
                  'key': 'special',
                  'type': 'boolean',
                  'scope': 'loaded',
                  'dataKey': 'special',
                },
              ],
            },
          ],
        }),
      );
      SavedSearch scheme(String text) => SavedSearch(
        id: 's',
        name: 'n',
        query: text,
        object: 'works',
        sources: [
          SavedSearchSource(instanceId: 'a', conditions: {'special': true}),
        ],
      );
      controller.prepareSaved(scheme('old'), [provider]);
      controller.runPrepared();
      controller.invalidate(
        'a',
        const PluginExecutionException('account changed', code: 'auth_changed'),
      );
      controller.prepareSaved(scheme('fresh'), [provider]);
      controller.runPrepared();
      expect(tokens.first.isCancelled, true);
      old.complete({
        'items': [
          {'id': 'stale'},
        ],
      });
      await settle();
      await settle();
      expect(controller.groups.single.page!.works.single.id, 'fresh');
      expect(controller.groups.single.loadedConditions, {'special': true});
      expect(
        calls.every(
          (p) =>
              !p.containsKey('special') &&
              !(p['filters'] as Map).containsKey('special'),
        ),
        true,
      );
    },
  );
  test(
    'retry cannot turn an empty saved source query into a broad search',
    () async {
      final calls = <String>[];
      final controller = GlobalSearchController((id, params, token) async {
        calls.add(id);
        return {'items': []};
      });
      addTearDown(controller.dispose);
      controller.prepareSaved(
        SavedSearch(
          id: 's',
          name: 'n',
          query: '',
          object: 'works',
          sources: [
            SavedSearchSource(instanceId: 'a', queryOverride: 'cat'),
            SavedSearchSource(instanceId: 'b'),
          ],
        ),
        [source('a'), source('b')],
      );
      controller.runPrepared();
      await settle();
      controller.retry('b');
      await settle();
      expect(calls, ['a']);
      expect(controller.groups.last.status, SearchGroupStatus.failed);
    },
  );
  test(
    'saved filters and sort reach first page and pagination unchanged; invalid source never retries broadly',
    () async {
      final requests = <(String, Map<String, dynamic>)>[];
      final controller = GlobalSearchController((id, params, token) async {
        requests.add((id, params));
        return {'items': [], 'cursor': 2};
      });
      addTearDown(controller.dispose);
      final configs = [
        SavedSearchSource(
          instanceId: 'valid',
          conditions: {'rating': 'all', 'sort': 'date_asc'},
        ),
        SavedSearchSource(
          instanceId: 'changed',
          conditions: {'rating': 'removed'},
        ),
      ];
      controller.prepareSaved(
        SavedSearch(
          id: 's',
          name: 'n',
          query: 'cat',
          object: 'works',
          sources: configs,
        ),
        [
          for (final id in ['valid', 'changed'])
            SourceSearchProvider(
              SourceInstance(id: id, pluginId: 'p', name: 'same name'),
              description(),
            ),
        ],
      );
      controller.runPrepared();
      await settle();
      expect(requests.single.$1, 'valid');
      expect(requests.single.$2['filters'], {
        'rating': 'all',
        'tags': [],
        'sort': 'date_asc',
      });
      controller.more('valid');
      await settle();
      expect(requests.last.$2['cursor'], 2);
      expect(requests.last.$2['filters'], {
        'rating': 'all',
        'tags': [],
        'sort': 'date_asc',
      });
      controller.retry('changed');
      await settle();
      expect(requests.length, 2);
      expect(controller.groups.last.conditions, {'rating': 'removed'});
      expect(controller.groups.last.error, isNotNull);
    },
  );
  test(
    'saved multi-source draft is idle until explicit run and restarts at first page',
    () async {
      final requests = <(String, Map<String, dynamic>)>[];
      final controller = GlobalSearchController((id, params, token) async {
        requests.add((id, params));
        return {'items': [], 'cursor': 'next'};
      });
      addTearDown(controller.dispose);
      final scheme = SavedSearch(
        id: 's',
        name: '风景',
        query: 'common',
        object: 'works',
        sources: [
          SavedSearchSource(instanceId: 'a'),
          SavedSearchSource(instanceId: 'b', queryOverride: '独立写法'),
          SavedSearchSource(instanceId: 'removed'),
        ],
      );
      controller.prepareSaved(scheme, [
        source('a'),
        source('b'),
        source('same-name'),
      ]);
      await settle();
      expect(requests, isEmpty);
      expect(controller.groups.map((g) => g.id), ['a', 'b']);
      controller.runPrepared();
      await settle();
      expect(requests.map((r) => (r.$1, r.$2['query'], r.$2['cursor'])), [
        ('a', 'common', null),
        ('b', '独立写法', null),
      ]);
      controller.more('a');
      await settle();
      expect(requests.last.$2['cursor'], 'next');
      controller.runPrepared();
      await settle();
      expect(requests.last.$2.containsKey('cursor'), false);
    },
  );
  test(
    'single-source preparation retains conditions without a request until submit',
    () async {
      final requests = <Map<String, dynamic>>[];
      final controller = GlobalSearchController((id, parameters, token) async {
        requests.add(parameters);
        return {'items': [], 'cursor': 1};
      });
      addTearDown(controller.dispose);
      controller.prepare(
        'restored',
        'works',
        source('one'),
        conditions: {'target': 'exact'},
      );
      controller.updateConditions('one', {'target': 'partial', 'sort': 'date'});
      await settle();
      expect(requests, isEmpty);
      expect(controller.groups.single.status, SearchGroupStatus.idle);
      controller.changeQuery('one', 'new query');
      await settle();
      expect(requests.single['query'], 'new query');
      expect(requests.single['target'], 'partial');
      controller.more('one');
      await settle();
      expect(requests.last['cursor'], 1);
      expect(requests.last['target'], 'partial');
    },
  );
  test(
    'three jobs maximum, one per source, late results cannot replace session',
    () async {
      final calls = <String>[];
      final pending = <String, Completer<Map<String, dynamic>>>{};
      final controller = GlobalSearchController((id, params, cancellation) {
        final key = '$id:${params['query']}';
        calls.add(key);
        return (pending[key] = Completer()).future;
      });
      final sources = [
        for (final id in ['a', 'b', 'c', 'd']) source(id),
      ];
      controller.submit('old', 'works', sources);
      expect(calls, ['a:old', 'b:old', 'c:old']);
      controller.submit('new', 'works', sources);
      expect(calls.length, 3);
      for (final id in ['a', 'b', 'c']) {
        pending['$id:old']!.complete({
          'items': [
            {'id': 'stale'},
          ],
        });
      }
      await settle();
      expect(calls.skip(3), ['a:new', 'b:new', 'c:new']);
      expect(controller.groups.every((g) => g.page == null), true);
      pending['a:new']!.complete({
        'items': [
          {'id': 'fresh'},
        ],
      });
      await settle();
      expect(calls.last, 'd:new');
      expect(controller.groups.first.page!.works.single.id, 'fresh');
      controller.dispose();
      for (final id in ['b', 'c', 'd']) {
        pending['$id:new']!.complete({'items': []});
      }
      await settle();
    },
  );
  test(
    'incremental sources reuse first pages and continuation deduplicates',
    () async {
      final calls = <String>[];
      final controller = GlobalSearchController((
        id,
        params,
        cancellation,
      ) async {
        calls.add('$id:${params['cursor']}');
        return {
          'items': [
            {'id': 'one'},
            if (params['cursor'] != null) {'id': 'two'},
          ],
          'cursor': params['cursor'] == null ? 1 : null,
        };
      });
      controller.submit('cat', 'works', [source('a')]);
      await settle();
      controller.select([source('a'), source('b')]);
      await settle();
      expect(calls, ['a:null', 'b:null']);
      controller.more('a');
      await settle();
      expect(controller.groups.first.page!.works.map((w) => w.id), [
        'one',
        'two',
      ]);
      controller.updateConditions('b', {'sort': 'date_asc'});
      await settle();
      expect(calls.where((c) => c.startsWith('a')).length, 2);
      controller.dispose();
    },
  );
  test(
    'authors only request declared providers; errors and empty cursor stay independent',
    () async {
      final calls = <String>[];
      final controller = GlobalSearchController((
        id,
        params,
        cancellation,
      ) async {
        calls.add(id);
        expect(params['resultType'], 'creators');
        if (id == 'a') {
          throw const PluginExecutionException('无权限', code: 'permission');
        }
        return {'creators': [], 'cursor': 2, 'warning': '已加载范围'};
      });
      controller.submit('name', 'creators', [
        source('a', authors: true),
        source('b', authors: true),
        source('c'),
      ]);
      await settle();
      expect(calls, ['a', 'b']);
      expect(controller.groups.first.status, SearchGroupStatus.permission);
      expect(controller.groups.last.page!.cursor, 2);
      controller.dispose();
    },
  );
  test('cancelling a subscriber does not cancel its shared renewal', () async {
    final renewal = Completer<int>();
    final token = PluginCancellation();
    final first = token.wait(renewal.future);
    final rejected = expectLater(
      first,
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'cancelled',
        ),
      ),
    );
    token.cancel();
    await rejected;
    renewal.complete(42);
    expect(await renewal.future, 42);
  });
}
