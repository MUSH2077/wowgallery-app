import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/app/app.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/localization.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/preferences.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/settings_template.dart';
import 'package:wowgallery/features/source_host/host_settings.dart';
import 'package:wowgallery/features/source_host/plugin_manager.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'source_host_test.dart'
    show FixtureRegistry, fixture, fixtureContentPackage;

class FoundationRegistry extends FixtureRegistry {
  FoundationRegistry(super.store, this.container)
    : super(
        bundled: {'sample': fixtureContentPackage(localization: _catalog)},
      ) {
    messageCatalogs['sample'] = _catalog;
  }
  static PluginLocalization get _catalog => PluginLocalization.fromJson({
    'defaultLocale': 'zh-Hans',
    'locales': {
      'zh-Hans': {
        'home': '推荐',
        'discover': '发现',
        'settings': '此来源设置',
        'login': '授权',
        'user': '用户名',
      },
      'en': {
        'home': 'Recommended',
        'discover': 'Discover',
        'settings': 'Source settings',
        'login': 'Authorize source',
        'user': 'Username',
      },
    },
  });
  final ProviderContainer container;
  bool emptyFirstPage = false;
  final requests = <AssetRef>[];
  @override
  String Function() get uiLocale =>
      () => uiLocaleCode(container.read(effectiveLocaleProvider));
  @override
  bool Function() get dataSaver =>
      () => container.read(localPreferencesProvider).dataSaver;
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
    if (operation == 'describe') {
      for (final tab in value['navigation']['destinations'] as List) {
        tab['labelKey'] = tab['id'];
      }
    } else if (emptyFirstPage &&
        operation == 'browse' &&
        parameters['cursor'] == null) {
      value['items'] = [];
    }
    return value;
  }

  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) async {
    requests.add(ref);
    throw const FileSystemException('fixture image');
  }
}

