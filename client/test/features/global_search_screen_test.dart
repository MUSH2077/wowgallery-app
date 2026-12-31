import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/global_search_screen.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/host_search_store.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/saved_search.dart';
import 'source_host_test.dart' show fixture, FixtureRegistry;

class SearchFixture extends FixtureRegistry {
  SearchFixture(super.store);
  bool requireAccount = false;
  bool albums = false;
  bool loaded = false;
  Completer<Map<String, dynamic>>? trending;
  final requests = <(String, String, Map<String, dynamic>)>[];
  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    requests.add((instanceId, operation, {...parameters}));
    if (operation == 'describe') {
      return {
        if (requireAccount && instanceId == 'sample.two')
          'auth': {
            'kind': 'form',
            'requiredFields': ['username', 'apiKey'],
          },
        'operations': [
          'search',
          if (instanceId == 'sample.one') 'searchSuggestions',
          if (trending != null) 'trendingTags',
        ],
        'search': {
          'suggestions': instanceId == 'sample.one',
          'targets': [
            {'id': 'works', 'label': '作品'},
            if (instanceId == 'sample.one')
              {
                'id': 'creators',
                'label': '作者',
                'parameters': {'resultType': 'creators'},
              },
          ],
          'inputs': [
            {'type': 'work', 'kind': 'numeric'},
            {
              'type': 'work',
              'kind': 'url',
              'hosts': ['example.org'],
              'pathMarker': 'artworks',
            },
          ],
        },
        'browseSpecs': [
          {
            'operation': 'search',
            'filters': [
              {'key': 'target', 'label': '匹配方式'},
              if (loaded)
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
      };
    }
    if (operation == 'trendingTags') return trending!.future;
    if (operation == 'searchSuggestions') {
      return {
        'tags': [
          {'name': 'catgirl', 'translatedName': '猫娘'},
        ],
      };
    }
    if (parameters['resultType'] == 'creators') {
      return {
        'creators': [
          {'id': 'name', 'name': '很长的作者名字测试布局', 'totalWorks': 123},
        ],
      };
    }
    if (albums) {
      if (parameters['collection'] == null) {
        return {
          'collections': [
            {'id': 'album', 'name': '旅行相册'},
          ],
        };
      }
      return {
        'items': parameters['query'] == 'IMG'
            ? [
                {'id': 'file', 'title': 'IMG_001', 'assets': []},
              ]
            : [],
        'cursor': parameters['cursor'] == null ? 1 : null,
      };
    }
    return {
      'items': [
        {'id': 'one', 'title': 'Result', 'assets': [], 'special': true},
        if (loaded)
          {'id': 'two', 'title': 'Second', 'assets': [], 'special': false},
      ],
    };
  }
}

void main() {
  testWidgets(
    'search defaults require all declared account fields without calling accountInfo',
    (tester) async {
      final registry = SearchFixture((await fixture()).store)
        ..requireAccount = true;
      addTearDown(registry.disposeCache);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(home: GlobalSearchScreen(registry: registry)),
        ),
      );
      await tester.pumpAndSettle();
      expect(HostSearchStore(registry.store.preferences).selected, [
        'sample.one',
      ]);
      expect(
        registry.requests.any((request) => request.$2 == 'accountInfo'),
        isFalse,
      );
    },
  );

