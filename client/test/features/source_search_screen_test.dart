import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/source_search_screen.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/core/router.dart';
import 'package:go_router/go_router.dart';
import 'source_host_test.dart' show fixture;
import 'global_search_screen_test.dart' show SearchFixture;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

class NavigationSearchFixture extends SearchFixture {
  NavigationSearchFixture(super.store);
  bool fail = false;
  @override
  Future<SourceDescription> specification(
    String id, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson({
    'operations': ['search'],
    'entries': [
      {'id': 'wrong', 'label': '静态栏目'},
    ],
    'navigation': {
      'destinations': [
        {
          'id': 'wrong',
          'label': '静态栏目',
          'entries': ['wrong'],
        },
      ],
    },
  });
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'describe' && fail) {
      throw const PluginExecutionException('offline', code: 'network');
    }
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'describe') {
      result['entries'] = [
        {'id': 'home'},
        {'id': 'discover'},
      ];
      result['navigation'] = {
        'destinations': [
          {
            'id': 'home',
            'label': '作品',
            'entries': ['home'],
          },
          {
            'id': 'discover',
            'label': '发现',
            'entries': ['discover'],
          },
          {'id': 'settings', 'label': '设置', 'kind': 'settings'},
        ],
      };
    }
    return result;
  }
}

void main() {
  testWidgets('failed discovery recovers on retry', (tester) async {
    final registry = NavigationSearchFixture((await fixture()).store)
      ..fail = true;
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
    expect(find.textContaining('offline'), findsOneWidget);
    registry.fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.textContaining('offline'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('search keeps account navigation and originating destination', (
    tester,
  ) async {
    final registry = NavigationSearchFixture((await fixture()).store);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: MaterialApp(
          home: SourceSearchScreen(
            'sample.one',
            registry: registry,
            parameters: const {'destination': 'discover'},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('静态栏目'), findsNothing);
    final help = tester.getCenter(find.byTooltip('搜索范围与参与说明'));
    final options = tester.getCenter(find.byTooltip('浏览选项'));
    expect(help.dy, options.dy);
    expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
  });
  for (final prefix in [
    '/search?instance=sample.one&',
    '/sources/sample.one/browse/search?',
  ]) {
    testWidgets('legacy URL query retains direct candidates: $prefix', (
      tester,
    ) async {
      final registry = SearchFixture((await fixture()).store);
      await registry.store.save(
        registry.store
            .find('sample.one')
            .copyWith(
              navigation: {
                'sourceSearch': {'object': 'creators'},
              },
            ),
      );
      late GoRouter router;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              router = ref.watch(routerProvider);
              return MaterialApp.router(routerConfig: router);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      router.go(
        '${prefix}query=https%3A%2F%2Fexample.org%2Fartworks%2F24&target=exact',
      );
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/sources/sample.one/search');
      expect(router.state.uri.queryParameters['target'], 'exact');
      expect(find.byType(SourceSearchScreen), findsOneWidget);
      expect(find.text('账号一 · 作品 24'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'local search exposes plugin controls before submit and never fans out',
    (tester) async {
      final registry = SearchFixture((await fixture()).store);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: SourceSearchScreen(
              'sample.one',
              registry: registry,
              parameters: const {'query': 'saved', 'target': 'exact'},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
      expect(find.text('查看更多'), findsNothing);
      expect(find.text('作者'), findsOneWidget);
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      expect(find.text('匹配方式'), findsWidgets);
      expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
      Navigator.of(tester.element(find.text('匹配方式').first)).pop();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'blue cat');
      await tester.tap(find.text('作者'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'blue cat',
      );
      expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
      await tester.tap(find.text('作品'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField).first);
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
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'blue catgirl',
      );
      expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      final requests = registry.requests
          .where((r) => r.$2 == 'search')
          .toList();
      expect(requests.single.$1, 'sample.one');
      expect(requests.single.$3['target'], 'exact');
      expect(registry.searchSettings.selected, isNull);
      expect(
        tester
            .widget<SourceWorkCard>(find.byType(SourceWorkCard).first)
            .previewContext,
        registry.browseSessionContext('sample.one'),
      );
      expect(registry.store.find('sample.one').navigation['searchHistory'], [
        'blue catgirl',
      ]);
      await tester.enterText(find.byType(TextField).first, 'edited draft');
      await tester.tap(find.text('作者'));
      await tester.pumpAndSettle();
      expect(
        registry.requests.where((r) => r.$2 == 'search').last.$3['resultType'],
        'creators',
      );
      expect(
        registry.requests.where((r) => r.$2 == 'search').last.$3['query'],
        'edited draft',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
