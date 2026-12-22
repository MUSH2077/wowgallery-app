import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_session.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/library/library_providers.dart';

import 'source_host_test.dart' show fixture, FixtureRegistry;

class SessionFixture extends FixtureRegistry {
  SessionFixture(super.store);
  final reads = <(String, String, Map<String, dynamic>)>[];
  Completer<Map<String, dynamic>>? deferred;
  Object? failure;
  int revision = 0;
  bool restricted = false;
  bool revokeBrowse = false;
  @override
  bool Function() get dataSaver =>
      () => true;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> params, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'getWork') {
      return {'id': params['id'], 'title': 'Detail v$revision', 'assets': []};
    }
    if (op == 'creator') {
      return {'id': params['id'], 'name': 'Creator v$revision'};
    }
    if (op == 'browse' || op == 'search' || op == 'creatorWorks') {
      reads.add((id, op, {...params}));
      if (revokeBrowse) {
        const failure = PluginExecutionException(
          'Access denied',
          code: 'permission',
        );
        await invalidateAccount(
          id,
          completingRead: cancellation,
          accessFailure: failure,
        );
        throw failure;
      }
      if (failure != null) throw failure!;
      if (deferred != null) return deferred!.future;
      final result = await super.call(
        id,
        op,
        params,
        cancellation: cancellation,
      );
      return {
        ...result,
        'items': [
          for (final item in result['items'] as List)
            {...item as Map, 'title': '${item['title']} v$revision'},
        ],
      };
    }
    final result = await super.call(id, op, params, cancellation: cancellation);
    if (op == 'describe') {
      result['operations'] = restricted
          ? ['search']
          : ['browse', 'search', 'creatorWorks'];
    }
    return result;
  }
}

class DelayedInvalidationFixture extends SessionFixture {
  DelayedInvalidationFixture(super.store, {this.before = false});
  final bool before;
  final invalidating = Completer<void>(), resume = Completer<void>();
  bool delay = true;
  @override
  Future<void> invalidateAccount(
    String id, {
    bool revokeFavoriteCovers = true,
    bool authenticationFailure = false,
    PluginExecutionException? accessFailure,
    PluginCancellation? completingRead,
    int? expectedAccount,
  }) async {
    Future<void> pause() async {
      if (delay) {
        delay = false;
        invalidating.complete();
        await resume.future;
      }
    }

    if (before) await pause();
    await super.invalidateAccount(
      id,
      revokeFavoriteCovers: revokeFavoriteCovers,
      authenticationFailure: authenticationFailure,
      accessFailure: accessFailure,
      completingRead: completingRead,
      expectedAccount: expectedAccount,
    );
    if (!before) await pause();
  }
}

Future<(SessionFixture, ProviderContainer)> mount(
  WidgetTester tester, {
  bool localLibrary = false,
  double textScale = 1,
}) async {
  final registry = SessionFixture((await fixture()).store);
  await registry.store.save(
    registry.store.find('sample.one').copyWith(navigation: {}),
  );
  final container = ProviderContainer(
    overrides: [
      sourceRegistryProvider.overrideWith((ref) async => registry),
      if (localLibrary)
        localFavoritesProvider.overrideWith(
          (ref) async => LocalFavoriteStore(Directory.systemTemp),
        ),
    ],
  );
  addTearDown(container.dispose);
  container.read(routerProvider).go('/sources/sample.one');
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: container.read(routerProvider),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (registry, container);
}

ScrollableState browserScroll(WidgetTester tester) =>
    tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(SourceBrowser),
            matching: find.byType(Scrollable),
          )
          .last,
    );

Future<void> nextPage(WidgetTester tester) async {
  browserScroll(
    tester,
  ).position.jumpTo(browserScroll(tester).position.maxScrollExtent);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('加载更多'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('加载更多'));
  await tester.pumpAndSettle();
}

Future<void> refresh(WidgetTester tester) =>
    tester.widget<RefreshIndicator>(find.byType(RefreshIndicator)).onRefresh();