  testWidgets(
    'loaded edits refresh grouped previews on return and survive saving current search',
    (tester) async {
      final registry = SearchFixture((await fixture()).store)..loaded = true;
      await registry.searchSettings.saveScheme(
        SavedSearch(
          id: 'local',
          name: '筛选',
          query: 'cat',
          object: 'works',
          sources: [SavedSearchSource(instanceId: 'sample.one')],
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(home: GlobalSearchScreen(registry: registry)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('检索方案'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('运行方案'));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      await tester.tap(find.text('查看更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Special（已加载结果）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Special（已加载结果）'));
      await tester.pumpAndSettle();
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNothing);
      expect(registry.requests.where((r) => r.$2 == 'search').length, 1);
      await tester.tap(find.byTooltip('保存检索方案'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('scheme-name')), '保留筛选');
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(
        registry
            .searchSettings
            .schemes
            .last
            .sources
            .single
            .conditions['special'],
        true,
      );
      await tester.tap(find.text('查看更多'));
      await tester.pumpAndSettle();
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
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      expect(registry.requests.where((r) => r.$2 == 'search').length, 1);
    },
  );
  testWidgets(
    'saving and editing a named scheme send no requests; explicit run uses overrides',
    (tester) async {
      final registry = SearchFixture((await fixture()).store);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(home: GlobalSearchScreen(registry: registry)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'landscape');
      await tester.tap(find.byTooltip('保存检索方案'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('scheme-name')), '风景');
      await tester.enterText(
        find.byKey(const ValueKey('scheme-query:sample.one')),
        'scenery',
      );
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(registry.requests.where((r) => r.$2 != 'describe'), isEmpty);
      await tester.tap(find.byTooltip('检索方案'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑方案'));
      await tester.pumpAndSettle();
      expect(find.text('scenery'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('scheme-query')),
        'mountain',
      );
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(registry.requests.where((r) => r.$2 != 'describe'), isEmpty);
      await tester.tap(find.byTooltip('运行方案'));
      await tester.pumpAndSettle();
      final requests = registry.requests
          .where((r) => r.$2 == 'search')
          .toList();
      expect(requests.map((r) => (r.$1, r.$3['query'])), [
        ('sample.one', 'scenery'),
        ('sample.two', 'mountain'),
      ]);
      expect(requests.every((r) => !r.$3.containsKey('cursor')), true);
    },
  );
  testWidgets('numeric input offers direct entry and still submits a keyword', (
    tester,
  ) async {
    final registry = SearchFixture((await fixture()).store);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: MaterialApp(home: GlobalSearchScreen(registry: registry)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '2026');
    await tester.pumpAndSettle();
    expect(find.textContaining('作品 2026'), findsWidgets);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    final requests = registry.requests.where((r) => r.$2 == 'search').toList();
    expect(requests.length, 2);
    expect(requests.every((r) => r.$3['inputMode'] == 'keyword'), true);
    expect(requests.any((r) => r.$3.containsKey('searchObject')), isFalse);
  });
  testWidgets('late trending response cannot replace a newer suggestion', (
    tester,
  ) async {
    final registry = SearchFixture((await fixture()).store)
      ..trending = Completer();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: MaterialApp(home: GlobalSearchScreen(registry: registry)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    await tester.tap(find.text('热门标签'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'cat');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    registry.trending!.complete({
      'tags': [
        {'name': 'obsolete'},
      ],
    });
    await tester.pumpAndSettle();
    expect(find.text('obsolete'), findsNothing);
    expect(find.text('catgirl'), findsOneWidget);
  });
  for (final saved in [false, true]) {
    testWidgets(
      'album full results allow file query and retain range during paging saved=$saved',
      (tester) async {
        final registry = SearchFixture((await fixture()).store)..albums = true;
        if (saved) {
          await registry.searchSettings.saveScheme(
            SavedSearch(
              id: 'album',
              name: '相册方案',
              query: '旅行',
              object: 'works',
              sources: [SavedSearchSource(instanceId: 'sample.one')],
            ),
          );
        }
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((ref) async => registry),
            ],
            child: MaterialApp(
              home: GlobalSearchScreen(
                registry: registry,
                initialInstance: 'sample.one',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (saved) {
          await tester.tap(find.byTooltip('检索方案'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('运行方案'));
        } else {
          await tester.enterText(find.byType(TextField).first, '旅行');
          await tester.testTextInput.receiveAction(TextInputAction.search);
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text('查看更多'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('旅行相册'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'IMG');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        final search = registry.requests.where((r) => r.$2 == 'search').last.$3;
        expect(search['query'], 'IMG');
        expect(search['collection'], 'album');
        await tester.tap(find.text('继续加载'));
        await tester.pumpAndSettle();
        final next = registry.requests.where((r) => r.$2 == 'search').last.$3;
        expect(next['collection'], 'album');
        expect(next['query'], 'IMG');
        expect(next['cursor'], 1);
        await tester.tap(find.text('返回搜索根目录'));
        await tester.pumpAndSettle();
        final root = registry.requests.where((r) => r.$2 == 'search').last.$3;
        expect(root['collection'], isNull);
        expect(root['query'], '旅行');
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'suggestions replace last word; links never fan out; authors only use declared source',
    (tester) async {
      final registry = SearchFixture((await fixture()).store);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(home: GlobalSearchScreen(registry: registry)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'blue cat');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(
        registry.requests
            .where((r) => r.$2 == 'searchSuggestions')
            .last
            .$3['query'],
        'cat',
      );
      await tester.tap(find.text('catgirl'));
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'blue catgirl',
      );
      expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
      await tester.enterText(
        find.byType(TextField).first,
        'https://example.org/artworks/24',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
      await tester.enterText(find.byType(TextField).first, 'name');
      final authors = find.widgetWithText(ChoiceChip, '作者');
      await tester.tap(authors.hitTestable());
      await tester.pump();
      expect(tester.widget<ChoiceChip>(authors).selected, isTrue);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
        registry.requests.where((r) => r.$2 == 'search').map((r) => r.$1),
        ['sample.one'],
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'restored query does not search and author previews fit narrow large text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final registry = SearchFixture((await fixture()).store);
      await registry.searchSettings.record('name', 'creators');
      await registry.searchSettings.set('showInformation', false);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: GlobalSearchScreen(registry: registry),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'global search waits for submit and complete results reuse first page',
    (tester) async {
      final registry = await fixture();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(home: GlobalSearchScreen(registry: registry)),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.calls.where((op) => op == 'search'), isEmpty);
      await tester.enterText(find.byType(TextField).first, 'cat');
      await tester.pump(const Duration(milliseconds: 500));
      expect(registry.calls.where((op) => op == 'search'), isEmpty);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(registry.calls.where((op) => op == 'search').length, 2);
      await tester.tap(find.text('查看更多').first);
      await tester.pumpAndSettle();
      expect(registry.calls.where((op) => op == 'search').length, 2);
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -1600),
      );
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      expect(registry.calls.where((op) => op == 'search').length, 3);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'site preset and display changes preserve remembered global selection',
    (tester) async {
      final registry = await fixture();
      final store = HostSearchStore(registry.store.preferences);
      await store.choose(['sample.two']);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: GlobalSearchScreen(
              registry: registry,
              initialInstance: 'sample.one',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'cat');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(registry.calls.where((op) => op == 'search').length, 1);
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('显示'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('显示预览信息'));
      await tester.pumpAndSettle();
      expect(registry.calls.where((op) => op == 'search').length, 1);
      expect(HostSearchStore(registry.store.preferences).selected, [
        'sample.two',
      ]);
      expect(tester.takeException(), isNull);
    },
  );
}
