import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/library_list_query.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/features/source_host/local_favorites_screen.dart';
import 'package:wowgallery/features/source_host/source_local_scope.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/gallery_controls.dart';
import '../../benchmark/library_capacity.dart';
import 'source_host_test.dart' show fixture, FixtureRegistry;

class ControlledPageStore extends LocalFavoriteStore {
  ControlledPageStore(super.directory);
  String? delayedText, delayedInstance;
  bool failMore = false;
  int moreRequests = 0;
  bool failOptions = false;
  @override
  Future<LibraryListOptions> listOptions() async {
    if (failOptions) {
      failOptions = false;
      throw StateError('Fixture options failed');
    }
    return super.listOptions();
  }

  Completer<void>? pending;
  @override
  Future<LocalFavoritePage> page(
    LibraryListQuery query, {
    LibraryListCursor? after,
    int limit = 60,
  }) async {
    if (after != null) moreRequests++;
    final result = await super.page(query, after: after, limit: limit);
    if (after != null && failMore) {
      failMore = false;
      throw StateError('Fixture page failed');
    }
    if ((delayedText != null && query.text == delayedText) ||
        (delayedInstance != null && query.instanceId == delayedInstance)) {
      pending = Completer<void>();
      await pending!.future;
    }
    return result;
  }
}

void main() {
  Future<(ControlledPageStore, FixtureRegistry)> prepare(
    WidgetTester tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('library-page-ui-');
    final store = ControlledPageStore(directory);
    final registry = await fixture();
    addTearDown(() async {
      if (store.pending?.isCompleted == false) store.pending!.complete();
      store.dispose();
      await registry.disposeCache();
      registry.bridge.http.close(force: true);
      await tester.runAsync(() => directory.delete(recursive: true));
    });
    await tester.runAsync(() async {
      await store.file.writeAsString(
        jsonEncode(capacityFixture(180)['library']),
      );
      await store.load();
    });
    return (store, registry);
  }

  Widget app(
    ControlledPageStore store,
    FixtureRegistry registry, {
    Widget child = const LocalFavoritesScreen(),
  }) => ProviderScope(
    overrides: [
      localFavoritesProvider.overrideWith((ref) async => store),
      sourceRegistryProvider.overrideWith((ref) async => registry),
    ],
    child: MaterialApp(home: child),
  );
  List<SourceWork> displayed(WidgetTester tester) => tester
      .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
      .mixedWorks!;
  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  testWidgets('open filter sheet retries its own failed option read', (
    tester,
  ) async {
    final (store, registry) = await prepare(tester);
    store.failOptions = true;
    await tester.pumpWidget(app(store, registry));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('浏览选项'));
    await tester.pumpAndSettle();
    expect(find.byType(SourceFailure), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(SourceFailure),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(GalleryFields), findsOneWidget);
    expect(find.byType(SourceFailure), findsNothing);
  });
  testWidgets(
    'pages append, retry without loss, and preserve position after a preference edit',
    (tester) async {
      final (store, registry) = await prepare(tester);
      await tester.pumpWidget(app(store, registry));
      await tester.pumpAndSettle();
      expect(displayed(tester), hasLength(60));
      expect(
        tester.widget<Text>(find.byKey(const Key('library-group-count'))).data,
        '180',
      );
      store.failMore = true;
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      expect(displayed(tester), hasLength(60));
      expect(
        store.moreRequests,
        greaterThan(0),
        reason:
            '${position(tester).pixels}/${position(tester).maxScrollExtent}',
      );
      await tester.ensureVisible(
        find.byType(SourceFailure, skipOffstage: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(SourceFailure),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(displayed(tester), hasLength(120));
      final offset = position(tester).pixels;
      final ref = displayed(tester).first.ref;
      await tester.runAsync(
        () => store.setStar(ref, !store.find(ref)!.starred),
      );
      await tester.pumpAndSettle();
      expect(displayed(tester), hasLength(120));
      expect(position(tester).pixels, closeTo(offset, 1));
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      expect(displayed(tester), hasLength(180));
      expect(
        displayed(tester).map((w) => jsonEncode(w.ref.toJson())).toSet(),
        hasLength(180),
      );
      expect(registry.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'late search and disposed page results cannot replace the current selection',
    (tester) async {
      final (store, registry) = await prepare(tester);
      store.delayedText = 'group 7';
      await tester.pumpWidget(app(store, registry));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'group 7');
      await tester.pump();
      final pending = store.pending!;
      await tester.enterText(find.byType(TextField), 'group 8');
      await tester.pumpAndSettle();
      expect(displayed(tester), hasLength(9));
      expect(displayed(tester).every((w) => w.title.endsWith('group 8')), true);
      pending.complete();
      store.pending = null;
      await tester.pumpAndSettle();
      expect(displayed(tester).every((w) => w.title.endsWith('group 8')), true);
      await tester.enterText(find.byType(TextField), 'group 7');
      await tester.pump();
      final closing = store.pending!;
      await tester.pumpWidget(const SizedBox.shrink());
      closing.complete();
      store.pending = null;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('fixed source changes reject a pending previous instance page', (
    tester,
  ) async {
    final (store, registry) = await prepare(tester);
    store.delayedInstance = 'capacity.one';
    final scope = ValueNotifier('capacity.one');
    addTearDown(scope.dispose);
    await tester.pumpWidget(
      app(
        store,
        registry,
        child: ValueListenableBuilder<String>(
          valueListenable: scope,
          builder: (_, id, __) => SourceLocalScope(
            instanceId: id,
            index: 0,
            onSelected: (_) {},
            child: const LocalFavoritesScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    final pending = store.pending!;
    scope.value = 'capacity.two';
    await tester.pumpAndSettle();
    expect(
      displayed(tester).every((w) => w.instanceId == 'capacity.two'),
      true,
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('library-group-count'))).data,
      '90',
    );
    pending.complete();
    store.pending = null;
    await tester.pumpAndSettle();
    expect(
      displayed(tester).every((w) => w.instanceId == 'capacity.two'),
      true,
    );
    expect(tester.takeException(), isNull);
  });
}
