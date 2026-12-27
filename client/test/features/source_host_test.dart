import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:dio/dio.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/host_home.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/library/library_providers.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_search_screen.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/features/source_host/source_settings.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';

import '../support/isolated_library_fixture.dart';

import 'package:wowgallery/library/host_database.dart';

// An attached viewport can miss a layout during a route transition.
class _DeferBrowserLayout extends SingleChildRenderObjectWidget {
  const _DeferBrowserLayout({required this.ready, required super.child});

  final bool ready;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _DeferredBrowserBox()..ready = ready;

  @override
  void updateRenderObject(
    BuildContext context,
    _DeferredBrowserBox renderObject,
  ) {
    renderObject
      ..ready = ready
      ..markNeedsLayout()
      ..markNeedsSemanticsUpdate();
  }
}

class _DeferredBrowserBox extends RenderProxyBox {
  var ready = false;

  @override
  void performLayout() {
    if (ready) {
      super.performLayout();
    } else {
      size = constraints.biggest;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (ready) super.paint(context, offset);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (ready) super.visitChildrenForSemantics(visitor);
  }
}

SourcePackage fixtureContentPackage({
  PluginLocalization? localization,
}) => SourcePackage(
  PluginManifest.fromJson({
    'id': 'sample',
    'name': 'Synthetic content',
    'version': '1.0.0',
    'sdkMajor': 1,
    'entry': 'main.dart',
    'publisher': 'fixture',
    'domains': [],
    'permissions': [],
    if (localization != null) 'i18n': localization.toJson(),
  }),
  "Future<dynamic> sourcePlugin(Map r) async => {'operations':['browse','search']};",
);

// Avatar writes may outlive a widget teardown. Keep each synthetic registry
// separate and let the runner remove its scratch directory after Flutter exits.
Directory _fixturePluginRoot() {
  final scratch = Platform.environment['WOWGALLERY_TEST_SCRATCH'];
  final root = scratch != null
      ? Directory(scratch)
      : Platform.isAndroid || Platform.isIOS
      ? Directory.systemTemp
      : Directory('build/test/registry').absolute;
  root.createSync(recursive: true);
  return root.createTempSync('registry-');
}

class FixtureRegistry extends SourceRegistry with IsolatedLibraryFixture {
  // Native QA has real platform paths. Opt in once at the target entry point;
  // host widget tests remain lightweight and the base registry refuses fallback.
  static bool isolateDeviceLibrary = false;
  @override
  bool get autoInitializeLibraryFixture => isolateDeviceLibrary;
  FixtureRegistry(SourceStore store, {Map<String, SourcePackage>? bundled})
    : super(
        store,
        PluginPackages(
          _fixturePluginRoot(),
          store.preferences,
          validate: (value) async {},
          bundled: bundled ?? {'sample': fixtureContentPackage()},
        ),
        SourceHostBridge(
          store,
          platformCall: (instance, op, args, cancel) async => null,
        ),
        PlatformSourceBridge(store),
        useHostPersistence: false,
      ) {
    if (isolateDeviceLibrary) {
      addTearDown(disposeLibraryFixture);
    }
  }
  final calls = <String>[];
  late final _library = CreatorLibraryStore(Directory.systemTemp);
  @override
  Future<CreatorLibraryStore> get creatorLibrary async => _library;
  @override
  Future<SourceDescription> specification(
    String instanceId, {
    PluginCancellation? cancellation,
  }) => describe(store.find(instanceId));
  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(operation);
    if (operation == 'favorite' || operation == 'follow') return {'ok': true};
    if (operation == 'describe') {
      return {
        'operations': ['browse', 'search'],
        'entries': [
          {'id': 'home', 'label': '首页'},
          {'id': 'ranking', 'label': '每日排行'},
          {'id': 'tags', 'label': '热门标签'},
        ],
        'navigation': {
          'destinations': [
            {
              'id': 'home',
              'label': '推荐',
              'entries': ['home'],
            },
            {
              'id': 'discover',
              'label': '发现',
              'entries': ['ranking', 'tags'],
            },
            {'id': 'settings', 'label': '此来源设置', 'kind': 'settings'},
          ],
        },
        'auth': {'kind': 'form'},
        'settings': [
          {'key': 'mode', 'label': '来源模式'},
        ],
      };
    }
    final page = parameters['cursor'] is Map ? 1 : 0;
    return {
      'items': [
        for (var index = 0; index < 10; index++)
          {
            'id': '${page * 10 + index}',
            'title': '${parameters['entry']} Work ${page * 10 + index}',
            'assets': [],
          },
      ],
      'cursor': page == 0 ? {'page': 1} : null,
    };
  }
}