void main() {
  test(
    'collection pages append by stable ID and reset when the filter changes',
    () async {
      final registry = SessionFixture((await fixture()).store);
      addTearDown(registry.disposeCache);
      final session = SourceSessionController(registry, 'sample.one');
      addTearDown(session.dispose);
      Future<Map<String, dynamic>> read(
        List<String> ids, {
        bool more = false,
        String scope = 'mine',
      }) async {
        registry.deferred = Completer<Map<String, dynamic>>()
          ..complete({
            'collections': [
              for (final id in ids) {'id': id, 'name': 'Group $id'},
            ],
            'cursor': more ? null : {'offset': 2},
          });
        final page = await session.load(
          'list',
          'browse',
          {
            'entry': 'collections',
            'filters': {'scope': scope},
            if (more) 'cursor': {'offset': 2},
          },
          refreshOn: {},
          more: more,
        );
        return page.data;
      }

      await read(['1', '2']);
      final next = await read(['2', '3'], more: true);
      expect((next['collections'] as List).map((v) => v['id']), [
        '1',
        '2',
        '3',
      ]);
      expect(next['cursor'], isNull);
      final changed = await read(['4'], scope: 'subscriptions');
      expect((changed['collections'] as List).single['id'], '4');
    },
  );
  testWidgets('permission failure keeps public destinations available', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 960);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (registry, _) = await mount(tester, textScale: 2);
    registry.revokeBrowse = true;
    await refresh(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('home Work'), findsNothing);
    expect(find.text('发现'), findsOneWidget);
    expect(find.text('Access denied'), findsOneWidget);
    expect(find.text('账号已变化，请重新加载'), findsNothing);
    await tester.ensureVisible(find.text('重试'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    registry.revokeBrowse = false;
    await tester.ensureVisible(find.text('发现'));
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(registry.reads.last.$3['entry'], 'ranking');
    expect(find.text('ranking Work 0 v0'), findsOneWidget);
  });

  testWidgets('cached columns keep their own offset after a feedback frame', (
    tester,
  ) async {
    final (registry, _) = await mount(tester);
    browserScroll(tester).position.jumpTo(120);
    await tester.pumpAndSettle();
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    browserScroll(tester).position.jumpTo(48);
    await tester.pumpAndSettle();
    await tester.tap(find.text('推荐'));
    await tester.pump();
    expect(find.text('ranking Work 0 v0'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(browserScroll(tester).position.pixels, 120);
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(browserScroll(tester).position.pixels, 48);
    expect(registry.reads, hasLength(2));
  });
  testWidgets(
    'browse section reopens its saved non-first column after local navigation',
    (tester) async {
      final (registry, container) = await mount(tester, localLibrary: true);
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      browserScroll(tester).position.jumpTo(120);
      await tester.pumpAndSettle();
      final router = container.read(routerProvider);
      await tester.tap(find.widgetWithText(NavigationDestination, '本地'));
      await tester.pumpAndSettle();
      router.go('/sources/sample.one?section=browse');
      await tester.pumpAndSettle();
      expect(find.text('ranking Work 0 v0'), findsOneWidget);
      expect(browserScroll(tester).position.pixels, 120);
      expect(registry.reads.last.$3['entry'], 'ranking');
    },
  );
  testWidgets(
    'late refresh stays in its column cache without replacing a restored column',
    (tester) async {
      final (registry, _) = await mount(tester);
      browserScroll(tester).position.jumpTo(120);
      await tester.pumpAndSettle();
      final offset = browserScroll(tester).position.pixels;
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      registry.deferred = Completer();
      unawaited(refresh(tester));
      await tester.pump();
      expect(registry.reads, hasLength(3));
      await tester.tap(find.text('推荐'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('home Work 0 v0'), findsOneWidget);
      registry.deferred!.complete({
        'items': [
          {'id': 'late-ranking', 'title': 'Late ranking', 'assets': []},
        ],
        'cursor': {'ranking': 'next'},
      });
      await tester.pumpAndSettle();
      expect(find.text('home Work 0 v0'), findsOneWidget);
      expect(find.text('Late ranking'), findsNothing);
      expect(browserScroll(tester).position.pixels, offset);
      registry.deferred = null;
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      expect(find.text('Late ranking'), findsOneWidget);
      expect(registry.reads, hasLength(3));
      await tester.tap(find.text('推荐'));
      await tester.pumpAndSettle();
      await nextPage(tester);
      expect(registry.reads.last.$3['entry'], 'home');
      expect(registry.reads.last.$3['cursor'], {'page': 1});
    },
  );
  testWidgets(
    'late column errors do not replace restored content or its position',
    (tester) async {
      final (registry, _) = await mount(tester);
      browserScroll(tester).position.jumpTo(120);
      await tester.pumpAndSettle();
      final offset = browserScroll(tester).position.pixels;
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      registry.deferred = Completer();
      unawaited(refresh(tester));
      await tester.pump();
      await tester.tap(find.text('推荐'));
      await tester.pump(const Duration(milliseconds: 400));
      registry.deferred!.completeError(
        const PluginExecutionException('Ranking failed', code: 'network'),
      );
      await tester.pumpAndSettle();
      expect(find.text('home Work 0 v0'), findsOneWidget);
      expect(find.text('Ranking failed'), findsNothing);
      expect(browserScroll(tester).position.pixels, offset);
      expect(tester.takeException(), isNull);
    },
  );
  test(
    'a skipped old capability invalidation cannot adopt the next account version',
    () async {
      final registry = DelayedInvalidationFixture(
        (await fixture()).store,
        before: true,
      );
      await registry.descriptionFor('sample.one');
      registry.restricted = true;
      final old = registry.descriptionFor('sample.one');
      final rejected = expectLater(
        old,
        throwsA(isA<PluginExecutionException>()),
      );
      await registry.invalidating.future;
      await registry.invalidateAccount('sample.one');
      registry.restricted = false;
      await registry.descriptionFor('sample.one');
      registry.resume.complete();
      await rejected;
      expect(
        registry
            .cachedDescription('sample.one')!
            .capabilities
            .supports('browse'),
        true,
      );
      expect(registry.accountVersion('sample.one'), 1);
    },
  );
  test(
    'late capability contraction cannot overwrite a newer account declaration',
    () async {
      final registry = DelayedInvalidationFixture((await fixture()).store);
      await registry.descriptionFor('sample.one');
      registry.restricted = true;
      final old = registry.descriptionFor('sample.one');
      final rejected = expectLater(
        old,
        throwsA(isA<PluginExecutionException>()),
      );
      await registry.invalidating.future;
      await registry.invalidateAccount('sample.one');
      registry.restricted = false;
      await registry.descriptionFor('sample.one');
      registry.resume.complete();
      await rejected;
      expect(
        registry
            .cachedDescription('sample.one')!
            .capabilities
            .supports('browse'),
        true,
      );
      expect(registry.accountVersion('sample.one'), 2);
    },
  );
  testWidgets(
    'a pagination failure received after settings return retries its original cursor',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      registry.deferred = Completer();
      browserScroll(
        tester,
      ).position.jumpTo(browserScroll(tester).position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多'));
      await tester.pump();
      router.go('/sources/sample.one/settings');
      await tester.pumpAndSettle();
      router.go('/sources/sample.one');
      await tester.pump(const Duration(milliseconds: 400));
      registry.deferred!.completeError(
        const PluginExecutionException('Pending page failed', code: 'network'),
      );
      await tester.pumpAndSettle();
      registry.deferred = null;
      browserScroll(tester).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('重试'));
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(registry.reads.last.$3['cursor'], {'page': 1});
    },
  );
  testWidgets(
    'returning during pagination receives its existing result without another read',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      registry.deferred = Completer();
      browserScroll(
        tester,
      ).position.jumpTo(browserScroll(tester).position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多'));
      await tester.pump();
      router.go('/sources/sample.one/settings');
      await tester.pumpAndSettle();
      router.go('/sources/sample.one');
      await tester.pump(const Duration(milliseconds: 400));
      expect(registry.reads, hasLength(2));
      registry.deferred!.complete({
        'items': [
          {'id': 'extra', 'title': 'Completed page two', 'assets': []},
        ],
        'cursor': null,
      });
      await tester.pumpAndSettle();
      browserScroll(
        tester,
      ).position.jumpTo(browserScroll(tester).position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('Completed page two'), findsOneWidget);
    },
  );
  testWidgets('a mutation prevents reusing a pending pre-mutation first page', (
    tester,
  ) async {
    final (registry, _) = await mount(tester);
    final old = Completer<Map<String, dynamic>>();
    registry.deferred = old;
    unawaited(refresh(tester));
    await tester.pump();
    await tester.tap(find.text('发现'));
    await tester.pump();
    registry.gallery.didMutate(
      'sample.one',
      'favorite',
      dependencies: ['home'],
    );
    registry.deferred = null;
    registry.revision = 1;
    await tester.tap(find.text('推荐'));
    await tester.pumpAndSettle();
    old.complete({
      'items': [
        {'id': 'old', 'title': 'Pre-mutation', 'assets': []},
      ],
    });
    await tester.pumpAndSettle();
    expect(find.text('home Work 0 v1'), findsOneWidget);
    expect(find.text('Pre-mutation'), findsNothing);
  });
  testWidgets(
    'successful capability contraction clears lists after settings review',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      registry.restricted = true;
      router.push('/sources/sample.one/settings');
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();
      expect(find.textContaining('v0'), findsNothing);
      expect(registry.reads, hasLength(1));
    },
  );
  testWidgets(
    'pushing a different instance retires the covered source session',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      router.push('/sources/sample.one/works/work');
      await tester.pumpAndSettle();
      router.push('/sources/sample.two/works/other');
      await tester.pumpAndSettle();
      registry.revision = 1;
      router.pop();
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('home Work 0 v1'), findsOneWidget);
      expect(registry.reads, hasLength(2));
    },
  );
  testWidgets(
    'auxiliary page retention is bounded while main columns stay retained',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      for (var i = 0; i < 20; i++) {
        router.go('/sources/sample.one/browse/creatorWorks?id=$i');
        await tester.pumpAndSettle();
      }
      final reads = registry.reads.length;
      router.go('/sources/sample.one');
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(reads));
      router.go('/sources/sample.one/browse/creatorWorks?id=19');
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(reads));
      router.go('/sources/sample.one/browse/creatorWorks?id=0');
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(reads + 1));
    },
  );
  testWidgets(
    'new query clears prior results immediately and replaces the same entry snapshot',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      router.go('/sources/sample.one?query=first');
      await tester.pumpAndSettle();
      registry.deferred = Completer();
      router.go('/sources/sample.one?query=second');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('v0'), findsNothing);
      registry.deferred!.complete({
        'items': [
          {'id': 'new', 'title': 'New query', 'assets': []},
        ],
        'cursor': null,
      });
      await tester.pumpAndSettle();
      expect(find.text('New query'), findsOneWidget);
      registry.deferred = null;
      router.go('/sources/sample.one?query=first');
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(4));
    },
  );
  testWidgets('source name and host density changes do not reload lists', (
    tester,
  ) async {
    final (registry, container) = await mount(tester);
    await registry.store.save(
      registry.store.find('sample.one').copyWith(name: 'New name'),
    );
    await registry.gallery.setHostDisplay('sample.one', 'columnWidth', 120);
    final router = container.read(routerProvider);
    router.go('/sources/sample.one/settings');
    await tester.pumpAndSettle();
    router.go('/sources/sample.one');
    await tester.pumpAndSettle();
    expect(registry.reads, hasLength(1));
    expect(find.text('New name'), findsWidgets);
  });
  testWidgets(
    'covered detail and creator pages recover under the new account on successive returns',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      router.push('/sources/sample.one/works/work');
      await tester.pumpAndSettle();
      expect(find.text('Detail v0'), findsWidgets);
      router.push('/sources/sample.one/creators/creator');
      await tester.pumpAndSettle();
      expect(find.text('Creator v0'), findsWidgets);
      router.push('/sources/sample.one/settings');
      await tester.pumpAndSettle();
      await registry.invalidateAccount('sample.one');
      registry.revision = 1;
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Creator v0'), findsNothing);
      expect(find.text('Creator v1'), findsWidgets);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Detail v0'), findsNothing);
      expect(find.text('Detail v1'), findsWidgets);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('home Work 0 v1'), findsOneWidget);
    },
  );
  testWidgets(
    'visited columns restore lazily and a repeated selection is inert',
    (tester) async {
      final (registry, _) = await mount(tester);
      expect(registry.reads, hasLength(1));
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(2));
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('热门标签'));
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(3));
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('每日排行').last);
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(3));
      await tester.tap(find.text('推荐'));
      await tester.pumpAndSettle();
      browserScroll(tester).position.jumpTo(120);
      await tester.pumpAndSettle();
      final offset = browserScroll(tester).position.pixels;
      await tester.tap(find.text('推荐'));
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(3));
      expect(browserScroll(tester).position.pixels, offset);
    },
  );

  testWidgets(
    'leaving or switching the source releases lists and isolates instances',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      router.go('/sources/sample.two');
      await tester.pumpAndSettle();
      expect(registry.reads.last.$1, 'sample.two');
      router.go('/sources/sample.one');
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(3));
      router.go('/sources');
      await tester.pumpAndSettle();
      router.go('/sources/sample.one');
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(4));
    },
  );

  testWidgets(
    'navigation shares an in-progress first page and rejects results after leaving',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      final pending = Completer<Map<String, dynamic>>();
      registry.deferred = pending;
      await tester.tap(find.text('发现'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      router.go('/sources/sample.one/settings');
      await tester.pumpAndSettle();
      router.go('/sources/sample.one?destination=discover');
      await tester.pump(const Duration(milliseconds: 400));
      expect(registry.reads, hasLength(2));
      pending.complete({
        'items': [
          {'id': 'late', 'title': 'Shared result', 'assets': []},
        ],
        'cursor': null,
      });
      await tester.pumpAndSettle();
      expect(find.text('Shared result'), findsOneWidget);
      final abandoned = Completer<Map<String, dynamic>>();
      registry.deferred = abandoned;
      unawaited(refresh(tester));
      await tester.pump();
      router.go('/sources');
      await tester.pumpAndSettle();
      registry.deferred = null;
      abandoned.complete({
        'items': [
          {'id': 'old', 'title': 'Abandoned result', 'assets': []},
        ],
      });
      router.go('/sources/sample.one?destination=discover');
      await tester.pumpAndSettle();
      expect(find.text('Abandoned result'), findsNothing);
    },
  );

  testWidgets(
    'manual refresh preserves content while waiting and on failure then replaces page one',
    (tester) async {
      final (registry, _) = await mount(tester);
      await nextPage(tester);
      browserScroll(tester).position.jumpTo(180);
      await tester.pumpAndSettle();
      final before = browserScroll(tester).position.pixels;
      final pending = Completer<Map<String, dynamic>>();
      registry.deferred = pending;
      final request = refresh(tester);
      await tester.pump();
      expect(find.textContaining('v0'), findsWidgets);
      expect(browserScroll(tester).position.pixels, before);
      pending.completeError(
        const PluginExecutionException('Offline', code: 'network'),
      );
      await request;
      await tester.pumpAndSettle();
      expect(find.textContaining('v0'), findsWidgets);
      expect(browserScroll(tester).position.pixels, before);
      registry.deferred = null;
      registry.revision = 1;
      await refresh(tester);
      await tester.pumpAndSettle();
      expect(find.text('home Work 0 v1'), findsOneWidget);
      expect(find.textContaining('v0'), findsNothing);
      expect(browserScroll(tester).position.pixels, 0);
      await nextPage(tester);
      expect(registry.reads.last.$3['cursor'], {'page': 1});
    },
  );

  testWidgets(
    'pagination failure retries the same cursor without losing works',
    (tester) async {
      final (registry, _) = await mount(tester);
      registry.failure = const PluginExecutionException(
        'Page offline',
        code: 'network',
      );
      await nextPage(tester);
      expect(find.textContaining('v0'), findsWidgets);
      final cursor = registry.reads.last.$3['cursor'];
      registry.failure = null;
      browserScroll(tester).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('重试'));
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(registry.reads.last.$3['cursor'], cursor);
      expect(find.text('Page offline'), findsNothing);
    },
  );

  testWidgets(
    'no-op setting saves retain lists but actual plugin changes invalidate',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      router.go('/sources/sample.one/settings/plugin');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      router.go('/sources/sample.one');
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(1));
      router.go('/sources/sample.one/settings/plugin');
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '来源模式'), 'changed');
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      router.go('/sources/sample.one');
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(2));
    },
  );

  testWidgets(
    'successful mutations stale affected entries without replaying their pages',
    (tester) async {
      final (registry, _) = await mount(tester);
      await nextPage(tester);
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      registry.gallery.didMutate(
        'sample.one',
        'favorite',
        dependencies: ['home'],
      );
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(3));
      await tester.tap(find.text('推荐'));
      await tester.pumpAndSettle();
      expect(registry.reads, hasLength(4));
      expect(registry.reads.last.$3.containsKey('cursor'), false);
      expect(browserScroll(tester).position.pixels, 0);
    },
  );

  testWidgets(
    'account invalidation clears covered content and a late response cannot revive it',
    (tester) async {
      final (registry, container) = await mount(tester);
      final router = container.read(routerProvider);
      final pending = Completer<Map<String, dynamic>>();
      registry.deferred = pending;
      unawaited(refresh(tester));
      await tester.pump();
      router.push('/sources/sample.one/settings');
      await tester.pumpAndSettle();
      await registry.invalidateAccount('sample.one');
      registry.deferred = null;
      registry.revision = 1;
      pending.complete({
        'items': [
          {'id': 'old', 'title': 'Old account', 'assets': []},
        ],
      });
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Old account'), findsNothing);
      expect(find.text('home Work 0 v1'), findsOneWidget);
    },
  );
  testWidgets(
    'settings round trip retains loaded pages and scroll without reads',
    (tester) async {
      final registry = await fixture();
      final container = ProviderContainer(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(routerProvider);
      router.go('/sources/sample.one');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final browser = find.byType(SourceBrowser);
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: browser, matching: find.byType(Scrollable)).last,
      );
      scroll.position.jumpTo(250);
      await tester.pumpAndSettle();
      final offset = scroll.position.pixels;
      List<String> visibleWorks() => tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data ?? '')
          .where((text) => text.contains('Work '))
          .toList();
      final works = visibleWorks();
      final reads = registry.calls.where((op) => op == 'browse').length;
      expect(reads, greaterThanOrEqualTo(2));
      router.go('/sources/sample.one/settings');
      await tester.pumpAndSettle();
      router.go('/sources/sample.one?destination=home');
      await tester.pumpAndSettle();
      expect(registry.calls.where((op) => op == 'browse').length, reads);
      final restored = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(SourceBrowser),
              matching: find.byType(Scrollable),
            )
            .last,
      );
      expect(restored.position.pixels, offset);
      expect(visibleWorks(), works);
    },
  );
}
