import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_bottom_bar_resolver.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_default_home_settings.dart';
import 'package:wowgallery/features/source_host/surface/source_surface_host.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_bottom_bar_policy.dart';
import 'package:wowgallery/plugins/source_capability_policy.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

import 'source_host_test.dart' show FixtureRegistry;

Map<String, dynamic> _declarativeSourceJson({bool withSurface = true}) => {
  'operations': [
    'browse',
    'search',
    'getWork',
    'resolveMedia',
    if (withSurface) ...['renderSurface', 'onAction'],
  ],
  'entries': [
    {'id': 'home', 'label': '画廊'},
    {'id': 'popular', 'label': '热门'},
    if (withSurface) {'id': 'guide', 'label': '分类导览', 'surfaceId': 'eh_guide'},
  ],
  'navigation': {
    'startDestination': 'home',
    'destinations': [
      {
        'id': 'home',
        'label': '画廊',
        'kind': 'browse',
        'section': 'browse',
        'icon': 'explore',
        'entries': ['home', 'popular'],
      },
      if (withSurface)
        {
          'id': 'guide',
          'label': '导览',
          'kind': 'browse',
          'section': 'browse',
          'icon': 'dashboard',
          'entries': ['guide'],
        },
      {'id': 'settings', 'label': '设置', 'kind': 'settings', 'icon': 'settings'},
    ],
  },
  'presentation': {
    if (withSurface) 'surfaces': {'guide': 'eh_guide'},
  },
};

class _SurfaceFixtureRegistry extends FixtureRegistry {
  _SurfaceFixtureRegistry(super.store, this._rawJson);

  final Map<String, dynamic> _rawJson;
  int browseCalls = 0;
  int surfaceCalls = 0;

  @override
  Future<SourceDescription> rawSpecification(
    String instanceId, {
    PluginCancellation? cancellation,
    Duration? timeout,
  }) async => SourceDescription.fromJson(_rawJson);

  @override
  Future<SourceDescription> rawLocalSpecification(
    String instanceId, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson(_rawJson);

  @override
  Future<SourceDescription> specification(
    String instanceId, {
    PluginCancellation? cancellation,
    Duration? timeout,
  }) async {
    final raw = SourceDescription.fromJson(_rawJson);
    return SourceDescription.fromJson(
      SourceCapabilityProjector.projectRawJson(
        _rawJson,
        raw,
        capabilityPolicies.policyFor(instanceId),
      ),
    );
  }

  @override
  Future<SourceDescription> localSpecification(
    String instanceId, {
    PluginCancellation? cancellation,
  }) async => specification(instanceId, cancellation: cancellation);

  @override
  Future<SourceDescription> descriptionFor(
    String instanceId, {
    PluginCancellation? cancellation,
    Duration? timeout,
  }) async => specification(instanceId, cancellation: cancellation);

  @override
  SourceDescription? cachedRawDescription(String instanceId) =>
      SourceDescription.fromJson(_rawJson);

  @override
  SourceDescription? cachedDescription(String instanceId) {
    final raw = SourceDescription.fromJson(_rawJson);
    return SourceDescription.fromJson(
      SourceCapabilityProjector.projectRawJson(
        _rawJson,
        raw,
        capabilityPolicies.policyFor(instanceId),
      ),
    );
  }

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
    bool background = false,
    Duration? timeout,
    bool bypassPolicy = false,
  }) async {
    if (operation == 'browse') browseCalls++;
    if (operation == 'renderSurface') {
      surfaceCalls++;
      return {
        'schemaVersion': 1,
        'title': '分类导览',
        'state': {},
        'layout': {
          'refreshable': false,
          'body': [
            {
              'type': 'hero_header',
              'title': '声明式首页已加载',
              'subtitle': '来自 renderSurface',
            },
          ],
        },
      };
    }
    return {'items': <dynamic>[]};
  }
}

Future<SourceStore> _makeStore(Map<String, dynamic> config) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = SourceStore(
    prefs,
    SourceSecrets(
      read: (_) async => null,
      write: (_, __) async {},
      delete: (_) async {},
    ),
  );
  await store.save(
    SourceInstance(
      id: 'eh.1',
      pluginId: 'e-hentai',
      name: 'E-Hentai',
      config: config,
    ),
  );
  return store;
}

