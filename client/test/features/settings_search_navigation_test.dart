import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/preferences.dart';
import 'package:wowgallery/features/source_host/host_settings.dart';
import 'package:wowgallery/features/source_host/settings_search.dart';
import 'package:wowgallery/features/source_host/settings_template.dart';
import 'package:wowgallery/features/source_host/settings_location.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/source_settings.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/video_state.dart';
import 'package:wowgallery/plugins/reader_progress.dart';
import 'source_host_test.dart' show FixtureRegistry;

class SearchMetadataRegistry extends FixtureRegistry {
  SearchMetadataRegistry(super.store);
  final descriptions = <String, SourceDescription>{};
  final fields = <String, List<Map<String, dynamic>>>{};
  CreatorLibraryStore? ownedLibrary;
  @override
  Future<CreatorLibraryStore> get creatorLibrary =>
      ownedLibrary == null ? super.creatorLibrary : Future.value(ownedLibrary);
  @override
  SourceDescription? cachedDescription(String id) =>
      descriptions[id] ?? super.cachedDescription(id);
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'describe' && fields.containsKey(id)) {
      calls.add(operation);
      return {
        'settings': fields[id],
        'auth': {'kind': 'none'},
      };
    }
    return super.call(id, operation, parameters, cancellation: cancellation);
  }
}

class SearchCreatorLibrary extends CreatorLibraryStore {
  SearchCreatorLibrary() : super(Directory.systemTemp);
  @override
  Map<String, dynamic> get settings => const {
    'mappingProvider': 'sample.pending',
  };
}

class SearchMetadataStore extends SourceStore {
  SearchMetadataStore(super.preferences, super.secrets);
  bool forbidHistory = false;
  @override
  List<SourceInstance> get instances {
    if (forbidHistory) {
      throw StateError('Search must not read query history overlays');
    }
    return super.instances;
  }
}

class DeferredLocalRuntime extends PluginRuntime {
  final started = Completer<void>();
  final gate = Completer<void>();
  int executions = 0;
  Future<void> Function()? beforeReturn;
  @override
  Future<Object?> execute({
    required String source,
    required Map<String, dynamic> request,
    required PluginHostCall host,
    void Function()? onCancel,
    PluginCancellation? cancellation,
  }) async {
    executions++;
    expect(request['validateOnly'], true);
    expect(request['operation'], 'describe');
    if (!started.isCompleted) started.complete();
    await gate.future;
    await beforeReturn?.call();
    return {
      'settings': [
        {'key': 'canvas', 'label': 'Canvas background', 'group': 'content'},
      ],
      'auth': {'kind': 'none'},
    };
  }
}

Future<SearchMetadataRegistry> searchFixture({
  VoidCallback? readSecret,
  Future<String?> Function(String)? secretReader,
}) async {
  SharedPreferences.setMockInitialValues({});
  final result = SearchMetadataRegistry(
    SearchMetadataStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (key) async {
          readSecret?.call();
          if (secretReader != null) return secretReader(key);
          return null;
        },
        write: (_, __) async {},
        delete: (_) async {},
      ),
    ),
  );
  addTearDown(result.disposeLibraryFixture);
  return result;
}

Future<void> mountSearch(
  WidgetTester tester,
  SourceRegistry registry,
  Widget home, {
  ValueNotifier<Locale>? locale,
}) async {
  tester.view.physicalSize = const Size(320, 720);
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
  tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetViewPadding);
  Widget application(Locale value) {
    HostStrings.locale = value;
    return MaterialApp(
      locale: value,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(2)),
        child: child!,
      ),
      home: home,
    );
  }

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sourceRegistryProvider.overrideWith((_) async => registry),
        sharedPreferencesProvider.overrideWithValue(registry.store.preferences),
      ],
      child: locale == null
          ? application(const Locale('en'))
          : ValueListenableBuilder<Locale>(
              valueListenable: locale,
              builder: (_, value, __) => application(value),
            ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> waitForLocalSettings(WidgetTester tester) async {
  final timer = Stopwatch()..start();
  while (find.byType(CircularProgressIndicator).evaluate().isNotEmpty &&
      timer.elapsed < const Duration(seconds: 10)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(find.byType(CircularProgressIndicator), findsNothing);
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 2),
  );
}

