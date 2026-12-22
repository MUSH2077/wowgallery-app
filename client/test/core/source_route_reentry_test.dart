import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wowgallery/app/app.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/preferences.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/features/source_host/creator_library_screen.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_instance_directory.dart';

import '../features/source_host_test.dart' show FixtureRegistry, fixture;

class ReentryRegistry extends FixtureRegistry {
  ReentryRegistry(super.store, this.library);
  final CreatorLibraryStore library;
  final reads = <(String, String, Map<String, dynamic>)>[];
  @override
  Future<CreatorLibraryStore> get creatorLibrary async => library;

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    reads.add((instanceId, operation, {...parameters}));
    if (operation == 'describe') {
      final result = await super.call(
        instanceId,
        operation,
        parameters,
        cancellation: cancellation,
      );
      return {
        ...result,
        'operations': ['browse', 'search', 'creator', 'creatorWorks', 'detail'],
        'creatorIntegration': {
          'streams': [
            {'id': 'media', 'operation': 'creatorWorks', 'label': '媒体'},
          ],
        },
      };
    }
    if (operation == 'creator') {
      final id = '${parameters['id']}';
      return {
        'id': id,
        'name': 'Source $id',
        'bio': List.filled(60, 'Creator profile content.').join('\n'),
        'description': List.filled(30, 'Creator profile content.').join('\n'),
        'pages': [
          {
            'id': 'works',
            'label': '媒体',
            'operation': 'creatorWorks',
            'parameters': {'id': id},
          },
        ],
      };
    }
    return super.call(
      instanceId,
      operation,
      parameters,
      cancellation: cancellation,
    );
  }
}

Future<
  ({
    ReentryRegistry registry,
    GoRouter router,
    LibraryCreator creator,
    ProviderContainer container,
  })
>
mountReentryApp(WidgetTester tester) async {
  final directory = Directory.systemTemp.createTempSync(
    'source-route-reentry-',
  );
  final library = CreatorLibraryStore(directory);
  final creator = (await tester.runAsync(() async {
    final creator = await library.add('Host creator');
    for (final (id, instance, remote, name) in [
      ('one', 'sample.one', 'alpha', 'Alpha account'),
      ('two', 'sample.two', 'beta', 'Beta account'),
    ]) {
      await library.bind(
        creator.id,
        CreatorAccount.fromJson({
          'id': id,
          'instanceId': instance,
          'creatorId': remote,
          'namespace': 'user',
          'accountId': remote,
          'name': name,
        }),
      );
    }
    return library.find(creator.id)!;
  }))!;
  final registry = ReentryRegistry((await fixture()).store, library);
  final directoryResult = (await tester.runAsync(
    () => SourceInstanceDirectory.resolve(
      registry.store.instances,
      registry.packages.inspect,
    ),
  ))!;
  expect(
    directoryResult.content.map((s) => s.id),
    unorderedEquals(['sample.one', 'sample.two']),
  );
  await registry.store.preferences.setString(
    'wowgallery_preferences_local_v1',
    '{"localePreference":"zh-Hans"}',
  );
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(registry.store.preferences),
      sourceRegistryProvider.overrideWith((ref) async => registry),
      creatorLibraryProvider.overrideWith((ref) async => library),
    ],
  );
  final router = container.read(routerProvider);
  router.go('/creator-library/${creator.id}');
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.runAsync(() => directory.delete(recursive: true));
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const WowGalleryApp(),
    ),
  );
  await tester.pumpAndSettle();
  return (
    registry: registry,
    router: router,
    creator: creator,
    container: container,
  );
}

