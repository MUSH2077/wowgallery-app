import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'source_host_test.dart' show fixture;

void main() {
  testWidgets(
    'source navigation has stable host sections instead of plugin columns',
    (tester) async {
      final registry = await fixture();
      final description = SourceDescription.fromJson({
        'entries': [
          {'id': 'home'},
          {'id': 'ranking'},
        ],
        'navigation': {
          'destinations': [
            {
              'id': 'home',
              'label': 'Feed',
              'entries': ['home'],
            },
            {
              'id': 'ranking',
              'label': 'Ranking',
              'entries': ['ranking'],
            },
            {
              'id': 'saved',
              'section': 'personal',
              'label': 'Saved',
              'entries': ['favorites'],
            },
          ],
        },
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: SourceScaffold(
              instanceId: 'sample.one',
              description: description,
              title: 'Example',
              body: const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<NavigationDestination>(
              find.descendant(
                of: find.byType(NavigationBar),
                matching: find.byType(NavigationDestination),
              ),
            )
            .map((d) => d.label),
        ['浏览', '动态', '个人', '本地', '设置'],
      );
      expect(tester.takeException(), isNull);
    },
  );
}