void main() {
  late bool hitPolicy;
  setUp(() {
    hitPolicy = WidgetController.hitTestWarningShouldBeFatal;
    WidgetController.hitTestWarningShouldBeFatal = true;
  });
  tearDown(() {
    HostStrings.locale = const Locale('zh');
    WidgetController.hitTestWarningShouldBeFatal = hitPolicy;
  });
  for (final change in ['renewal', 'account', 'config', 'repeated renewal']) {
    testWidgets('uncached local declaration isolates $change', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      );
      const source = SourceInstance(
        id: 'sample.one',
        pluginId: 'sample',
        name: 'Instance one',
      );
      await store.save(source);
      final runtime = DeferredLocalRuntime();
      addTearDown(() {
        if (!runtime.gate.isCompleted) runtime.gate.complete();
      });
      final registry = SourceRegistry(
        store,
        PluginPackages(
          Directory.systemTemp,
          store.preferences,
          bundled: {
            'sample': SourcePackage(
              PluginManifest.fromJson({
                'id': 'sample',
                'name': 'Sample',
                'version': '1.0.0',
                'sdkMajor': 1,
                'publisher': 'test',
              }),
              'synthetic',
            ),
          },
          validate: (_) async {},
        ),
        SourceHostBridge(store, platformCall: (_, __, ___, ____) async => null),
        PlatformSourceBridge(store),
        runtime: runtime,
        useHostPersistence: false,
      );
      addTearDown(registry.disposeCache);
      addTearDown(registry.gallery.dispose);
      if (change == 'repeated renewal') {
        runtime.beforeReturn = () => store.secrets.write(
          source.id,
          'token',
          'synthetic-${runtime.executions}',
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      // Mounting starts the real coordinator's uncached local declaration.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
            sharedPreferencesProvider.overrideWithValue(store.preferences),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: const SettingsLocation(
              target: 'field:canvas',
              child: SourceSettings(
                'sample.one',
                section: 'content',
                localMetadataOnly: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(runtime.started.isCompleted, true);
      expect(registry.cachedDescription(source.id), isNull);
      if (change == 'account') {
        await registry.invalidateAccount(source.id);
      } else if (change == 'config') {
        await store.save(
          store.find(source.id).copyWith(config: {'canvas': 'changed'}),
        );
      } else if (change == 'renewal') {
        await store.secrets.write(source.id, 'token', 'synthetic-renewal');
      }
      runtime.gate.complete();
      await waitForLocalSettings(tester);
      expect(
        find.byKey(const ValueKey('settings-target:field:canvas')),
        change == 'renewal' ? findsOneWidget : findsNothing,
        reason: find
            .byType(SourceFailure)
            .evaluate()
            .map((element) => (element.widget as SourceFailure).error)
            .join('; '),
      );
      expect(runtime.executions, change.contains('renewal') ? 2 : 1);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'mapping provider search keeps an unloaded selection without describing sources',
    (tester) async {
      final registry = await searchFixture();
      final library = SearchCreatorLibrary();
      addTearDown(library.dispose);
      registry.ownedLibrary = library;
      await registry.store.save(
        const SourceInstance(
          id: 'sample.pending',
          pluginId: 'sample',
          name: 'Pending mapping site',
        ),
      );
      await mountSearch(tester, registry, const HostSettings());
      await tester.tap(find.byTooltip(ht('hOpsSettingsSearch')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'mapping provider',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings-result:app.mappingProvider')),
      );
      await tester.pumpAndSettle();
      expect(
        find
            .byKey(const ValueKey('settings-target:app.mappingProvider'))
            .hitTestable(),
        findsOneWidget,
      );
      expect(find.text('Pending mapping site'), findsOneWidget);
      expect(find.text(ht('hMixedPendingConfirmation')), findsOneWidget);
      expect(library.settings['mappingProvider'], 'sample.pending');
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets('diagnostic search locates collection without enabling it', (
    tester,
  ) async {
    final registry = await searchFixture();
    await mountSearch(tester, registry, const HostSettings());
    await tester.tap(find.byTooltip(ht('hOpsSettingsSearch')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('settings-search-query')),
      ht('hOpsDiagnosticsOn'),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('settings-result:app.diagnostics')),
    );
    await tester.pumpAndSettle();
    final control = find.byKey(const ValueKey('diagnostics-enabled'));
    expect(control.hitTestable(), findsOneWidget);
    expect(tester.widget<SwitchListTile>(control).value, false);
    expect(registry.diagnostics.enabled, false);
    expect(registry.calls, isEmpty);
  });
  for (final changeAccount in [false, true]) {
    testWidgets(
      'an in-flight local settings load ${changeAccount ? 'rejects an account change' : 'accepts credential renewal in the same account'}',
      (tester) async {
        final gate = Completer<String?>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete(null);
        });
        final started = Completer<void>();
        final registry = await searchFixture(
          secretReader: (key) {
            if (!key.endsWith(':accountName')) return Future.value(null);
            if (!started.isCompleted) started.complete();
            return gate.future;
          },
        );
        const source = SourceInstance(
          id: 'sample.one',
          pluginId: 'sample',
          name: 'Instance one',
        );
        await registry.store.save(source);
        registry.descriptions[source.id] = SourceDescription.fromJson({
          'settings': [
            {'key': 'canvas', 'label': 'Canvas background', 'group': 'content'},
          ],
        });
        await mountSearch(tester, registry, const SettingsSearchScreen([]));
        await tester.enterText(
          find.byKey(const ValueKey('settings-search-query')),
          'canvas',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('settings-result:sample.one:field:canvas')),
        );
        await tester.pump();
        await tester.pump();
        expect(started.isCompleted, true);
        if (changeAccount) {
          await registry.invalidateAccount(source.id);
        } else {
          await registry.store.secrets.write(
            source.id,
            'token',
            'synthetic-renewal',
          );
        }
        gate.complete(null);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings-target:field:canvas')),
          changeAccount ? findsNothing : findsOneWidget,
        );
        expect(registry.calls, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('unknown plugin fields keep the original group entry', (
    tester,
  ) async {
    final registry = await searchFixture();
    await registry.store.save(
      const SourceInstance(
        id: 'sample.one',
        pluginId: 'sample',
        name: 'Instance one',
      ),
    );
    registry.descriptions['sample.one'] = SourceDescription.fromJson({
      'settings': [
        {
          'key': 'future',
          'label': 'Future matrix',
          'type': 'future-matrix',
          'group': 'future-group',
        },
      ],
    });
    await mountSearch(tester, registry, const SettingsSearchScreen([]));
    await tester.enterText(
      find.byKey(const ValueKey('settings-search-query')),
      'Future matrix',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-result:sample.one:field:future')),
      findsNothing,
    );
    final original = find.widgetWithText(
      SettingsMenuTile,
      ht('hOtherSiteSettings373'),
    );
    expect(original, findsOneWidget);
    await tester.tap(original);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SourceSettings>(find.byType(SourceSettings)).section,
      'plugin',
    );
    expect(registry.calls, isEmpty);
  });
  testWidgets(
    'returning from an instance field keeps the result position and query',
    (tester) async {
      final registry = await searchFixture();
      for (var i = 0; i < 10; i++) {
        final id = 'sample.$i';
        await registry.store.save(
          SourceInstance(id: id, pluginId: 'sample', name: 'Instance $i'),
        );
        registry.descriptions[id] = SourceDescription.fromJson({
          'settings': [
            {'key': 'canvas', 'label': 'Canvas background', 'group': 'content'},
          ],
        });
      }
      await mountSearch(tester, registry, const SettingsSearchScreen([]));
      final query = find.byKey(const ValueKey('settings-search-query'));
      await tester.enterText(query, 'canvas');
      await tester.pumpAndSettle();
      final list = find
          .descendant(
            of: find.byType(SettingsPageBody),
            matching: find.byType(Scrollable),
          )
          .first;
      final target = find.byKey(
        const ValueKey('settings-result:sample.9:field:canvas'),
      );
      await tester.scrollUntilVisible(target, 300, scrollable: list);
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(list).position.pixels;
      expect(position, greaterThan(0));
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(
        tester.widget<SourceSettings>(find.byType(SourceSettings)).instanceId,
        'sample.9',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(query).controller!.text, 'canvas');
      expect(
        tester.state<ScrollableState>(list).position.pixels,
        closeTo(position, .1),
      );
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets(
    'source quality search shows inherited defaults without creating an override',
    (tester) async {
      final registry = await searchFixture();
      await registry.store.save(
        const SourceInstance(
          id: 'sample.one',
          pluginId: 'sample',
          name: 'Instance one',
        ),
      );
      registry.descriptions['sample.one'] = SourceDescription.fromJson({
        'settings': [],
        'mediaQualities': ['medium', 'original'],
      });
      await registry.gallery.setDefaultDisplay('fullscreenQuality', 'original');
      await mountSearch(tester, registry, const SettingsSearchScreen([]));
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        '继承默认画质',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey(
            'settings-result:sample.one:gallery:fullscreenQuality',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final target = find.byKey(
        const ValueKey('settings-target:gallery:fullscreenQuality'),
      );
      expect(target.hitTestable(), findsOneWidget);
      expect(
        find.descendant(
          of: target,
          matching: find.text(ht('hBrowseFollowGlobal')),
        ),
        findsOneWidget,
      );
      expect(
        registry.gallery.display('sample.one')['fullscreenQuality'],
        'original',
      );
      expect(
        registry.gallery
            .displayOverrides('sample.one')
            .containsKey('fullscreenQuality'),
        false,
      );
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets(
    'filename search reaches the existing editor without saving a draft',
    (tester) async {
      final registry = await searchFixture();
      await mountSearch(tester, registry, const HostSettings());
      await tester.tap(find.byTooltip(ht('hOpsSettingsSearch')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'filename template',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings-result:app.downloadFilename')),
      );
      await tester.pumpAndSettle();
      final tile = find.byKey(const ValueKey('download-filename-setting'));
      expect(tile.hitTestable(), findsOneWidget);
      final before = registry.store.preferences.getKeys().toList()..sort();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('download-template-input')),
        findsOneWidget,
      );
      await tester.tap(find.text(ht('hCancel393')));
      await tester.pumpAndSettle();
      expect(registry.store.preferences.getKeys().toList()..sort(), before);
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets(
    'sharing placeholders locate the original template without saving',
    (tester) async {
      final registry = await searchFixture();
      await mountSearch(tester, registry, const HostSettings());
      final saved = registry.store.preferences.getKeys().toList()..sort();
      await tester.tap(find.byTooltip(ht('hOpsSettingsSearch')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        '{creator}',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings-result:gallery:shareTemplate')),
      );
      await tester.pumpAndSettle();
      final target = find.byKey(
        const ValueKey('settings-target:gallery:shareTemplate'),
      );
      expect(target.hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: target, matching: find.byType(TextFormField)),
        findsOneWidget,
      );
      expect(registry.store.preferences.getKeys().toList()..sort(), saved);
      expect(registry.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'long press search opens and locates the original default reading control',
    (tester) async {
      final registry = await searchFixture();
      await mountSearch(tester, registry, const HostSettings());
      await tester.tap(find.byTooltip(ht('hOpsSettingsSearch')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'save all',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey('settings-result:gallery:longPressSaveDirect'),
        ),
      );
      await tester.pumpAndSettle();
      final anchor = find.byKey(
        const ValueKey('settings-target:gallery:longPressSaveDirect'),
      );
      expect(
        find
            .descendant(of: anchor, matching: find.byType(SwitchListTile))
            .hitTestable(),
        findsOneWidget,
      );
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets('reading progress search keeps the original clear confirmation', (
    tester,
  ) async {
    final registry = await searchFixture();
    final saved = jsonEncode([
      {
        'instance': 'sample.one',
        'work': 'synthetic',
        'asset': 'page-1',
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'index': 1,
        'fraction': .2,
      },
    ]);
    await registry.store.preferences.setString(ReaderProgressStore.key, saved);
    await mountSearch(tester, registry, const HostSettings());
    await tester.tap(find.byTooltip(ht('hOpsSettingsSearch')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('settings-search-query')),
      '500 positions',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('settings-result:gallery:readerClear')),
    );
    await tester.pumpAndSettle();
    final target = find.byKey(
      const ValueKey('settings-target:gallery:readerClear'),
    );
    expect(target.hitTestable(), findsOneWidget);
    expect(
      registry.store.preferences.getString(ReaderProgressStore.key),
      saved,
    );
    await tester.tap(
      find.descendant(of: target, matching: find.byType(ListTile)),
    );
    await tester.pumpAndSettle();
    expect(find.text(ht('hBrowseReaderClearConfirm')), findsOneWidget);
    await tester.tap(find.text(ht('hCancel393')));
    await tester.pumpAndSettle();
    expect(
      registry.store.preferences.getString(ReaderProgressStore.key),
      saved,
    );
    expect(registry.calls, isEmpty);
  });
  testWidgets(
    'catalog video defaults appear only for declared format sources',
    (tester) async {
      final registry = await searchFixture();
      for (final id in ['sample.one', 'sample.two']) {
        await registry.store.save(
          SourceInstance(id: id, pluginId: 'sample', name: id),
        );
        registry.descriptions[id] = SourceDescription.fromJson({
          'operations': [if (id == 'sample.one') 'mediaFormats'],
          'playback': {
            'containers': ['video/mp4'],
            if (id == 'sample.one') 'formatsOperation': 'mediaFormats',
          },
        });
      }
      await mountSearch(tester, registry, const SettingsSearchScreen([]));
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'default resolution limit',
      );
      await tester.pumpAndSettle();
      final catalog = find.byKey(
        const ValueKey('settings-result:sample.one:video:formatHeight'),
      );
      expect(catalog, findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('settings-result:sample.two:video:formatHeight'),
        ),
        findsNothing,
      );
      await tester.tap(catalog);
      await tester.pumpAndSettle();
      expect(
        find
            .byKey(const ValueKey('settings-target:video:formatHeight'))
            .hitTestable(),
        findsOneWidget,
      );
      expect(
        tester
            .widget<DropdownButton<int>>(
              find.descendant(
                of: find.byKey(
                  const ValueKey('settings-target:video:formatHeight'),
                ),
                matching: find.byType(DropdownButton<int>),
              ),
            )
            .value,
        1080,
      );
    },
  );

  for (final explicit in [false, true]) {
    testWidgets(
      'video speed search shows ${explicit ? 'explicit' : 'inherited'} equal values',
      (tester) async {
        final registry = await searchFixture();
        await registry.store.save(
          const SourceInstance(
            id: 'sample.one',
            pluginId: 'sample',
            name: 'Instance one',
          ),
        );
        registry.descriptions['sample.one'] = SourceDescription.fromJson({
          'playback': {
            'containers': ['video/mp4'],
          },
        });
        final video = VideoState(registry.store.preferences);
        await video.set(null, 'speed', 1.0);
        if (explicit) await video.set('sample.one', 'speed', 1.0);
        final saved = registry.store.preferences.getString(
          VideoState.preferencesKey,
        );
        await mountSearch(tester, registry, const SettingsSearchScreen([]));
        await tester.enterText(
          find.byKey(const ValueKey('settings-search-query')),
          'default speed',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('settings-result:sample.one:video:speed')),
        );
        await tester.pumpAndSettle();
        final target = find.byKey(
          const ValueKey('settings-target:video:speed'),
        );
        expect(target.hitTestable(), findsOneWidget);
        expect(
          find.descendant(
            of: target,
            matching: find.text(
              ht(explicit ? 'hBrowseSourceOverride' : 'hBrowseFollowGlobal'),
            ),
          ),
          findsOneWidget,
        );
        expect(video.preferences('sample.one')['speed'], 1.0);
        expect(
          registry.store.preferences.getString(VideoState.preferencesKey),
          saved,
        );
        expect(registry.calls, isEmpty);
      },
    );
  }
  testWidgets(
    'a cached field at the end of a long form is located without describing the source',
    (tester) async {
      final registry = await searchFixture();
      await registry.store.save(
        const SourceInstance(
          id: 'sample.one',
          pluginId: 'sample',
          name: 'Instance one',
        ),
      );
      registry.descriptions['sample.one'] = SourceDescription.fromJson({
        'settings': [
          for (var i = 0; i < 30; i++)
            {
              'key': 'field-$i',
              'label': 'Option $i',
              'type': 'string',
              'group': 'content',
            },
          {
            'key': 'canvas',
            'label': 'Canvas background',
            'type': 'string',
            'group': 'content',
          },
        ],
      });
      await mountSearch(tester, registry, const SettingsSearchScreen([]));
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'canvas',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings-result:sample.one:field:canvas')),
      );
      await tester.pumpAndSettle();
      final anchor = find.byKey(const ValueKey('settings-target:field:canvas'));
      expect(
        find
            .descendant(of: anchor, matching: find.byType(TextField))
            .hitTestable(),
        findsOneWidget,
      );
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets(
    'plugin disable refreshes results and rejects an old result callback',
    (tester) async {
      final registry = await searchFixture();
      await registry.store.save(
        const SourceInstance(
          id: 'sample.one',
          pluginId: 'sample',
          name: 'Instance one',
        ),
      );
      registry.descriptions['sample.one'] = SourceDescription.fromJson({
        'settings': [
          {'key': 'canvas', 'label': 'Canvas background', 'group': 'content'},
        ],
      });
      await mountSearch(tester, registry, const SettingsSearchScreen([]));
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'canvas',
      );
      await tester.pumpAndSettle();
      final stale = tester
          .widget<SettingsMenuTile>(
            find.byKey(
              const ValueKey('settings-result:sample.one:field:canvas'),
            ),
          )
          .onTap!;
      await registry.packages.setEnabled('sample', false);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-result:sample.one:field:canvas')),
        findsNothing,
      );
      stale();
      await tester.pumpAndSettle();
      expect(find.byType(SourceSettings), findsNothing);
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets(
    'loaded declaration and account changes invalidate the old field result',
    (tester) async {
      final registry = await searchFixture();
      const source = SourceInstance(
        id: 'sample.one',
        pluginId: 'sample',
        name: 'Instance one',
      );
      await registry.store.save(source);
      registry.fields[source.id] = [
        {'key': 'canvas', 'label': 'Canvas background', 'group': 'content'},
      ];
      await registry.describe(source);
      registry.calls.clear();
      await mountSearch(tester, registry, const SettingsSearchScreen([]));
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'canvas',
      );
      await tester.pumpAndSettle();
      final stale = tester
          .widget<SettingsMenuTile>(
            find.byKey(
              const ValueKey('settings-result:sample.one:field:canvas'),
            ),
          )
          .onTap!;
      registry.fields[source.id] = [
        {'key': 'mode', 'label': 'Canvas mode', 'group': 'content'},
      ];
      await registry.describe(source);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-result:sample.one:field:mode')),
        findsOneWidget,
      );
      stale();
      await tester.pumpAndSettle();
      expect(find.byType(SourceSettings), findsNothing);
      final current = tester
          .widget<SettingsMenuTile>(
            find.byKey(const ValueKey('settings-result:sample.one:field:mode')),
          )
          .onTap!;
      await registry.invalidateAccount(source.id);
      await tester.pumpAndSettle();
      current();
      await tester.pumpAndSettle();
      expect(find.byType(SourceSettings), findsNothing);
      expect(registry.calls, ['describe']);
    },
  );
  testWidgets(
    'search never reads secrets or indexes configuration values or field defaults',
    (tester) async {
      var reads = 0;
      final registry = await searchFixture(readSecret: () => reads++);
      await registry.store.save(
        const SourceInstance(
          id: 'sample.one',
          pluginId: 'sample',
          name: 'Instance one',
          config: {'customValue': 'private-config-sentinel'},
        ),
      );
      registry.descriptions['sample.one'] = SourceDescription.fromJson({
        'settings': [
          {
            'key': 'cookie',
            'label': 'Session',
            'secret': true,
            'default': 'private-default-sentinel',
            'group': 'account',
          },
        ],
      });
      (registry.store as SearchMetadataStore).forbidHistory = true;
      await mountSearch(tester, registry, const SettingsSearchScreen([]));
      for (final query in [
        'private-config-sentinel',
        'private-default-sentinel',
        'never-saved-query',
      ]) {
        await tester.enterText(
          find.byKey(const ValueKey('settings-search-query')),
          query,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings-search-empty')),
          findsOneWidget,
        );
      }
      expect(reads, 0);
      expect(registry.calls, isEmpty);
      expect(registry.searchSettings.history, isEmpty);
    },
  );
  testWidgets(
    'locale changes refresh host labels while preserving query and page state',
    (tester) async {
      final registry = await searchFixture();
      final locale = ValueNotifier(const Locale('en'));
      addTearDown(locale.dispose);
      await mountSearch(tester, registry, const HostSettings(), locale: locale);
      await tester.tap(find.byTooltip(ht('hOpsSettingsSearch')));
      await tester.pumpAndSettle();
      final query = find.byKey(const ValueKey('settings-search-query'));
      await tester.enterText(query, 'theme');
      await tester.pumpAndSettle();
      expect(find.text('Theme'), findsOneWidget);
      locale.value = const Locale('zh');
      await tester.pumpAndSettle();
      expect(find.text('主题'), findsOneWidget);
      expect(tester.widget<TextField>(query).controller!.text, 'theme');
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets(
    'host search finds the actual unmetered control and returns with its query',
    (tester) async {
      final registry = await searchFixture();
      await mountSearch(tester, registry, const HostSettings());
      await tester.tap(find.byTooltip(ht('hOpsSettingsSearch')));
      await tester.pumpAndSettle();
      final query = find.byKey(const ValueKey('settings-search-query'));
      await tester.enterText(query, 'unmetered');
      await tester.pumpAndSettle();
      final title = ht('hDownloadOnlyOnUnmeteredNetworks283');
      expect(find.text(title), findsOneWidget);
      expect(registry.calls, isEmpty);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-target:app.downloadWifi')),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(SwitchListTile, title).hitTestable(),
        findsOneWidget,
      );
      final switchTile = find.widgetWithText(SwitchListTile, title);
      final previous = tester.widget<SwitchListTile>(switchTile).value;
      await tester.tap(switchTile);
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HostSettings).last),
      );
      expect(
        container.read(localPreferencesProvider).downloadWifiOnly,
        !previous,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(query).controller?.text, 'unmetered');
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets(
    'disabled instances are absent from cached field results without source calls',
    (tester) async {
      final registry = await searchFixture();
      for (final id in ['one', 'two']) {
        await registry.store.save(
          SourceInstance(
            id: 'sample.$id',
            pluginId: 'sample',
            name: 'Instance $id',
            enabled: id == 'one',
          ),
        );
        registry.descriptions['sample.$id'] = SourceDescription.fromJson({
          'settings': [
            {
              'key': 'canvas',
              'type': 'string',
              'label': 'Canvas background',
              'group': 'content',
            },
          ],
        });
      }
      await mountSearch(tester, registry, const SettingsSearchScreen([]));
      await tester.enterText(
        find.byKey(const ValueKey('settings-search-query')),
        'Canvas',
      );
      await tester.pumpAndSettle();
      expect(find.text('Canvas background'), findsOneWidget);
      expect(find.textContaining('Instance two'), findsNothing);
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets(
    'clear restores search and a missing query has an explicit empty state',
    (tester) async {
      final registry = await searchFixture();
      await mountSearch(
        tester,
        registry,
        SettingsSearchScreen([
          SettingsSearchDestination(
            'Appearance',
            'Theme',
            Icons.palette,
            (_) => const Scaffold(),
          ),
        ]),
      );
      final query = find.byKey(const ValueKey('settings-search-query'));
      await tester.enterText(query, 'no-such-setting');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-search-empty')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('settings-search-clear')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(query).controller?.text, isEmpty);
      expect(find.text('Appearance'), findsOneWidget);
      expect(registry.calls, isEmpty);
    },
  );
}
