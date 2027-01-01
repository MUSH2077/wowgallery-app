import 'dart:io';
import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:wowgallery/features/source_host/creator_messages.dart';
import 'package:wowgallery/features/source_host/creator_alert_settings.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/creator_update_store.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/creator_updates.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/features/source_host/primary_navigation.dart';
import 'package:wowgallery/features/source_host/source_local_screen.dart';
import 'package:wowgallery/features/source_host/gallery_library.dart';
import 'package:wowgallery/features/source_host/local_favorites_screen.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_bottom_bar_policy.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/features/source_host/source_settings.dart';
import 'package:wowgallery/shared/widgets/host_action_theme.dart';

import 'source_host_test.dart' show fixture;
import 'source_session_test.dart' as session;

void main() {
  testWidgets('hidden settings stay reachable from a one-tab source', (
    tester,
  ) async {
    final registry = session.SessionFixture((await fixture()).store);
    await registry.bottomBars.setConfig(
      'sample.one',
      SourceBottomBarConfig(
        customized: true,
        slots: [SourceBottomBarSlot.section('browse')],
      ),
    );
    await mountRoot(tester, registry, '/sources/sample.one');
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('source-appbar-settings-fallback')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SourceSettings), findsOneWidget);
    expect(
      registry.bottomBars.configFor('sample.one').slots.single.targetId,
      'browse',
    );
  });

  testWidgets(
    'one mounted progress indicator spans specification and the first page',
    (tester) async {
      final registry = DeferredSpecificationFixture((await fixture()).store)
        ..deferred = Completer<Map<String, dynamic>>();
      await mountRoot(tester, registry, '/sources/sample.one', settle: false);
      final progress = find.byKey(const ValueKey('source-entry-progress'));
      final state = tester.state(progress);
      final center = tester.getCenter(progress);
      registry.description.complete(
        await registry.describe(registry.store.find('sample.one')),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.state(progress), same(state));
        expect(tester.getCenter(progress), center);
      }
      expect(registry.reads, hasLength(1));
      registry.deferred!.complete({'items': <dynamic>[]});
      await tester.pumpAndSettle();
      expect(progress, findsNothing);
      expect(registry.reads, hasLength(1));
    },
  );

  testWidgets(
    'personal overview ignores saved child query and returns from declared subpages',
    (tester) async {
      final registry = MultiPersonalFixture((await fixture()).store);
      final instance = registry.store.find('sample.one');
      await registry.store.save(
        instance.copyWith(
          navigation: {
            'sectionDestinations': {'personal': 'private'},
            'sections': {
              'private': {'entry': 'private', 'query': 'old'},
            },
          },
        ),
      );
      await mountRoot(tester, registry, '/sources/sample.one?section=personal');
      final hub = find.byKey(const ValueKey('source-personal-hub'));
      expect(hub, findsOneWidget);
      expect(registry.reads, isEmpty);
      for (final id in [
        'private',
        'watchLater',
        'favorites',
        'videos',
        'series',
        'recent',
      ]) {
        expect(find.byKey(ValueKey('personal-hub-tile:$id')), findsOneWidget);
      }
      await tester.tap(
        find.byKey(const ValueKey('personal-hub-tile:watchLater')),
      );
      await tester.pumpAndSettle();
      expect(registry.reads.single.$3['entry'], 'watchLater');
      expect(
        find.byKey(const ValueKey('personal-subpage-switcher')),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(hub, findsOneWidget);
      expect(registry.reads, hasLength(1));
    },
  );

  testWidgets('plugin navigation has five sections without a fallback feed', (
    tester,
  ) async {
    final registry = AllSectionsFixture((await fixture()).store);
    await mountRoot(tester, registry, '/sources/sample.one?section=browse');
    final destinations = tester
        .widgetList<NavigationDestination>(find.byType(NavigationDestination))
        .map((destination) => destination.label);
    expect(destinations, ['浏览', '动态', '个人', '本地', '设置']);
    final reads = registry.reads.length;
    await tester.tap(find.widgetWithText(NavigationDestination, '动态'));
    await tester.pumpAndSettle();
    expect(find.text('当前条件下没有内容'), findsOneWidget);
    expect(registry.reads.length, reads + 1);
    expect(registry.reads.last.$3['entry'], 'activity');
  });

  testWidgets(
    'undeclared activity is omitted without triggering a fallback read',
    (tester) async {
      final registry = HistoryFixture((await fixture()).store);
      await mountRoot(tester, registry, '/sources/sample.one?section=browse');
      expect(find.widgetWithText(NavigationDestination, '动态'), findsNothing);
      final reads = registry.reads.length;
      await tester.tap(find.widgetWithText(NavigationDestination, '浏览'));
      await tester.pumpAndSettle();
      expect(registry.reads.length, reads);
      expect(registry.reads.every((r) => r.$3['entry'] == 'home'), isTrue);
    },
  );

  testWidgets(
    'source history pushes without replacing the current personal page',
    (tester) async {
      final registry = HistoryFixture((await fixture()).store);
      final container = await mountRoot(
        tester,
        registry,
        '/sources/sample.one?section=personal&destination=private',
      );
      expect(find.text('private Work 0 v0'), findsOneWidget);
      session.browserScroll(tester).position.jumpTo(120);
      await tester.pumpAndSettle();
      final reads = registry.reads.length;
      await tester.tap(find.text('Image history'));
      await tester.pumpAndSettle();
      expect(find.byType(GalleryLibrary), findsOneWidget);
      final navigation = registry.store.find('sample.one').navigation;
      expect(jsonMap(navigation['sectionDestinations'])['personal'], 'private');
      expect(jsonMap(navigation['sections']).containsKey('history'), isFalse);
      container.read(routerProvider).pop();
      await tester.pumpAndSettle();
      expect(find.text('private Work 0 v0'), findsOneWidget);
      expect(session.browserScroll(tester).position.pixels, 120);
      expect(registry.reads.length, reads);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'cross-tab tap paints immediately without starting middle pages',
    (tester) async {
      final opened = <int>[];
      await mountPager(tester, opened);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 4'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(opened, [0, 4]);
      expect(find.text('Page 0'), findsOneWidget);
      expect(find.text('Page 4'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Page 4'), findsOneWidget);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 4'));
      await tester.pumpAndSettle();
      expect(opened, [0, 4]);
    },
  );

  testWidgets('rapid interrupted taps settle on the latest destination', (
    tester,
  ) async {
    final opened = <int>[];
    await mountPager(tester, opened);
    for (final index in [4, 1, 3, 0, 2]) {
      await tester.tap(
        find.widgetWithText(NavigationDestination, 'Tab $index'),
      );
      await tester.pump(const Duration(milliseconds: 45));
    }
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );
    expect(find.text('Page 2').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tab tap interrupts a cross-tab transition without starting middle pages',
    (tester) async {
      final opened = <int>[];
      await mountPager(tester, opened);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 4'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 0'));
      await tester.pumpAndSettle();
      expect(opened.toSet(), {0, 4});
      expect(selectedIndex(tester), 0);
      expect(find.text('Page 0').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'horizontal drag on content does not switch bottom navigation tabs',
    (tester) async {
      final opened = <int>[];
      await mountPager(tester, opened);
      await tester.dragFrom(const Offset(700, 350), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(opened.toSet(), {0});
      expect(selectedIndex(tester), 0);
      expect(find.text('Page 0').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'root content drag switches browse destination without changing bottom section',
    (tester) async {
      final (registry, _) = await session.mount(tester, localLibrary: true);
      session.browserScroll(tester).position.jumpTo(120);
      await tester.pumpAndSettle();
      final reads = registry.reads.length;

      // Dragging left switches the browse page's L1 destination (推荐 -> 发现),
      // leaving bottom navigation pinned at index 0.
      await tester.dragFrom(const Offset(650, 350), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
      expect(find.byKey(const ValueKey('browse-entry-rail')), findsOneWidget);

      await tester.tap(find.widgetWithText(NavigationDestination, '本地'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );

      await tester.tap(find.widgetWithText(NavigationDestination, '浏览'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('browse-entry-rail')), findsOneWidget);
      await tester.tap(find.text('推荐'));
      await tester.pumpAndSettle();
      expect(session.browserScroll(tester).position.pixels, 120);
      expect(registry.reads.length, reads + 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('nested horizontal strip scrolls without changing bottom tab', (
    tester,
  ) async {
    await mountPager(tester, [], horizontal: true);
    await tester.dragFrom(const Offset(600, 200), const Offset(-450, 0));
    await tester.pumpAndSettle();
    expect(selectedIndex(tester), 0);
    final strip = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('horizontal-strip')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(strip.position.pixels, greaterThan(0));

    final drag = await tester.startGesture(const Offset(600, 400));
    await drag.moveBy(const Offset(-160, 0));
    await tester.pump();
    await drag.moveBy(const Offset(155, 0));
    await tester.pump(const Duration(milliseconds: 120));
    await drag.up();
    await tester.pumpAndSettle();
    expect(selectedIndex(tester), 0);
    expect(find.text('Page 0').hitTestable(), findsOneWidget);
  });

  testWidgets('reduced motion retains switching and page state', (
    tester,
  ) async {
    final opened = <int>[];
    await mountPager(tester, opened, reduced: true);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 4'));
    await tester.pumpAndSettle();
    expect(selectedIndex(tester), 4);
    await tester.dragFrom(const Offset(100, 350), const Offset(650, 0));
    await tester.pumpAndSettle();
    expect(selectedIndex(tester), 4);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 3'));
    await tester.pumpAndSettle();
    expect(selectedIndex(tester), 3);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Tab 0'));
    await tester.pumpAndSettle();
    expect(opened.where((index) => index == 0).length, 1);
  });

  testWidgets(
    'five source sections isolate reads and restore their positions',
    (tester) async {
      final registry = AllSectionsFixture((await fixture()).store);
      await mountRoot(tester, registry, '/sources/sample.one?section=browse');
      expect(find.byType(NavigationDestination), findsNWidgets(5));
      session.browserScroll(tester).position.jumpTo(120);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
      await tester.pump(const Duration(milliseconds: 80));
      expect(registry.reads.where((r) => r.$3['entry'] == 'private'), isEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, '个人'));
      await tester.pumpAndSettle();
      expect(find.text('private Work 0 v0'), findsOneWidget);
      final count = registry.reads.length;
      await tester.tap(find.widgetWithText(NavigationDestination, '浏览'));
      await tester.pumpAndSettle();
      expect(session.browserScroll(tester).position.pixels, 120);
      expect(registry.reads.length, count);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'root header does not swipe and pushed settings preserves return',
    (tester) async {
      final (_, container) = await session.mount(tester);
      final router = container.read(routerProvider);
      await tester.dragFrom(const Offset(600, 30), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(selectedIndex(tester), 0);
      router.push('/sources/sample.one/settings');
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<NavigationDestination>(
              find.byType(NavigationDestination),
            )
            .map((d) => d.label),
        ['浏览', '本地', '设置'],
      );
      expect(selectedIndex(tester), 2);
      expect(find.byType(SourceSettings), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(selectedIndex(tester), 0);
      expect(find.text('home Work 0 v0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the inbox opens over home and a second notification does not push another page',
    (tester) async {
      final registry = PersonalFixture((await fixture()).store);
      final container = await mountRoot(tester, registry, '/', withInbox: true);
      await exerciseInbox(tester, container);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('host retains five roots and deep-link selection', (
    tester,
  ) async {
    final registry = session.SessionFixture((await fixture()).store);
    final container = await mountRoot(tester, registry, '/settings');
    expect(find.byType(NavigationDestination), findsNWidgets(5));
    expect(selectedIndex(tester), 4);
    await tester.tap(find.widgetWithText(NavigationDestination, '图库'));
    await tester.pumpAndSettle();
    expect(selectedIndex(tester), 1);
    expect(
      container.read(routerProvider).routeInformationProvider.value.uri.path,
      '/library',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('returning to a stale retained page refreshes only that page', (
    tester,
  ) async {
    final (registry, _) = await session.mount(tester);
    final reads = registry.reads.length;
    await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
    await tester.pumpAndSettle();
    registry.revision++;
    registry.gallery.didMutate(
      'sample.one',
      'favorite',
      dependencies: ['home'],
    );
    await tester.pumpAndSettle();
    expect(registry.reads.length, reads);
    await tester.tap(find.widgetWithText(NavigationDestination, '浏览'));
    await tester.pumpAndSettle();
    expect(registry.reads.length, reads + 1);
    expect(find.text('home Work 0 v1'), findsOneWidget);
    expect(registry.reads.last.$3.containsKey('cursor'), isFalse);
  });

  testWidgets(
    'explicit query after a default entry does not inherit fresh-start',
    (tester) async {
      final registry = FreshFixture((await fixture()).store);
      final container = await mountRoot(
        tester,
        registry,
        '/sources/sample.one',
      );
      container.read(routerProvider).go('/sources/sample.one?query=second');
      await tester.pumpAndSettle();
      final reads = registry.reads.length;
      final scroll = session.browserScroll(tester).position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(registry.reads.length, reads + 1);
      expect(registry.reads.last.$2, 'search');
    },
  );

  testWidgets(
    'unknown source section normalizes to browse on a retained root',
    (tester) async {
      final (_, container) = await session.mount(tester);
      container.read(routerProvider).go('/sources/sample.one?section=unknown');
      await tester.pumpAndSettle();
      expect(selectedIndex(tester), 0);
      expect(find.text('home Work 0 v0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final path in ['/settings', '/sources/sample.one?section=browse']) {
    testWidgets('retained navigation labels update with locale: $path', (
      tester,
    ) async {
      final previous = HostStrings.locale;
      addTearDown(() => HostStrings.locale = previous);
      final registry = PersonalFixture((await fixture()).store);
      final container = await mountRoot(tester, registry, path);
      final locale = ValueNotifier(const Locale('zh'));
      addTearDown(locale.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<Locale>(
          valueListenable: locale,
          builder: (context, value, _) {
            HostStrings.locale = value;
            return UncontrolledProviderScope(
              container: container,
              child: MaterialApp.router(
                locale: value,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                routerConfig: container.read(routerProvider),
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      final reads = registry.reads.length;
      locale.value = const Locale('en');
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(NavigationDestination, 'Settings'),
        findsOneWidget,
      );
      expect(registry.reads.length, reads);
      expect(tester.takeException(), isNull);
    });
  }

  for (final explicit in [false, true]) {
    testWidgets(
      'fresh first entry retains external query semantics: $explicit',
      (tester) async {
        final registry = FreshFixture((await fixture()).store);
        await mountRoot(
          tester,
          registry,
          '/sources/sample.one${explicit ? '?section=browse' : ''}',
        );
        expect(registry.reads.length, 1);
        expect(session.browserScroll(tester).position.pixels, 0);
        final scroll = session.browserScroll(tester).position;
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(registry.reads.length, explicit ? 2 : 1);
      },
    );
  }

  testWidgets('switching to local escapes a pending first source declaration', (
    tester,
  ) async {
    final registry = DeferredSpecificationFixture((await fixture()).store);
    await mountRoot(tester, registry, '/sources/sample.one', settle: false);
    await tester.tap(find.widgetWithText(NavigationDestination, '本地'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    final usableBeforeDeclaration = find
        .byType(LocalFavoritesScreen)
        .hitTestable()
        .evaluate()
        .isNotEmpty;
    registry.description.complete(SourceDescription.fromJson({}));
    await tester.pumpAndSettle();
    expect(usableBeforeDeclaration, isTrue);
  });

  testWidgets(
    'local library remains usable while plugin declaration waits or fails',
    (tester) async {
      final registry = DeferredSpecificationFixture((await fixture()).store);
      await mountRoot(tester, registry, '/sources/sample.one/local');
      expect(find.byType(SourceLocalScreen).hitTestable(), findsOneWidget);
      expect(find.byType(LocalFavoritesScreen).hitTestable(), findsOneWidget);
      registry.description.completeError(
        const PluginExecutionException('Plugin unavailable', code: 'disabled'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LocalFavoritesScreen).hitTestable(), findsOneWidget);
      expect(
        tester
            .widgetList<NavigationDestination>(
              find.byType(NavigationDestination),
            )
            .map((d) => d.label),
        ['浏览', '本地', '设置'],
      );
      expect(selectedIndex(tester), 1);
      expect(tester.takeException(), isNull);
    },
  );
}

int selectedIndex(WidgetTester tester) =>
    tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

Future<void> exerciseInbox(
  WidgetTester tester,
  ProviderContainer container,
) async {
  final router = container.read(routerProvider);
  final bell = find.byKey(const Key('creator-inbox'));
  expect(bell.hitTestable(), findsOneWidget);
  await tester.tap(bell);
  await tester.pumpAndSettle();
  expect(router.state.uri.path, '/messages');
  expect(find.byType(CreatorInboxList), findsOneWidget);
  expect(find.byType(ChoiceChip), findsNWidgets(3));
  await tester.tap(find.byIcon(Icons.settings_outlined).hitTestable());
  await tester.pumpAndSettle();
  expect(router.state.uri.path, '/messages/settings');
  expect(find.byType(CreatorAlertSettings), findsOneWidget);
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  openCreatorMessages(router);
  await tester.pumpAndSettle();
  expect(find.byType(CreatorInboxList), findsOneWidget);
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(router.state.uri.path, '/');
  expect(find.byType(CreatorMessages), findsNothing);
  expect(bell.hitTestable(), findsOneWidget);
  expect(find.byType(NavigationDestination), findsNWidgets(5));
}

Future<ProviderContainer> mountRoot(
  WidgetTester tester,
  session.SessionFixture registry,
  String path, {
  bool settle = true,
  bool withInbox = false,
}) async {
  final container = ProviderContainer(
    overrides: [
      if (withInbox)
        creatorUpdatesProvider.overrideWith((ref) async {
          final db = HostDatabase(NativeDatabase.memory());
          final library = CreatorLibraryStore(Directory.systemTemp);
          final updates = CreatorUpdates(
            registry,
            library,
            CreatorUpdateStore(db),
          );
          ref.onDispose(() {
            updates.dispose();
            library.dispose();
            unawaited(db.close());
          });
          return updates;
        }),
      sharedPreferencesProvider.overrideWithValue(registry.store.preferences),
      sourceRegistryProvider.overrideWith((ref) async => registry),
      localFavoritesProvider.overrideWith(
        (ref) async => LocalFavoriteStore(Directory.systemTemp),
      ),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(routerProvider)..go(path);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        // Match the production root: host controls must not regenerate a full
        // fallback theme for every icon while profiling retained pages.
        builder: (context, child) =>
            HostTheme(data: Theme.of(context), child: child!),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
  return container;
}

class PersonalFixture extends session.SessionFixture {
  PersonalFixture(super.store);
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'describe') {
      (result['entries'] as List).add({'id': 'private', 'label': 'Private'});
      (jsonMap(result['navigation'])['destinations'] as List).add({
        'id': 'private',
        'label': 'Private',
        'section': 'personal',
        'entries': ['private'],
      });
    }
    return result;
  }
}

class MultiPersonalFixture extends PersonalFixture {
  MultiPersonalFixture(super.store);
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'describe') {
      for (final name in [
        'watchLater',
        'favorites',
        'videos',
        'series',
        'recent',
      ]) {
        (result['entries'] as List).add({'id': name, 'label': name});
        (jsonMap(result['navigation'])['destinations'] as List).add({
          'id': name,
          'label': name,
          'section': 'personal',
          'entries': [name],
        });
      }
    }
    return result;
  }
}

class HistoryFixture extends PersonalFixture {
  HistoryFixture(super.store);
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'describe') {
      (jsonMap(result['navigation'])['destinations'] as List).add({
        'id': 'history',
        'label': 'Image history',
        'kind': 'history',
        'section': 'personal',
      });
    }
    return result;
  }
}

// A declared Activity feed returning no items is different from a source
// without Activity. The latter never gets an Activity tab.
class AllSectionsFixture extends PersonalFixture {
  AllSectionsFixture(super.store);
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'browse' && parameters['entry'] == 'activity') {
      return {'items': <dynamic>[]};
    }
    if (operation == 'describe') {
      (result['entries'] as List).add({'id': 'activity', 'label': 'Activity'});
      (jsonMap(result['navigation'])['destinations'] as List).add({
        'id': 'activity',
        'label': 'Activity',
        'section': 'activity',
        'entries': ['activity'],
      });
    }
    return result;
  }
}

class FreshFixture extends session.SessionFixture {
  FreshFixture(super.store);
  @override
  bool Function() get dataSaver =>
      () => false;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'describe') {
      result['performance'] = {
        'freshStartEntries': ['home'],
      };
    }
    return result;
  }
}

class DeferredSpecificationFixture extends session.SessionFixture {
  DeferredSpecificationFixture(super.store);
  final description = Completer<SourceDescription>();
  @override
  Future<SourceDescription> specification(
    String instanceId, {
    PluginCancellation? cancellation,
  }) => description.future;
}

Future<void> mountPager(
  WidgetTester tester,
  List<int> opened, {
  bool reduced = false,
  bool horizontal = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: child!,
      ),
      home: PrimaryNavigationShell(
        selected: '0',
        onSelected: (_) {},
        destinations: [
          for (var i = 0; i < 5; i++)
            PrimaryDestination(
              id: '$i',
              label: 'Tab $i',
              icon: Icons.circle_outlined,
              builder: (_) => ProbePage(i, opened.add, horizontal: horizontal),
            ),
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class ProbePage extends StatefulWidget {
  const ProbePage(
    this.index,
    this.onOpen, {
    this.horizontal = false,
    super.key,
  });
  final int index;
  final ValueChanged<int> onOpen;
  final bool horizontal;
  @override
  State<ProbePage> createState() => _ProbePageState();
}

class _ProbePageState extends State<ProbePage> {
  @override
  void initState() {
    super.initState();
    widget.onOpen(widget.index);
  }

  @override
  Widget build(BuildContext context) => Material(
    child: Column(
      children: [
        if (widget.horizontal)
          SizedBox(
            height: 250,
            child: ListView(
              key: const Key('horizontal-strip'),
              scrollDirection: Axis.horizontal,
              children: [
                for (var i = 0; i < 6; i++)
                  SizedBox(width: 400, child: Text('Tile $i')),
              ],
            ),
          ),
        Expanded(child: Center(child: Text('Page ${widget.index}'))),
      ],
    ),
  );
}