class QueuePreferences extends InMemorySharedPreferencesStore {
  QueuePreferences() : super.empty();
  bool fail = false;
  @override
  Future<bool> setValue(String type, String key, Object value) async =>
      fail && key.endsWith(SourceDownloadStore.key)
      ? false
      : super.setValue(type, key, value);
}

class DelayedSource extends FixtureRegistry {
  DelayedSource(super.store);
  final firstPage = Completer<Map<String, dynamic>>();
  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    if (operation == 'browse' && parameters['entry'] == 'home') {
      return firstPage.future;
    }
    return super.call(
      instanceId,
      operation,
      parameters,
      cancellation: cancellation,
    );
  }
}

class RecoverableFailureSource extends FixtureRegistry {
  RecoverableFailureSource(super.store);
  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'browse') {
      calls.add(operation);
      throw const PluginExecutionException(
        'Fixture access failure',
        code: 'content',
      );
    }
    return super.call(
      instanceId,
      operation,
      parameters,
      cancellation: cancellation,
    );
  }
}

class DownloadFixture extends FixtureRegistry {
  DownloadFixture(super.store);
  int attempts = 0;
  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) async {
    attempts++;
    throw const PluginExecutionException(
      'Synthetic network failure',
      code: 'network',
    );
  }
}

Future<FixtureRegistry> fixture({HostDatabase? database}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = SourceStore(
    prefs,
    SourceSecrets(
      read: (key) async => null,
      write: (key, value) async {},
      delete: (key) async {},
    ),
  );
  await store.save(
    const SourceInstance(
      id: 'sample.one',
      pluginId: 'sample',
      name: '账号一',
      navigation: {'entry': 'home', 'loadedPages': 2, 'offset': 400},
    ),
  );
  await store.save(
    const SourceInstance(id: 'sample.two', pluginId: 'sample', name: '账号二'),
  );
  final registry = FixtureRegistry(store);
  if (FixtureRegistry.isolateDeviceLibrary || database != null) {
    await registry.initializeLibraryFixture(database: database);
  }
  return registry;
}