void main() {
  testWidgets(
    'repository form owns its controller through the closing animation',
    (tester) async {
      final registry = await fixture();
      await registry.store.preferences.setStringList(
        'wowgallery_plugin_repositories_v1',
        [],
      );
      HostStrings.locale = const Locale('en');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(
              registry.store.preferences,
            ),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(home: PluginManager()),
        ),
      );
      await tester.pumpAndSettle();
      final enable = find.text('Enable official extensions');
      await tester.ensureVisible(enable);
      await tester.tap(enable);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Enable and check'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        registry.store.preferences.getStringList(
          'wowgallery_plugin_repositories_v1',
        ),
        isEmpty,
      );
      await tester.tap(find.byTooltip('Add repository'));
      // The manager stays busy while its modal is open, so its progress bar
      // deliberately keeps animating. Advance only the dialog transition.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.byType(TextField),
        'http://127.0.0.1/index.json',
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsFormDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  Future<(ProviderContainer, FoundationRegistry)> setup({
    bool saving = true,
  }) async {
    final base = await fixture();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(base.store.preferences),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(localPreferencesProvider.notifier)
        .update(
          container
              .read(localPreferencesProvider)
              .copyWith(localePreference: 'zh-Hans', dataSaver: saving),
        );
    final registry = FoundationRegistry(base.store, container);
    await registry.store.save(
      registry.store.find('sample.one').copyWith(name: '用户的原名', navigation: {}),
    );
    return (container, registry);
  }

  testWidgets(
    'root language switch preserves browser state, source identity and request count, then survives restart',
    (tester) async {
      final (preferences, registry) = await setup();
      final router = GoRouter(
        initialLocation: '/sources/sample.one',
        routes: [
          GoRoute(
            path: '/sources/:instance',
            builder: (_, __) => const SourceBrowser(instanceId: 'sample.one'),
          ),
        ],
      );
      addTearDown(router.dispose);
      final container = ProviderContainer(
        parent: preferences,
        overrides: [
          routerProvider.overrideWithValue(router),
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const WowGalleryApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('推荐'), findsWidgets);
      final state = tester.state(find.byType(SourceBrowser));
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView).first)
          .controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent.clamp(0, 100));
      await tester.pumpAndSettle();
      final offset = scroll.offset;
      final calls = List.of(registry.calls);
      final proxy = preferences.read(localPreferencesProvider).manualProxyHost;
      await preferences
          .read(localPreferencesProvider.notifier)
          .update(
            preferences
                .read(localPreferencesProvider)
                .copyWith(localePreference: 'en'),
          );
      await tester.pumpAndSettle();
      expect(find.text('Recommended'), findsWidgets);
      expect(tester.state(find.byType(SourceBrowser)), same(state));
      expect(scroll.offset, offset);
      expect(registry.calls, calls);
      expect(registry.store.find('sample.one').name, '用户的原名');
      expect(
        await container.read(sourceRegistryProvider.future),
        same(registry),
      );
      expect(container.read(routerProvider), same(router));
      expect(preferences.read(localPreferencesProvider).manualProxyHost, proxy);
      final restarted = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            registry.store.preferences,
          ),
        ],
      );
      addTearDown(restarted.dispose);
      expect(restarted.read(localPreferencesProvider).localePreference, 'en');
      expect(restarted.read(localPreferencesProvider).dataSaver, true);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      preferences.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'language switch keeps the authorization draft and updates a dialog opened in English',
    (tester) async {
      final (preferences, registry) = await setup();
      await preferences
          .read(localPreferencesProvider.notifier)
          .update(
            preferences
                .read(localPreferencesProvider)
                .copyWith(localePreference: 'en'),
          );
      final form = <String, dynamic>{
        'label': '授权',
        'labelKey': 'login',
        'fields': [
          {'key': 'username', 'label': '用户名', 'labelKey': 'user'},
        ],
      };
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: FilledButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => SettingsFormDialog(
                    title: '授权',
                    fields: jsonMaps(form['fields']),
                    submitLabel: 'Sign in',
                    present: () => registry.presentUi('sample.one', form),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      final container = ProviderContainer(
        parent: preferences,
        overrides: [routerProvider.overrideWithValue(router)],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const WowGalleryApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Username'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'my-original-draft');
      final state = tester.state(find.byType(SettingsFormDialog));
      await preferences
          .read(localPreferencesProvider.notifier)
          .update(
            preferences
                .read(localPreferencesProvider)
                .copyWith(localePreference: 'zh-Hans'),
          );
      await tester.pumpAndSettle();
      expect(find.text('用户名'), findsOneWidget);
      expect(find.text('登录'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'my-original-draft',
      );
      expect(tester.state(find.byType(SettingsFormDialog)), same(state));
      expect(registry.calls, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'host navigation and appearance fit both languages, three themes, orientations and 200 percent text',
    (tester) async {
      final (container, _) = await setup();
      addTearDown(() => tester.view.resetPhysicalSize());
      addTearDown(() => tester.view.resetDevicePixelRatio());
      tester.view.devicePixelRatio = 1;
      for (final code in ['zh', 'en']) {
        HostStrings.locale = Locale(code);
        for (final theme in [
          buildLightTheme(),
          buildDarkTheme(),
          buildDarkTheme(amoled: true),
        ]) {
          for (final size in [const Size(390, 844), const Size(844, 390)]) {
            tester.view.physicalSize = size;
            for (final scale in [1.0, 2.0]) {
              for (final section in [
                null,
                HostSettingsSection.appearance,
                HostSettingsSection.downloads,
              ]) {
                await tester.pumpWidget(
                  UncontrolledProviderScope(
                    container: container,
                    child: MaterialApp(
                      locale: Locale(code),
                      localizationsDelegates:
                          AppLocalizations.localizationsDelegates,
                      supportedLocales: AppLocalizations.supportedLocales,
                      theme: theme,
                      builder: (context, child) => MediaQuery(
                        data: MediaQuery.of(
                          context,
                        ).copyWith(textScaler: TextScaler.linear(scale)),
                        child: child!,
                      ),
                      home: HostSettings(section: section),
                    ),
                  ),
                );
                await tester.pumpAndSettle();
                expect(
                  tester.takeException(),
                  isNull,
                  reason: '$code ${theme.brightness} $size $scale $section',
                );
              }
            }
          }
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  for (final saving in [false, true]) {
    testWidgets(
      'data saver $saving controls empty-page preloading and keeps explicit load more',
      (tester) async {
        final (container, registry) = await setup(saving: saving);
        registry.emptyFirstPage = true;
        HostStrings.locale = const Locale('zh');
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: ProviderScope(
              overrides: [
                sourceRegistryProvider.overrideWith((ref) async => registry),
              ],
              child: const MaterialApp(
                home: SourceBrowser(instanceId: 'sample.one'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          registry.calls.where((v) => v == 'browse').length,
          saving ? 1 : 2,
        );
        if (saving) {
          await tester.tap(find.text('加载更多'));
          await tester.pumpAndSettle();
          expect(registry.calls.where((v) => v == 'browse').length, 2);
          expect(find.text('home Work 10'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'data saver $saving controls adjacent image fetch without reducing explicit quality',
      (tester) async {
        final (container, registry) = await setup(saving: saving);
        final work = SourceWork.fromJson('sample.one', {
          'id': 'work',
          'assets': [
            for (var i = 0; i < 3; i++)
              {
                'id': '$i',
                'type': 'image',
                'qualities': ['original', 'large'],
              },
          ],
        });
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: ProviderScope(
              overrides: [
                sourceRegistryProvider.overrideWith((ref) async => registry),
              ],
              child: MaterialApp(home: SourceMediaViewer(registry, work, 1)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          registry.requests.map((v) => v.id).toSet(),
          saving ? {'1'} : {'0', '1', '2'},
        );
        expect(registry.requests.map((v) => v.quality).toSet(), {'large'});
        expect(tester.takeException(), isNull);
      },
    );
  }
}
