import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/gallery_catalog.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:go_router/go_router.dart';

class EntryHttp implements HttpClientAdapter {
  final identityStarted = Completer<void>(), feedStarted = Completer<void>();
  var identity = Completer<void>();
  final feed = Completer<void>();
  int pages = 0;
  int itemCount = 20;
  bool creators = false;
  bool duplicatePosts = false;
  bool finalPage = false;
  bool failFeed = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? request,
    Future<void>? cancel,
  ) async {
    if (options.uri.path == '/identity') {
      if (!identityStarted.isCompleted) identityStarted.complete();
      await identity.future;
      return ResponseBody.fromString(
        '{}',
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
    }
    if (!feedStarted.isCompleted) feedStarted.complete();
    await feed.future;
    pages++;
    if (failFeed) {
      return ResponseBody.fromString(
        '{}',
        503,
        headers: {
          'content-type': ['application/json'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode({
        if (creators)
          'creators': [
            {'id': 'creator-1', 'name': 'Author', 'isFollowed': false},
          ],
        'items': [
          for (var i = 0; !creators && i < itemCount; i++)
            {
              'id': '${duplicatePosts ? 1 : pages}-$i',
              'title': 'fresh ${duplicatePosts ? 1 : pages}-$i',
              'assets': [],
            },
        ],
        'cursor': finalPage ? null : {'page': pages},
      }),
      200,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<(SourceRegistry, EntryHttp)> fixture({bool eager = true}) async {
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
      id: 'sample.one',
      pluginId: 'sample',
      name: 'Sample',
      navigation: {'entry': 'following', 'loadedPages': 3, 'offset': 400},
    ),
  );
  final source = SourcePackage(
    PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'permissions': ['http'],
      'domains': ['fixture.test'],
    }),
    '''
Future<dynamic> sourcePlugin(Map r) async {
  if(r['operation']=='describe') {
    if(r['validateOnly']!=true) await hostCall('http',{'url':'https://fixture.test/identity'});
    return {'operations':['browse','getWork','like','follow'],
      'interactions':[{'id':'like','label':'Like','read':'getWork','stateKey':'isLiked','enabled':true}],
      'performance':{'cacheValidatedDescription':true,'eagerEntryPresentation':EAGER,'freshStartEntries':['following']},
      'entries':[{'id':'following','label':'Latest'}],
      'navigation':{'startDestination':'following','destinations':[{'id':'following','label':'Latest','entries':['following']},{'id':'settings','label':'Account settings','kind':'settings'}]}};
  }
  return await hostCall('http',{'url':'https://fixture.test/feed'}).then((r)=>r['data']);
}
'''
        .replaceAll('EAGER', eager.toString())
        .replaceAll(
          "'freshStartEntries':['following']",
          eager
              ? "'freshStartEntries':['following']"
              : "'freshStartEntries':[]",
        ),
  );
  final http = EntryHttp(), dio = Dio()..httpClientAdapter = http;
  return (
    SourceRegistry(
      store,
      PluginPackages(
        Directory.systemTemp,
        store.preferences,
        bundled: {'sample': source},
        validate: (_) async {},
      ),
      SourceHostBridge(
        store,
        http: dio,
        platformCall: (_, __, ___, ____) async => null,
      ),
      PlatformSourceBridge(store),
      useHostPersistence: false,
    ),
    http,
  );
}

Future<void> settlePlugin(
  WidgetTester tester, {
  int ticks = 35,
  bool Function()? until,
}) async {
  for (var n = 0; n < (until == null ? ticks : 300); n++) {
    if (until?.call() == true) {
      break;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Widget browser(SourceRegistry registry) => ProviderScope(
  overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
  child: const MaterialApp(home: SourceBrowser(instanceId: 'sample.one')),
);

void main() {
  test('entry performance flags are opt-in', () {
    final defaults = SourcePerformance.fromJson({});
    expect(defaults.eagerEntryPresentation, false);
    expect(defaults.freshStartEntries, isEmpty);
  });
  testWidgets('cached interactions stay disabled until current account is ready', (
    tester,
  ) async {
    final (registry, http) = await fixture();
    http.identity.complete();
    var primed = false;
    unawaited(registry.descriptionFor('sample.one').then((_) => primed = true));
    // Wait for priming completion rather than relying on isolate startup speed.
    await settlePlugin(tester, until: () => primed);
    expect(primed, true);
    http.identity = Completer<void>();
    http.feed.complete();
    await tester.pumpWidget(browser(registry));
    await settlePlugin(tester);
    expect(find.text('fresh 1-0'), findsOneWidget);
    await tester.longPress(find.byType(SourceWorkCard).first);
    await tester.pumpAndSettle();
    final action = find
        .ancestor(of: find.byTooltip('Like'), matching: find.byType(IconButton))
        .first;
    expect(action, findsOneWidget);
    expect(tester.widget<IconButton>(action).onPressed, isNull);
    http.identity.complete();
    await settlePlugin(tester);
    // The already-open menu can be dismissed and opened with current readiness.
    await tester.tapAt(const Offset(790, 10));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(SourceWorkCard).first);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(action).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await settlePlugin(tester, ticks: 5);
    await registry.disposeCache();
  });
  testWidgets(
    'cold author list disables legacy follow until account is ready',
    (tester) async {
      final (registry, http) = await fixture();
      http.creators = true;
      http.feed.complete();
      await tester.pumpWidget(browser(registry));
      await settlePlugin(tester);
      expect(find.byType(GalleryFollowButton), findsOneWidget);
      final button = find.descendant(
        of: find.byType(GalleryFollowButton),
        matching: find.byType(FilledButton),
      );
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      http.identity.complete();
      await settlePlugin(tester);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await settlePlugin(tester, ticks: 5);
      await registry.disposeCache();
    },
  );
  testWidgets('user scroll resumes pagination after the fresh first page', (
    tester,
  ) async {
    final (registry, http) = await fixture();
    http.identity.complete();
    http.feed.complete();
    await tester.pumpWidget(browser(registry));
    await settlePlugin(tester);
    expect(http.pages, 1);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -1500));
    await settlePlugin(tester);
    expect(http.pages, greaterThan(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await settlePlugin(tester, ticks: 5);
    await registry.disposeCache();
  });
  testWidgets('account changes reject late content and account declaration', (
    tester,
  ) async {
    final (registry, http) = await fixture();
    await tester.pumpWidget(browser(registry));
    await settlePlugin(tester, ticks: 15);
    expect(http.feedStarted.isCompleted, true);
    await registry.invalidateAccount('sample.one', revokeFavoriteCovers: false);
    http.feed.complete();
    http.identity.complete();
    await settlePlugin(tester);
    expect(find.text('fresh 1-0'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await settlePlugin(tester, ticks: 5);
    await registry.disposeCache();
  });
  testWidgets(
    'leaving an entry cancels both pending tasks and late content stays hidden',
    (tester) async {
      final (registry, http) = await fixture();
      await tester.pumpWidget(browser(registry));
      await settlePlugin(tester, ticks: 15);
      expect(http.feedStarted.isCompleted, true);
      await tester.pumpWidget(const SizedBox.shrink());
      http.feed.complete();
      http.identity.complete();
      await settlePlugin(tester, ticks: 8);
      expect(find.text('fresh 1-0'), findsNothing);
      expect(tester.takeException(), isNull);
      await registry.disposeCache();
    },
  );
  testWidgets('a cold legacy source does not replay previous session pages', (
    tester,
  ) async {
    final (registry, http) = await fixture(eager: false);
    http.identity.complete();
    http.feed.complete();
    await tester.pumpWidget(browser(registry));
    await settlePlugin(tester);
    expect(http.pages, 1);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).last);
    expect(scroll.position.pixels, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await settlePlugin(tester, ticks: 5);
    await registry.disposeCache();
  });
  testWidgets(
    'returning from a detail route keeps current entry and scroll position',
    (tester) async {
      final (registry, http) = await fixture();
      http.identity.complete();
      http.feed.complete();
      final router = GoRouter(
        initialLocation: '/source',
        routes: [
          GoRoute(
            path: '/source',
            builder: (_, __) => const SourceBrowser(instanceId: 'sample.one'),
          ),
          GoRoute(
            path: '/detail',
            builder: (_, __) => const Scaffold(body: Text('Detail')),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await settlePlugin(tester);
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).last,
      );
      scroll.position.jumpTo(300);
      await tester.pump();
      final offset = scroll.position.pixels;
      final requests = http.pages;
      unawaited(router.push('/detail'));
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();
      expect(http.pages, requests);
      expect(scroll.position.pixels, offset);
      await tester.pumpWidget(const SizedBox.shrink());
      await settlePlugin(tester, ticks: 5);
      router.dispose();
      await registry.disposeCache();
    },
  );
  testWidgets(
    'latest entry keeps a short first page without restoring or prefetching saved pages',
    (tester) async {
      final (registry, http) = await fixture();
      http.itemCount = 1;
      http.identity.complete();
      http.feed.complete();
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
      for (var n = 0; n < 35; n++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('fresh 1-0'), findsOneWidget);
      expect(http.pages, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await registry.disposeCache();
    },
  );
  testWidgets(
    'entry navigation is visible while account declaration and first page are pending',
    (tester) async {
      final (registry, http) = await fixture();
      addTearDown(() async {
        if (!http.identity.isCompleted) http.identity.complete();
        if (!http.feed.isCompleted) http.feed.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await registry.disposeCache();
      });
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
      for (var n = 0; n < 60 && !http.identityStarted.isCompleted; n++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(
        http.identityStarted.isCompleted,
        true,
        reason: 'real plugin reached the delayed account endpoint',
      );
      await tester.pump();
      expect(
        find.widgetWithText(NavigationDestination, ht('hBrowse323')),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(NavigationDestination, ht('hSettings433')),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      await tester.runAsync(
        () => http.feedStarted.future.timeout(const Duration(seconds: 5)),
      );
    },
  );
}
