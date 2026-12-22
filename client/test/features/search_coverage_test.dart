import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wowgallery/features/source_host/source_search_screen.dart';
import 'source_host_test.dart' as host;
import 'global_search_screen_test.dart' show SearchFixture;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/search_coverage.dart';
import 'package:wowgallery/features/source_host/search_help.dart';
import 'package:wowgallery/plugins/global_search_controller.dart';

SourceSearchProvider fixture({bool creators = false, bool configured = true}) =>
    SourceSearchProvider(
      SourceInstance(
        id: 'new-plugin.instance',
        pluginId: 'never-enumerated',
        name: 'Synthetic',
        config: {if (configured) 'endpoint': 'configured'},
      ),
      SourceDescription.fromJson({
        'operations': ['search'],
        'search': {
          'scope': 'Declared directory only',
          'requiredConfig': ['endpoint'],
          'targets': [
            {'id': 'works', 'label': 'Works'},
            if (creators) {'id': 'creators', 'label': 'Creators'},
          ],
          'inputs': [
            {'type': 'creator', 'kind': 'numeric'},
          ],
        },
      }),
    );
void main() {
  test(
    'object support follows current declaration, direct creator ID is not keyword search',
    () {
      expect(
        SearchCoverage(fixture(), 'creators', selected: true).reason,
        'hSearchCoverageUnsupported',
      );
      expect(
        SearchCoverage(
          fixture(creators: true),
          'creators',
          selected: true,
        ).reason,
        'hSearchCoverageUnknown',
      );
      expect(
        SearchCoverage(fixture(), 'works', selected: false).reason,
        'hSearchCoverageNotSelected',
      );
    },
  );
  test(
    'missing configuration, unknown auth, empty results and observed failure differ',
    () {
      final p = fixture();
      expect(
        SearchCoverage(
          fixture(configured: false),
          'works',
          selected: true,
        ).reason,
        'hSearchCoverageMissing',
      );
      expect(
        SearchCoverage(p, 'works', selected: true).reason,
        'hSearchCoverageUnknown',
      );
      final group = SearchGroup(p, 'works')..status = SearchGroupStatus.empty;
      expect(
        SearchCoverage(p, 'works', selected: true, group: group).reason,
        'hSearchCoverageEmpty',
      );
      group.status = SearchGroupStatus.permission;
      expect(
        SearchCoverage(p, 'works', selected: true, group: group).reason,
        'hSearchCoveragePermission',
      );
      group.status = SearchGroupStatus.failed;
      expect(
        SearchCoverage(p, 'works', selected: true, group: group).reason,
        'hSearchCoverageFailed',
      );
    },
  );
  test(
    'help reads renamed/configured instances and safely omits removed sources',
    () {
      final p = fixture(configured: false);
      final updated = p.instance.copyWith(
        name: 'Renamed',
        config: {'endpoint': 'new'},
      );
      final rows = currentSearchCoverage(
        providers: [p],
        instances: [updated],
        object: 'works',
        selected: {p.instance.id},
        groups: [],
      );
      expect(rows.single.provider.instance.name, 'Renamed');
      expect(rows.single.reason, 'hSearchCoverageUnknown');
      expect(
        currentSearchCoverage(
          providers: [p],
          instances: [],
          object: 'works',
          selected: {p.instance.id},
          groups: [],
          discoveryErrors: {p.instance.id: StateError('gone')},
        ),
        isEmpty,
      );
    },
  );
  testWidgets(
    'observed auth, rate and protocol errors stay visible and distinct from empty',
    (tester) async {
      final p = fixture();
      for (final code in ['auth', 'rate_limit', 'protocol']) {
        final group = SearchGroup(p, 'works')
          ..status = code == 'auth'
              ? SearchGroupStatus.permission
              : SearchGroupStatus.failed
          ..error = PluginExecutionException(
            'Observed $code failure',
            code: code,
          );
        await tester.pumpWidget(
          MaterialApp(
            home: SearchHelpPage(
              rows: () => [
                SearchCoverage(p, 'works', selected: true, group: group),
              ],
            ),
          ),
        );
        await tester.pump();
        expect(find.textContaining('Observed $code failure'), findsOneWidget);
        expect(
          SearchCoverage(p, 'works', selected: true, group: group).reason,
          isNot('hSearchCoverageEmpty'),
        );
      }
      final empty = SearchGroup(p, 'works')..status = SearchGroupStatus.empty;
      await tester.pumpWidget(
        MaterialApp(
          home: SearchHelpPage(
            rows: () => [
              SearchCoverage(p, 'works', selected: true, group: empty),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Observed'), findsNothing);
    },
  );
  testWidgets(
    'object switch shows only conditions for its effective target parameters',
    (tester) async {
      final p = SourceSearchProvider(
        fixture().instance,
        SourceDescription.fromJson({
          'operations': ['search'],
          'search': {
            'targets': [
              {
                'id': 'works',
                'label': 'Works',
                'parameters': {'resultType': 'works'},
              },
              {
                'id': 'creators',
                'label': 'Creators',
                'parameters': {'resultType': 'creators'},
              },
            ],
          },
          'browseSpecs': [
            {
              'operation': 'search',
              'filters': [
                {
                  'key': 'workOnly',
                  'label': 'Only works condition',
                  'type': 'text',
                  'when': {'resultType': 'works'},
                },
                {
                  'type': 'group',
                  'when': {'resultType': 'works'},
                  'children': [
                    {
                      'key': 'nestedWork',
                      'type': 'text',
                      'label': 'Nested works condition',
                    },
                  ],
                },
                {
                  'key': 'creatorOnly',
                  'label': 'Only creators condition',
                  'type': 'text',
                  'when': {'resultType': 'creators'},
                },
              ],
            },
          ],
        }),
      );
      for (final object in ['works', 'creators']) {
        final group = SearchGroup(p, object)
          ..conditions = {'resultType': 'works'};
        await tester.pumpWidget(
          MaterialApp(
            home: SearchHelpPage(
              rows: () => [
                SearchCoverage(p, object, selected: true, group: group),
              ],
            ),
          ),
        );
        await tester.pump();
        expect(
          find.textContaining('Only works condition'),
          object == 'works' ? findsOneWidget : findsNothing,
        );
        expect(
          find.textContaining('Nested works condition'),
          object == 'works' ? findsOneWidget : findsNothing,
        );
        expect(
          find.textContaining('Only creators condition'),
          object == 'creators' ? findsOneWidget : findsNothing,
        );
      }
    },
  );
  testWidgets(
    'single source entry mounts, opens and returns without submitting search',
    (tester) async {
      final registry = SearchFixture((await host.fixture()).store);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: SourceSearchScreen('sample.one', registry: registry),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.enterText(find.byType(TextField).first, 'keep query');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final before = registry.requests.length;
      await tester.tap(find.byIcon(Icons.help_outline));
      await tester.pumpAndSettle();
      expect(find.byType(SearchHelpPage), findsOneWidget);
      await tester.pageBack();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(registry.requests.length, before);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'keep query',
      );
      expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'arbitrary plugin declares direct input, remote and loaded conditions without inference',
    (tester) async {
      final p = SourceSearchProvider(
        fixture().instance,
        SourceDescription.fromJson({
          'operations': ['search'],
          'search': {
            'targets': [
              {'id': 'works', 'label': 'Synthetic objects'},
            ],
            'inputs': [
              {'type': 'creator', 'kind': 'numeric'},
            ],
          },
          'browseSpecs': [
            {
              'operation': 'search',
              'filters': [
                {'key': 'remote', 'label': 'Declared remote', 'type': 'text'},
                {
                  'key': 'local',
                  'label': 'Declared loaded',
                  'type': 'text',
                  'scope': 'loaded',
                  'dataKey': 'title',
                  'match': 'contains',
                },
              ],
            },
          ],
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SearchHelpPage(
            rows: () => [SearchCoverage(p, 'works', selected: true)],
          ),
        ),
      );
      expect(find.textContaining('Declared remote'), findsOneWidget);
      expect(find.textContaining('Declared loaded'), findsOneWidget);
      expect(find.textContaining('数字 ID'), findsOneWidget);
      expect(p.description.search.supports('creators'), false);
    },
  );
  testWidgets(
    'help opens and returns without requests or changing session and conditions',
    (tester) async {
      var requests = 0;
      final controller = GlobalSearchController((id, params, token) async {
        requests++;
        return {'items': []};
      });
      addTearDown(controller.dispose);
      controller.prepare(
        'keep query',
        'works',
        fixture(),
        conditions: {'sort': 'keep'},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SearchHelpButton(
              rows: () => [
                SearchCoverage(
                  controller.groups.single.provider,
                  'works',
                  selected: true,
                  group: controller.groups.single,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.help_outline));
      await tester.pumpAndSettle();
      expect(find.text('Declared directory only'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(requests, 0);
      expect(controller.query, 'keep query');
      expect(controller.groups.single.conditions, {'sort': 'keep'});
      expect(controller.submitted, false);
    },
  );
}
