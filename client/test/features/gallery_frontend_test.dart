import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_library.dart';
import 'package:wowgallery/features/source_host/gallery_search.dart';
import 'package:wowgallery/features/source_host/global_search_screen.dart';
import 'package:wowgallery/features/source_host/gallery_rich_text.dart';
import 'package:wowgallery/features/source_host/gallery_controls.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;

class FrontendRegistry extends FixtureRegistry {
  FrontendRegistry(super.store);
  final suggestions = <String, Completer<Map<String, dynamic>>>{};
  bool immediate = false;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'searchSuggestions') {
      if (immediate) {
        return {
          'tags': List.generate(
            12,
            (i) => {'name': 'tag $i', 'translatedName': '译名 $i'},
          ),
        };
      }
      return (suggestions['${args['query']}'] ??= Completer()).future;
    }
    final result = await super.call(id, op, args, cancellation: cancellation);
    if (op == 'describe') {
      result['operations'] = ['browse', 'search', 'searchSuggestions'];
    }
    return result;
  }
}

class SequenceRegistry extends FrontendRegistry {
  SequenceRegistry(super.store);
  int pages = 0;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op != 'browse') {
      return super.call(id, op, args, cancellation: cancellation);
    }
    final page = (args['cursor'] as num? ?? 0).toInt();
    pages++;
    return {
      'items': page == 0
          ? List.generate(
              30,
              (i) => {'id': '$i', 'title': 'Work $i', 'assets': []},
            )
          : page == 1
          ? [
              {
                'id': 'hidden',
                'title': 'Blocked',
                'creator': {'id': 'blocked'},
                'assets': [],
              },
            ]
          : [
              {'id': 'next', 'title': 'Next', 'assets': []},
            ],
      'cursor': page < 2 ? page + 1 : null,
    };
  }
}