void main() {
  group('Default home helpers', () {
    test(
      'resolveDeclaredSurfaces extracts entry and presentation surfaces',
      () {
        final desc = SourceDescription.fromJson(_declarativeSourceJson());
        final surfaces = resolveDeclaredSurfaces(desc);
        expect(surfaces, hasLength(1));
        expect(surfaces.first.surfaceId, 'eh_guide');
        expect(surfaces.first.label, '分类导览');
        expect(surfaces.first.entryId, 'guide');
        expect(surfaces.first.destinationId, 'guide');

        final none = SourceDescription.fromJson(
          _declarativeSourceJson(withSurface: false),
        );
        expect(resolveDeclaredSurfaces(none), isEmpty);
      },
    );

    test('SourceStartHomeConfig round-trips and clears unset keys', () {
      const cfg = SourceStartHomeConfig(
        surfaceId: 'eh_guide',
        entryId: 'guide',
        destinationId: 'guide',
      );
      final saved = cfg.applyToConfig({'other': 1, 'startDestination': 'home'});
      expect(saved['startSurface'], 'eh_guide');
      expect(saved['startEntry'], 'guide');
      expect(saved['startDestination'], 'guide');
      expect(saved['other'], 1);

      final cleared = const SourceStartHomeConfig().applyToConfig(saved);
      expect(cleared.containsKey('startSurface'), isFalse);
      expect(cleared.containsKey('startEntry'), isFalse);
      expect(cleared.containsKey('startDestination'), isFalse);
      expect(cleared['other'], 1);
    });

    test('resolveStartHome falls back cleanly when target is disabled', () {
      final raw = SourceDescription.fromJson(_declarativeSourceJson());
      final noSurface = SourceDescription.fromJson(
        _declarativeSourceJson(withSurface: false),
      );
      const cfg = SourceStartHomeConfig(
        surfaceId: 'eh_guide',
        entryId: 'guide',
        destinationId: 'guide',
      );
      expect(resolveStartHome(raw, cfg).surfaceId, 'eh_guide');
      expect(resolveStartHome(noSurface, cfg).isEmpty, isTrue);
    });

    test('matchSelectedTabId prioritizes configuredStartSurface/Entry', () {
      final desc = SourceDescription.fromJson(_declarativeSourceJson());
      final bar = SourceBottomBarResolver.resolve(
        desc,
        SourceBottomBarConfig(
          customized: true,
          slots: [
            SourceBottomBarSlot.destination('home'),
            SourceBottomBarSlot.destination('guide'),
            SourceBottomBarSlot.section('settings'),
          ],
        ),
      );
      final selected = SourceBottomBarResolver.matchSelectedTabId(
        tabs: bar.tabs,
        description: desc,
        configuredStartSurface: 'eh_guide',
      );
      expect(selected, 'dst:guide');
    });
  });

  group('SourceDefaultHomeSettings widget', () {
    testWidgets(
      'shows declarative surface option and persists selection into config',
      (tester) async {
        final store = await _makeStore({});
        final registry = _SurfaceFixtureRegistry(
          store,
          _declarativeSourceJson(),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((_) async => registry),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('zh'),
              home: Scaffold(body: SourceDefaultHomeSettings(registry, 'eh.1')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final surfaceOption = find.byKey(
          const ValueKey('default-home-option:surface:eh_guide'),
        );
        expect(surfaceOption, findsOneWidget);
        expect(find.text('声明式页面'), findsWidgets);

        await tester.tap(surfaceOption);
        await tester.pumpAndSettle();

        final saved = store.find('eh.1').config;
        expect(saved['startSurface'], 'eh_guide');
        expect(saved['startEntry'], 'guide');
        expect(saved['startDestination'], 'guide');

        await tester.tap(
          find.byKey(const ValueKey('default-home-option:auto')),
        );
        await tester.pumpAndSettle();
        expect(store.find('eh.1').config.containsKey('startSurface'), isFalse);
      },
    );

    testWidgets('renders cleanly at 360dp width and 2.0x text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = await _makeStore({'startSurface': 'eh_guide'});
      final registry = _SurfaceFixtureRegistry(store, _declarativeSourceJson());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 640),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: SourceDefaultHomeSettings(registry, 'eh.1'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows info banner when plugin declares no surfaces', (
      tester,
    ) async {
      final store = await _makeStore({});
      final registry = _SurfaceFixtureRegistry(
        store,
        _declarativeSourceJson(withSurface: false),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(body: SourceDefaultHomeSettings(registry, 'eh.1')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('renderSurface'), findsOneWidget);
    });

    testWidgets('disables declarative surface when renderSurface is disabled', (
      tester,
    ) async {
      final store = await _makeStore({});
      final registry = _SurfaceFixtureRegistry(store, _declarativeSourceJson());
      await registry.capabilityPolicies.setPolicy(
        'eh.1',
        const SourceCapabilityPolicy(disabledOperations: {'renderSurface'}),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(body: SourceDefaultHomeSettings(registry, 'eh.1')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tile = tester.widget<ListTile>(
        find.byKey(const ValueKey('default-home-option:surface:eh_guide')),
      );
      expect(tile.enabled, isFalse);
      expect(find.textContaining('已被能力策略禁用'), findsOneWidget);
    });
  });

  group('SourceBrowser integration', () {
    testWidgets(
      'opens configured declarative surface as default home without calling browse',
      (tester) async {
        final store = await _makeStore({'startSurface': 'eh_guide'});
        final registry = _SurfaceFixtureRegistry(
          store,
          _declarativeSourceJson(),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((_) async => registry),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('zh'),
              home: SourceBrowser(
                instanceId: 'eh.1',
                defaultEntry: true,
                initialDescription: SourceDescription.fromJson(
                  _declarativeSourceJson(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('声明式首页已加载'), findsOneWidget);
        expect(registry.surfaceCalls, greaterThanOrEqualTo(1));
        expect(registry.browseCalls, 0);
      },
    );
  });
}