void main() {
  test(
    'registries with identical instance IDs keep distinct plugin roots',
    () async {
      final first = await fixture();
      final second = FixtureRegistry(first.store);
      expect(first.packages.root.path, isNot(Directory.systemTemp.path));
      expect(second.packages.root.path, isNot(first.packages.root.path));
    },
  );

  GoRouter searchRouter() => GoRouter(
    initialLocation: '/sources/sample.one',
    routes: [
      GoRoute(
        path: '/sources/:instance',
        builder: (context, state) =>
            SourceBrowser(instanceId: state.pathParameters['instance']!),
      ),
      GoRoute(
        path: '/sources/:instance/search',
        builder: (context, state) => SourceSearchScreen(
          state.pathParameters['instance']!,
          parameters: state.uri.queryParameters,
        ),
      ),
      GoRoute(
        path: '/search',
        builder: (context, state) =>
            SourceSearchScreen(state.uri.queryParameters['instance']!),
      ),
    ],
  );
  testWidgets(
    'failed first page retains search so a different query can recover',
    (tester) async {
      final registry = RecoverableFailureSource((await fixture()).store);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(routerConfig: searchRouter()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Fixture access failure'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('top_pill_search_trigger')));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'another query');
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(find.text('Fixture access failure'), findsNothing);
      expect(find.textContaining('Work 0'), findsOneWidget);
      expect(registry.calls, contains('search'));
    },
  );
  testWidgets(
    'failed page stays usable in landscape with keyboard and large text',
    (tester) async {
      tester.view.physicalSize = const Size(960, 500);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      addTearDown(tester.view.reset);
      final registry = RecoverableFailureSource((await fixture()).store);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(
            routerConfig: searchRouter(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.4)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('重试').hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('top_pill_search_trigger')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'another query');
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(find.text('Fixture access failure'), findsNothing);
      expect(registry.calls, contains('search'));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'restoring a browser waits for its attached viewport to lay out',
    (tester) async {
      final registry = await fixture();
      late StateSetter rebuild;
      var ready = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return _DeferBrowserLayout(
                  ready: ready,
                  child: const SourceBrowser(instanceId: 'sample.one'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle(
        const Duration(milliseconds: 50),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 2),
      );
      expect(tester.takeException(), isNull);
      final scroll = tester
          .stateList<ScrollableState>(find.byType(Scrollable))
          .firstWhere(
            (scroll) => scroll.widget.axisDirection == AxisDirection.down,
          );
      expect(scroll.position.hasContentDimensions, false);

      rebuild(() => ready = true);
      await tester.pumpAndSettle();
      expect(scroll.position.hasContentDimensions, true);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an abandoned initial page cannot restore its scroll into another source section',
    (tester) async {
      final base = await fixture();
      final registry = DelayedSource(base.store);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(
            home: SourceBrowser(instanceId: 'sample.one'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('发现'));
      await tester.pump(const Duration(milliseconds: 100));
      registry.firstPage.complete({
        'items': [
          {'id': 'old', 'title': 'Abandoned home', 'assets': []},
        ],
        'cursor': {'page': 1},
      });
      await tester.pumpAndSettle();
      expect(find.text('ranking Work 0'), findsOneWidget);
      expect(find.text('Abandoned home'), findsNothing);
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).last,
      );
      expect(scroll.position.pixels, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(
        registry.store.find('sample.one').navigation['destination'],
        'discover',
      );
    },
  );
  testWidgets(
    'an explicit legacy entry overrides the saved source destination',
    (tester) async {
      final registry = await fixture();
      final instance = registry.store.find('sample.one');
      await registry.store.save(
        instance.copyWith(
          navigation: {...instance.navigation, 'destination': 'home'},
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(
            home: SourceBrowser(
              instanceId: 'sample.one',
              parameters: {'entry': 'ranking'},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ranking Work 0'), findsOneWidget);
      expect(find.text('每日排行'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(
        registry.store.find('sample.one').navigation['destination'],
        'discover',
      );
    },
  );
  testWidgets(
    'plugin navigation replaces host tabs and keeps source settings inside the instance',
    (tester) async {
      final registry = await fixture();
      final router = GoRouter(
        initialLocation: '/sources/sample.one',
        routes: [
          GoRoute(
            path: '/sources/sample.one',
            builder: (context, state) =>
                const SourceBrowser(instanceId: 'sample.one'),
          ),
          GoRoute(
            path: '/sources/sample.one/settings',
            builder: (context, state) => const SourceSettings('sample.one'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('下载'), findsNothing);
      expect(find.text('推荐'), findsOneWidget);
      expect(find.text('发现'), findsOneWidget);
      expect(find.text('每日排行'), findsNothing);
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      expect(find.text('每日排行'), findsOneWidget);
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('热门标签'), findsOneWidget);
      await tester.tap(find.text('每日排行').last);
      await tester.pumpAndSettle();
      expect(find.text('ranking Work 0'), findsOneWidget);
      await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
      await tester.pumpAndSettle();
      expect(find.text('其他站点设置'), findsOneWidget);
      await Scrollable.ensureVisible(
        tester.element(find.text('其他站点设置')),
        alignment: .3,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('其他站点设置'));
      await tester.pumpAndSettle();
      expect(find.text('来源模式'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, '浏览'));
      await tester.pumpAndSettle();
      expect(find.text('发现'), findsOneWidget);
      expect(find.text('下载'), findsNothing);
      expect(
        registry.store.find('sample.one').navigation['destination'],
        'discover',
      );
      expect(registry.store.find('sample.two').navigation, isEmpty);
    },
  );
  test(
    'animated works enqueue a fresh archive reference instead of a still frame',
    () async {
      final registry = await fixture();
      final queue = SourceDownloadQueue(
        registry,
        SourceDownloadStore(registry.store.preferences),
      );
      addTearDown(queue.dispose);
      await queue.enqueue(
        SourceWork.fromJson('sample.one', {
          'id': '9',
          'title': 'Animation',
          'assets': [
            {'id': '9', 'mimeType': 'image/jpeg'},
          ],
          'animation': {
            'assetId': 'animation',
            'resource': {
              'kind': 'http',
              'locator': 'https://cdn.test/expired.zip',
            },
            'frames': [
              {'file': '0.jpg', 'delayMs': 100},
            ],
          },
        }),
      );
      expect(queue.value, hasLength(1));
      expect(queue.value.single.ref.id, 'animation');
      expect(queue.value.single.mimeType, 'application/zip');
      expect(queue.value.single.fileName, endsWith('.zip'));
      expect(
        queue.persistence.preferences.getString(SourceDownloadStore.key),
        isNot(contains('expired.zip')),
      );
    },
  );
  test(
    'a storage failure before download releases the slot for a later retry',
    () async {
      SharedPreferences.setMockInitialValues({});
      final platform = QueuePreferences();
      SharedPreferencesStorePlatform.instance = platform;
      final prefs = await SharedPreferences.getInstance();
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (key) async => null,
          write: (key, value) async {},
          delete: (key) async {},
        ),
      );
      await store.save(
        const SourceInstance(
          id: 'sample.one',
          pluginId: 'sample',
          name: 'Source',
        ),
      );
      final persistence = SourceDownloadStore(prefs);
      await persistence.save([
        SourceDownload(
          id: 'task',
          ref: const AssetRef(WorkRef('sample.one', '1'), '1'),
          fileName: 'a.jpg',
          mimeType: 'image/jpeg',
          status: 'queued',
          createdAt: DateTime.now().toIso8601String(),
        ),
      ]);
      final registry = DownloadFixture(store);
      final queue = SourceDownloadQueue(registry, persistence);
      platform.fail = true;
      await queue.pump();
      expect(queue.value.single.status, 'queued');
      expect(registry.attempts, 0);
      platform.fail = false;
      await queue.pump();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(registry.attempts, 1);
      expect(queue.value.single.status, 'failed');
      queue.dispose();
    },
  );
  testWidgets(
    'empty home does not browse unimported sources or request server health',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('empty-host-home-');
      addTearDown(() => root.deleteSync(recursive: true));
      final registry = await fixture();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
            creatorLibraryProvider.overrideWith(
              (ref) async => CreatorLibraryStore(root),
            ),
          ],
          child: const MaterialApp(home: HostHome()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('账号一'), findsNothing);
      expect(find.text('账号二'), findsNothing);
      expect(registry.calls, isEmpty);
    },
  );
  testWidgets(
    'a new source session retains navigation but starts at its first page',
    (tester) async {
      final registry = await fixture();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(
            home: SourceBrowser(instanceId: 'sample.one'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).last,
      );
      expect(scroll.position.pixels, 0);
      expect(
        registry.calls.where((operation) => operation == 'browse').length,
        1,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(registry.store.find('sample.one').navigation['loadedPages'], 1);
      expect(registry.store.find('sample.two').navigation, isEmpty);
    },
  );
  test(
    'disabling an instance pauses active downloads and preserves completed records',
    () async {
      final registry = await fixture();
      final persistence = SourceDownloadStore(registry.store.preferences);
      final queue = SourceDownloadQueue(registry, persistence);
      addTearDown(queue.dispose);
      queue.value = [
        SourceDownload(
          id: 'done',
          ref: const AssetRef(WorkRef('sample.one', '1'), '1'),
          fileName: 'one.jpg',
          mimeType: 'image/jpeg',
          status: 'completed',
          localUri: 'content://media/1',
        ),
        SourceDownload(
          id: 'waiting',
          ref: const AssetRef(WorkRef('sample.one', '2'), '2'),
          fileName: 'two.jpg',
          mimeType: 'image/jpeg',
        ),
      ];
      await queue.pauseInstance('sample.one');
      expect(queue.value.first.status, 'completed');
      expect(queue.value.last.status, 'paused');
      queue.value = [
        SourceDownload(
          id: 'doc',
          ref: const AssetRef(
            WorkRef('sample.one', 'content://tree/private'),
            'content://tree/private',
          ),
          fileName: 'private.jpg',
          mimeType: 'image/jpeg',
        ),
      ];
      expect(persistence.exportRecords(queue.value), isEmpty);
    },
  );
  testWidgets(
    'logout from a work detail removes prior account tabs even when the work reload fails',
    (tester) async {
      final base = await fixture();
      var authenticated = true;
      final store = SourceStore(
        base.store.preferences,
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {
            authenticated = false;
          },
        ),
      );
      final registry = _DetailCapabilityRegistry(store, () => authenticated);
      final router = GoRouter(
        initialLocation: '/sources/sample.one/works/1',
        routes: [
          GoRoute(
            path: '/sources/sample.one/works/1',
            builder: (_, __) =>
                const SourceWorkDetail(WorkRef('sample.one', '1')),
          ),
          GoRoute(
            path: '/sources/sample.one',
            builder: (_, __) => const SourceBrowser(instanceId: 'sample.one'),
          ),
          GoRoute(
            path: '/sources/sample.one/settings',
            builder: (_, __) => const SourceSettings('sample.one'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Fixture work'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      await tester.tap(find.byTooltip('切换来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('账号一').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置').last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('source-settings:account-header')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('退出当前账号'));
      await tester.tap(find.text('退出当前账号'));
      await tester.pumpAndSettle();
      router.go('/sources/sample.one/works/1');
      await tester.pumpAndSettle();
      expect(authenticated, isFalse);
      expect(find.text('源主页'), findsNothing);
      expect(find.textContaining('Synthetic expired account'), findsOneWidget);
      expect(find.text('Fixture work'), findsNothing);
    },
  );
  testWidgets(
    'returning from source settings clears prior tabs when account description expires',
    (tester) async {
      final base = await fixture();
      var authenticated = true;
      final store = SourceStore(
        base.store.preferences,
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {
            authenticated = false;
          },
        ),
      );
      final registry = _BrowserExpiredDescriptionRegistry(
        store,
        () => authenticated,
      );
      final router = GoRouter(
        initialLocation: '/sources/sample.one',
        routes: [
          GoRoute(
            path: '/sources/sample.one',
            builder: (_, __) => const SourceBrowser(instanceId: 'sample.one'),
          ),
          GoRoute(
            path: '/sources/sample.one/settings',
            builder: (_, __) => const SourceSettings('sample.one'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('推荐'), findsOneWidget);
      expect(find.text('发现'), findsOneWidget);
      final delayedRefresh = Completer<Map<String, dynamic>>();
      registry.delayedBrowse = delayedRefresh;
      unawaited(
        tester
            .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
            .show(),
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('source-settings:account-header')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('退出当前账号'));
      await tester.tap(find.text('退出当前账号'));
      await tester.pumpAndSettle();
      router.go('/sources/sample.one');
      await tester.pumpAndSettle();
      expect(authenticated, isFalse);
      expect(find.text('推荐'), findsNothing);
      expect(find.text('发现'), findsNothing);
      expect(find.widgetWithText(NavigationDestination, '浏览'), findsOneWidget);
      expect(
        find.textContaining('Synthetic description expired'),
        findsOneWidget,
      );
      expect(find.textContaining('Work '), findsNothing);
      delayedRefresh.complete({
        'items': [
          {'id': 'late', 'title': 'Previous account work', 'assets': []},
        ],
      });
      await tester.pump();
      await tester.pump();
      expect(
        find.textContaining('Synthetic description expired'),
        findsOneWidget,
      );
      expect(find.text('Previous account work'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.widgetWithText(NavigationDestination, '浏览'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _DetailCapabilityRegistry extends FixtureRegistry {
  _DetailCapabilityRegistry(super.store, this.authenticated);
  final bool Function() authenticated;

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'describe') {
      return {
        'auth': {'kind': 'form'},
        'operations': authenticated() ? ['browse', 'search', 'getWork'] : [],
        'entries': authenticated()
            ? [
                {'id': 'home', 'label': '作品'},
              ]
            : [],
        'navigation': {
          'destinations': [
            {
              'id': 'library',
              'label': '源主页',
              'entries': ['home'],
            },
            {'id': 'settings', 'label': '设置', 'kind': 'settings'},
          ],
        },
      };
    }
    if (operation == 'getWork') {
      if (!authenticated()) {
        throw const PluginExecutionException(
          'Synthetic expired account',
          code: 'auth',
        );
      }
      return {'id': '1', 'title': 'Fixture work', 'assets': []};
    }
    return {'items': []};
  }
}

class _BrowserExpiredDescriptionRegistry extends FixtureRegistry {
  _BrowserExpiredDescriptionRegistry(super.store, this.authenticated);
  final bool Function() authenticated;
  Completer<Map<String, dynamic>>? delayedBrowse;

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'describe' && !authenticated()) {
      throw const PluginExecutionException(
        'Synthetic description expired',
        code: 'auth',
      );
    }
    if (operation == 'browse' && delayedBrowse != null) {
      return delayedBrowse!.future;
    }
    return super.call(
      instanceId,
      operation,
      parameters,
      cancellation: cancellation,
    );
  }
}