Widget app(
  SourceRegistry registry,
  Widget child, {
  double scale = 1,
  double keyboard = 0,
}) => ProviderScope(
  overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
  child: MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(scale),
        viewInsets: EdgeInsets.only(bottom: keyboard),
      ),
      child: child!,
    ),
    home: child,
  ),
);
void main() {
  testWidgets(
    'late autocomplete cannot replace a newer query; history deletes locally',
    (tester) async {
      final registry = FrontendRegistry((await fixture()).store);
      final controller = TextEditingController();
      await registry.gallery.updateNavigation(
        'sample.one',
        (s) => {
          ...s,
          'searchHistory': ['first', 'second'],
        },
      );
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GallerySearch(
              registry,
              'sample.one',
              SourceDescription.fromJson({
                'operations': ['searchSuggestions'],
              }),
              controller,
              () async {},
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(find.text('first'), findsOneWidget);
      await tester.tap(find.byTooltip('删除搜索词 first'));
      await tester.pumpAndSettle();
      expect(registry.store.find('sample.one').navigation['searchHistory'], [
        'second',
      ]);
      await tester.enterText(find.byType(TextField), 'old');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextField), 'new');
      await tester.pump(const Duration(milliseconds: 400));
      registry.suggestions['new']!.complete({
        'tags': [
          {'name': 'new suggestion', 'translatedName': '新'},
        ],
      });
      await tester.pumpAndSettle();
      registry.suggestions['old']!.complete({
        'tags': [
          {'name': 'STALE'},
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('new suggestion'), findsOneWidget);
      expect(find.text('STALE'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
  testWidgets(
    'search suggestions fit narrow screen with keyboard and large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final registry = FrontendRegistry((await fixture()).store)
        ..immediate = true;
      await tester.pumpWidget(
        app(
          registry,
          GlobalSearchScreen(registry: registry, initialInstance: 'sample.one'),
          scale: 1.3,
          keyboard: 260,
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'tag');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.text('tag 0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'history grid, local tags and rule form are three separate reachable sections',
    (tester) async {
      final registry = FrontendRegistry((await fixture()).store);
      await registry.gallery.record(
        SourceWork.fromJson('sample.one', {
          'id': '7',
          'title': 'Visited',
          'assets': [],
        }),
      );
      await registry.gallery.toggleSavedTag('sample.one', 'saved tag');
      await tester.pumpWidget(
        app(
          registry,
          GalleryLibrary(
            registry,
            'sample.one',
            key: const ValueKey(GalleryLibrarySection.history),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TabBar), findsNothing);
      expect(find.text('Visited'), findsOneWidget);
      expect(find.byType(GalleryCardSliver), findsOneWidget);
      await tester.pumpWidget(
        app(
          registry,
          GalleryLibrary(
            registry,
            'sample.one',
            key: const ValueKey(GalleryLibrarySection.tags),
            section: GalleryLibrarySection.tags,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('saved tag'), findsOneWidget);
      await tester.pumpWidget(
        app(
          registry,
          GalleryLibrary(
            registry,
            'sample.one',
            key: const ValueKey(GalleryLibrarySection.blocking),
            section: GalleryLibrarySection.blocking,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('新增屏蔽规则'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'blocked tag');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(jsonMaps(registry.gallery.local('sample.one')['blocked']).single, {
        'kind': 'tag',
        'value': 'blocked tag',
      });
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'cross-work loader skips a filtered page and includes background-loaded refs',
    (tester) async {
      final registry = SequenceRegistry((await fixture()).store);
      await registry.store.save(
        registry.store.find('sample.one').copyWith(navigation: {}),
      );
      await registry.gallery.block('sample.one', 'creator', 'blocked');
      await tester.pumpWidget(
        app(registry, const SourceBrowser(instanceId: 'sample.one')),
      );
      await tester.pumpAndSettle();
      final old = tester
          .widget<SourceWorkCard>(find.byType(SourceWorkCard).first)
          .sequence!;
      await registry.gallery.setDisplay('sample.one', 'showTitle', false);
      await tester.pumpAndSettle();
      final another = tester
          .widget<SourceWorkCard>(find.byType(SourceWorkCard).first)
          .sequence!;
      final load = another.loadMore!();
      await tester.pumpAndSettle();
      final loaded = await load;
      expect(loaded.map((v) => v.id), ['next']);
      expect(registry.pages, 3);
      // The source has now reached its last page, but the old route snapshot has not.
      final next = old.move(const WorkRef('sample.one', '29'), 1);
      await tester.pumpAndSettle();
      expect((await next)!.id, 'next');
      expect(registry.pages, 3);
    },
  );
  testWidgets('tag candidates can toggle and add without remote writes', (
    tester,
  ) async {
    var value = 'selected';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, set) => GalleryTagInput(
              label: 'Tags',
              value: value,
              candidates: const ['selected', 'candidate'],
              onChanged: (v) => set(() => value = v),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('candidate'));
    await tester.pump();
    expect(value, 'selected, candidate');
    await tester.tap(find.text('selected'));
    await tester.pump();
    expect(value, 'candidate');
    await tester.enterText(find.byType(TextField), 'new');
    await tester.tap(find.byTooltip('添加标签'));
    await tester.pump();
    expect(value, 'candidate, new');
  });
  testWidgets(
    'rich text skips active content and displays unknown tokens literally',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: GalleryRichText(
              '<b>Title</b><script>SECRET</script><a href="https://[broken">safe text</a> (unknown)',
              baseUrl: 'https://example.test',
            ),
          ),
        ),
      );
      expect(find.textContaining('SECRET', findRichText: true), findsNothing);
      expect(
        find.textContaining('(unknown)', findRichText: true),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('restricted preview defers image construction until revealed', (
    tester,
  ) async {
    final registry = FrontendRegistry((await fixture()).store);
    await registry.gallery.setDisplay('sample.one', 'restrictedMask', true);
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: GalleryRestrictedPreview(
            registry,
            SourceWork.fromJson('sample.one', {'id': 'r', 'rating': 'r18'}),
            child: const Text('image content'),
          ),
        ),
      ),
    );
    expect(find.text('image content'), findsNothing);
    await tester.tap(find.text('r18 · 点击显示'));
    await tester.pump();
    expect(find.text('image content'), findsOneWidget);
  });
}
