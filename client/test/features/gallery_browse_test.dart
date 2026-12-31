import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'source_host_test.dart' show FixtureRegistry;

void main() {
  testWidgets(
    'unified options change presentation without reloading the feed',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      );
      await store.save(
        const SourceInstance(
          id: 'fixture',
          pluginId: 'sample',
          name: 'Gallery',
        ),
      );
      final registry = FixtureRegistry(store);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(
              await SharedPreferences.getInstance(),
            ),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(home: SourceBrowser(instanceId: 'fixture')),
        ),
      );
      await tester.pumpAndSettle();
      final loads = registry.calls.where((call) => call == 'browse').length;
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      expect(find.text('筛选'), findsOneWidget);
      // This fixture has filters and display choices, but no sort options.
      expect(find.text('排序'), findsNothing);
      expect(find.byType(Tab), findsNWidgets(2));
      await tester.tap(find.text('显示'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('display-setting:layout')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('列表'));
      await tester.pumpAndSettle();
      expect(registry.gallery.display('fixture')['layout'], 'list');
      await tester.tap(find.byKey(const ValueKey('display-setting:layout')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('帖子流'));
      await tester.pumpAndSettle();
      expect(registry.gallery.display('fixture')['layout'], 'post');
      expect(registry.calls.where((call) => call == 'browse').length, loads);
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