Future<void> chooseSite(WidgetTester tester, String name) async {
  await tester.tap(find.byTooltip('作者站点账号'));
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(of: find.byType(BottomSheet), matching: find.text(name)),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // The complete app subscribes to native incoming links; this fixture has none.
    for (final name in [
      'com.llfbandit.app_links/messages',
      'com.llfbandit.app_links/events',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (_) async => null,
      );
    }
  });
  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in [
      'com.llfbandit.app_links/messages',
      'com.llfbandit.app_links/events',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), null);
    }
  });
  testWidgets(
    'site card opens its real source route and returns to the same Sites position',
    (tester) async {
      final app = await mountReentryApp(tester);
      await tester.runAsync(
        () => app.registry.library.update(app.creator.id, {
          'checkedAt': DateTime.now().toIso8601String(),
        }),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('站点'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Alpha account'));
      await tester.pumpAndSettle();
      final before = tester.getRect(find.text('Alpha account'));
      await tester.tap(find.text('Alpha account'));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.path, '/sources/sample.one/creators/alpha');
      expect(find.byType(SourceCreator), findsOneWidget);
      app.router.pop();
      await tester.pumpAndSettle();
      expect(
        DefaultTabController.of(tester.element(find.byType(TabBar))).index,
        1,
      );
      expect(tester.getRect(find.text('Alpha account')), before);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('same search route isolates state when replacing the source', (
    tester,
  ) async {
    final app = await mountReentryApp(tester);
    app.router.go('/sources/sample.one/search?query=alpha');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'alpha search');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    final before = app.registry.reads.length;
    app.router.go('/sources/sample.two/search?query=beta');
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'beta',
    );
    await tester.enterText(find.byType(TextField), 'beta search');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    final searches = app.registry.reads
        .skip(before)
        .where((r) => r.$2 == 'search');
    expect(searches, isNotEmpty);
    expect(searches.every((r) => r.$1 == 'sample.two'), isTrue);
    expect(
      app.registry.store.find('sample.one').navigation['sourceSearch']['query'],
      'alpha search',
    );
    expect(
      app.registry.store.find('sample.two').navigation['sourceSearch']['query'],
      'beta search',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('host and site creator pages can repeatedly push and return', (
    tester,
  ) async {
    final app = await mountReentryApp(tester);
    await tester.tap(find.text('资料'));
    await tester.pumpAndSettle();
    final history = find.ancestor(
      of: find.text('本地修改记录'),
      matching: find.byType(ExpansionTile),
    );
    await tester.ensureVisible(history);
    await tester.pumpAndSettle();
    await tester.tap(find.text('本地修改记录'));
    await tester.pumpAndSettle();
    final historyBounds = tester.getRect(history);
    await chooseSite(tester, 'Alpha account');
    expect(find.byType(SourceCreator), findsOneWidget);
    await tester.tap(find.text('已入库'));
    await tester.pumpAndSettle();
    expect(find.byType(MixedCreatorScreen), findsOneWidget);
    await chooseSite(tester, 'Alpha account');
    expect(find.byType(SourceCreator), findsOneWidget);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(tester.takeException(), isNull);
    app.router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(MixedCreatorScreen), findsOneWidget);
    app.router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(SourceCreator), findsOneWidget);
    app.router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(MixedCreatorScreen), findsOneWidget);
    expect(
      DefaultTabController.of(tester.element(find.byType(TabBar))).index,
      2,
    );
    expect(tester.getRect(history), historyBounds);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mixed media entry can cross a host page and retain its list on return',
    (tester) async {
      final app = await mountReentryApp(tester);
      Future<void> openMedia() async {
        await tester.tap(find.byKey(const ValueKey('mixed-feed-details')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(PageStorageKey('mixed-status-author:${app.creator.id}')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Alpha account · 媒体'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Alpha account · 媒体'));
        await tester.pumpAndSettle();
      }

      await openMedia();
      expect(
        app.router.state.uri.path,
        '/sources/sample.one/browse/creatorWorks',
      );
      expect(app.router.state.uri.queryParameters['id'], 'alpha');
      final browser = find.byType(SourceBrowser);
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: browser, matching: find.byType(Scrollable)).last,
      );
      scroll.position.jumpTo(120);
      await tester.pumpAndSettle();
      final before = scroll.position.pixels;
      final reads = app.registry.reads
          .where((r) => r.$2 == 'creatorWorks')
          .length;
      unawaited(app.router.push('/creator-library/${app.creator.id}'));
      await tester.pumpAndSettle();
      await openMedia();
      expect(find.byType(SourceBrowser), findsOneWidget);
      expect(tester.takeException(), isNull);
      app.router.pop();
      await tester.pumpAndSettle();
      app.router.pop();
      await tester.pumpAndSettle();
      final restored = tester.state<ScrollableState>(
        find.descendant(of: browser, matching: find.byType(Scrollable)).last,
      );
      expect(restored.position.pixels, before);
      expect(
        app.registry.reads.where((r) => r.$2 == 'creatorWorks').length,
        reads + 2,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a covered source cannot retire the visible source when the app theme rebuilds',
    (tester) async {
      final app = await mountReentryApp(tester);
      await chooseSite(tester, 'Alpha account');
      await tester.tap(find.text('已入库'));
      await tester.pumpAndSettle();
      await chooseSite(tester, 'Beta account');
      final before = app.registry.reads
          .where((r) => r.$1 == 'sample.two' && r.$2 == 'creator')
          .length;
      await app.container
          .read(localPreferencesProvider.notifier)
          .update(
            app.container
                .read(localPreferencesProvider)
                .copyWith(theme: WowThemePreference.dark),
          );
      await tester.pumpAndSettle();
      expect(find.text('Source beta'), findsOneWidget);
      expect(
        app.registry.reads
            .where((r) => r.$1 == 'sample.two' && r.$2 == 'creator')
            .length,
        before,
      );
      app.router.pop();
      await tester.pumpAndSettle();
      app.router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Source alpha'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
