import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/global_search_results.dart';
import 'package:wowgallery/plugins/global_search_controller.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/saved_search.dart';
import 'source_host_test.dart' show fixture;

void main() {
  testWidgets(
    'reset filters keeps a restored loaded sort without a remote request',
    (tester) async {
      final registry = await fixture();
      final description = SourceDescription.fromJson({
        'operations': ['search'],
        'browseSpecs': [
          {
            'operation': 'search',
            'filters': [
              {
                'key': 'special',
                'label': 'Special',
                'type': 'boolean',
                'scope': 'loaded',
                'dataKey': 'special',
              },
            ],
            'sorts': [
              {
                'value': 'score',
                'reverse': 'score_asc',
                'label': 'Score',
                'scope': 'loaded',
                'dataKey': 'score',
              },
            ],
            'defaults': {'sort': 'score'},
          },
        ],
      });
      final requests = <Map<String, dynamic>>[];
      final controller = GlobalSearchController((id, args, token) async {
        requests.add(args);
        return {
          'items': [
            {
              'id': 'one',
              'title': 'First',
              'special': true,
              'score': 1,
              'assets': [],
            },
            {
              'id': 'two',
              'title': 'Second',
              'special': false,
              'score': 2,
              'assets': [],
            },
          ],
        };
      });
      addTearDown(controller.dispose);
      controller.prepareSaved(
        SavedSearch(
          id: 's',
          name: 'n',
          query: 'cat',
          object: 'works',
          sources: [
            SavedSearchSource(
              instanceId: 'sample.one',
              conditions: {'special': true, 'sort': 'score_asc'},
            ),
          ],
        ),
        [SourceSearchProvider(registry.store.find('sample.one'), description)],
      );
      controller.runPrepared();
      await tester.pump();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: GlobalSearchResults(
              registry,
              controller,
              controller.groups.single,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNothing);
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('重置筛选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重置筛选'));
      await tester.pumpAndSettle();
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      expect(controller.groups.single.loadedConditions, {'sort': 'score_asc'});
      expect(requests.length, 1);
      expect(requests.single.containsKey('sort'), false);
    },
  );
  testWidgets(
    'loaded group uses the current remote context; same-name host and plugin conditions remain separate',
    (tester) async {
      final registry = await fixture();
      final description = SourceDescription.fromJson({
        'operations': ['search'],
        'browseSpecs': [
          {
            'operation': 'search',
            'filters': [
              {
                'key': 'kind',
                'type': 'select',
                'default': 'image',
                'options': [
                  {'value': 'image', 'label': 'Images'},
                  {'value': 'video', 'label': 'Videos'},
                ],
              },
              {'key': 'localAi', 'label': 'Site rule', 'type': 'boolean'},
              {
                'type': 'group',
                'label': 'Video result',
                'when': {'kind': 'video'},
                'children': [
                  {
                    'key': 'special',
                    'label': 'Special',
                    'type': 'boolean',
                    'scope': 'loaded',
                    'dataKey': 'special',
                  },
                ],
              },
            ],
          },
        ],
      });
      final requests = <Map<String, dynamic>>[];
      final controller = GlobalSearchController((_, args, __) async {
        requests.add(args);
        return {
          'items': [
            {'id': 'one', 'title': 'First', 'special': true, 'assets': []},
            {'id': 'two', 'title': 'Second', 'special': false, 'assets': []},
          ],
        };
      });
      addTearDown(controller.dispose);
      controller.prepare(
        'q',
        'works',
        SourceSearchProvider(registry.store.find('sample.one'), description),
        conditions: {'kind': 'video'},
      );
      controller.changeQuery('sample.one', 'q');
      await tester.pump();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: GlobalSearchResults(
              registry,
              controller,
              controller.groups.single,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Special（已加载结果）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Special（已加载结果）'));
      await tester.pumpAndSettle();
      expect(requests.length, 1);
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNothing);
      expect(controller.groups.single.loadedConditions, {'special': true});
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Site rule'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Site rule'));
      await tester.pumpAndSettle();
      expect(requests.length, 2);
      expect(requests.last['localAi'], true);
      expect(requests.last.containsKey('special'), false);
      expect(tester.takeException(), isNull);
    },
  );
}
