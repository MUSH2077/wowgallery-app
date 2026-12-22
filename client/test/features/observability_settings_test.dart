import 'package:flutter/material.dart';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/diagnostics_settings.dart';
import 'package:wowgallery/features/source_host/settings_search.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/settings_search_catalog.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/core/host_diagnostics.dart';
import 'source_host_test.dart' show FixtureRegistry;

class CachedSettingsRegistry extends FixtureRegistry {
  CachedSettingsRegistry(super.store);
  SourceDescription? declaration;
  @override
  SourceDescription? cachedDescription(String id) => declaration;
}

Future<void> show(
  WidgetTester tester,
  FixtureRegistry r,
  Widget child, {
  bool settle = true,
}) async {
  tester.view.physicalSize = const Size(320, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sourceRegistryProvider.overrideWith((_) async => r),
        sharedPreferencesProvider.overrideWithValue(r.store.preferences),
      ],
      child: MaterialApp(
        builder: (_, child) => MediaQuery(
          data: MediaQueryData(
            size: const Size(320, 1000),
            textScaler: TextScaler.linear(2),
          ),
          child: child!,
        ),
        home: child,
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  Future<CachedSettingsRegistry> registry({
    Map<String, Object> initial = const {},
  }) async {
    SharedPreferences.setMockInitialValues(initial);
    final result = CachedSettingsRegistry(
      SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      ),
    );
    await result.store.save(
      const SourceInstance(
        id: 'sample.one',
        pluginId: 'sample',
        name: 'Sample',
      ),
    );
    addTearDown(result.disposeCache);
    return result;
  }

  setUp(() => HostStrings.locale = const Locale('en'));
  tearDown(() => HostStrings.locale = const Locale('zh'));
  testWidgets(
    'folded versions are lazy and a broken package produces a retryable error',
    (tester) async {
      final r = await registry(
        initial: {
          PluginPackages.installedKey: jsonEncode({
            'broken': {'path': '../outside', 'digest': 'invalid'},
          }),
        },
      );
      await show(tester, r, const DiagnosticsSettings());
      expect(tester.takeException(), isNull);
      expect(find.byType(SourceFailure), findsNothing);
      await tester.scrollUntilVisible(find.text('Versions'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Versions'));
      await tester.pumpAndSettle();
      expect(find.byType(SourceFailure), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(r.calls, isEmpty);
    },
  );
  testWidgets(
    'diagnostic filters and frame controls work at 320dp and large text',
    (tester) async {
      final r = await registry();
      await show(tester, r, const DiagnosticsSettings());
      await tester.tap(find.byKey(const ValueKey('diagnostics-enabled')));
      await tester.pumpAndSettle();
      expect(r.diagnostics.enabled, true);
      r.diagnostics.end(
        r.diagnostics.begin('sample.one', 'browse', DiagnosticPhase.operation),
        DiagnosticOutcome.success,
        cacheHit: true,
      );
      r.diagnostics.end(
        r.diagnostics.begin('sample.one', 'search', DiagnosticPhase.operation),
        DiagnosticOutcome.network,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Operation'), 200);
      final operation = find.ancestor(
        of: find.text('Operation'),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      await tester.pumpAndSettle();
      await tester.tap(operation);
      await tester.pumpAndSettle();
      await tester.tap(find.text('browse').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.textContaining('Samples: 1'), -200);
      await tester.pumpAndSettle();
      expect(find.textContaining('Samples: 1'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Local frame recording'), 200);
      await tester.tap(find.text('Local frame recording'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Start recording'), 200);
      await tester.tap(find.text('Start recording'));
      await tester.pumpAndSettle();
      final stop = find.widgetWithText(TextButton, 'Stop recording');
      expect(tester.widget<TextButton>(stop).onPressed, isNotNull);
      await tester.ensureVisible(stop);
      await tester.pumpAndSettle();
      await tester.tap(stop);
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(stop).onPressed, isNull);
      expect(r.calls, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
  test('specific download controls have bilingual search references', () {
    final terms = bilingualSettingsTerms([
      for (final key in hostSettingsSearchKeys['downloads']!) ht(key),
    ]);
    expect(terms, contains('concurrent downloads'));
    expect(terms, contains('同时下载数量'));
    expect(terms, contains('下载文件名'));
  });
  testWidgets(
    'plugin fields use their own bilingual catalog without inspecting sources',
    (tester) async {
      final r = await registry(
        initial: {
          PluginPackages.installedKey: jsonEncode({
            'sample': {'path': 'synthetic-only', 'enabled': true},
          }),
        },
      );
      r.messageCatalogs['sample'] = PluginLocalization.fromJson({
        'locales': {
          'en': {'canvas': 'Canvas background'},
          'zh-Hans': {'canvas': '画布背景'},
        },
      });
      r.declaration = SourceDescription.fromJson({
        'settings': [
          {
            'key': 'canvas',
            'label': '画布背景',
            'labelKey': 'canvas',
            'group': 'content',
          },
        ],
      });
      await show(tester, r, const SettingsSearchScreen([]));
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'Canvas background',
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(
            const ValueKey('settings-result:sample.one:field:canvas'),
          ),
          matching: find.text('Canvas background'),
        ),
        findsOneWidget,
      );
      expect(r.calls, isEmpty);
    },
  );
  testWidgets('diagnostics starts off without source reads', (tester) async {
    final r = await registry();
    await show(tester, r, const DiagnosticsSettings());
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('diagnostics-enabled')),
          )
          .value,
      false,
    );
    expect(r.diagnostics.events, isEmpty);
    expect(r.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'capability index preserves unknown declarations without scanning sources',
    (tester) async {
      final r = await registry();
      await show(tester, r, const PluginCapabilityIndex());
      await tester.ensureVisible(find.text('Sample'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sample'));
      await tester.pumpAndSettle();
      expect(
        find.text('No current declaration; open the source to inspect'),
        findsOneWidget,
      );
      expect(r.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'English labels can be found in Chinese and open the existing target',
    (tester) async {
      final r = await registry();
      await show(
        tester,
        r,
        SettingsSearchScreen([
          SettingsSearchDestination(
            'Appearance & theme',
            'Theme',
            Icons.palette,
            (_) => const Scaffold(body: Text('Existing settings page')),
          ),
        ]),
      );
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        '主题',
      );
      await tester.pumpAndSettle();
      expect(find.text('Appearance & theme'), findsOneWidget);
      await tester.tap(find.text('Appearance & theme'));
      await tester.pumpAndSettle();
      expect(find.text('Existing settings page'), findsOneWidget);
      expect(r.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
