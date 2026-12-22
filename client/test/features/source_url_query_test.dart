import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/source_search_screen.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'global_search_screen_test.dart' show SearchFixture;
import 'source_host_test.dart' show fixture;

class UrlQueryRegistry extends SearchFixture {
  UrlQueryRegistry(super.store, this.declared);
  bool declared;

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final value = await super.call(
      instanceId,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'describe' && declared) {
      (value['search'] as Map)['urlQueries'] = [
        {
          'object': 'works',
          'hosts': ['example.org'],
          'includeSubdomains': true,
          'pathPrefix': '/post/',
        },
      ];
    }
    return value;
  }
}

void main() {
  testWidgets('revoked URL declaration prevents a search after submission', (
    tester,
  ) async {
    final registry = UrlQueryRegistry((await fixture()).store, true);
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
    registry.declared = false;
    await tester.enterText(
      find.byType(TextField).first,
      'https://artist.example.org/post/2a_7b',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(registry.requests.where((r) => r.$2 == 'search'), isEmpty);
    expect(find.textContaining('请选择带来源标识的直达项'), findsOneWidget);
  });
  for (final declared in [false, true]) {
    testWidgets(
      'only declared URL queries reach the selected source: $declared',
      (tester) async {
        final registry = UrlQueryRegistry((await fixture()).store, declared);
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
        const query = 'https://artist.example.org/post/2a_7b';
        await tester.enterText(find.byType(TextField).first, query);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        final requests = registry.requests.where((r) => r.$2 == 'search');
        expect(requests, hasLength(declared ? 1 : 0));
        if (declared) {
          expect(requests.single.$1, 'sample.one');
          expect(requests.single.$3['query'], query);
        }
        await tester.enterText(
          find.byType(TextField).first,
          'https://example.org.attacker.test/post/2a_7b',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(
          registry.requests.where((r) => r.$2 == 'search'),
          hasLength(declared ? 1 : 0),
        );
      },
    );
  }
}
