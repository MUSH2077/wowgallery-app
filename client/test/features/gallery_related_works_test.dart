import 'dart:async';
import 'dart:convert';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/gallery_detail_layout.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'gallery_preview_settings_test.dart' show app;
import 'source_host_test.dart' show FixtureRegistry, fixture;

class RelatedRegistry extends FixtureRegistry {
  RelatedRegistry(super.store);
  final requests = <Map<String, dynamic>>[];
  bool failNext = false;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation != 'related') {
      return super.call(id, operation, parameters, cancellation: cancellation);
    }
    requests.add(parameters);
    if (failNext) {
      failNext = false;
      throw const PluginExecutionException('Related page failed');
    }
    final more = parameters['cursor'] != null;
    return {
      'items': [
        for (var i = more ? 11 : 0; i < (more ? 15 : 12); i++)
          {'id': 'related-$i', 'title': 'Related $i', 'assets': []},
      ],
      'cursor': more ? null : {'page': 2},
    };
  }
}

class ScriptedRelatedRegistry extends RelatedRegistry {
  ScriptedRelatedRegistry(super.store);
  int epoch = 0;
  final pending = <Completer<Map<String, dynamic>>>[];
  final instances = <String>[];
  @override
  String browseSessionContext(String id) => '$id:$epoch';
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    if (operation != 'related') {
      return super.call(id, operation, parameters, cancellation: cancellation);
    }
    requests.add(parameters);
    instances.add(id);
    final response = Completer<Map<String, dynamic>>();
    pending.add(response);
    return response.future;
  }
}

class RemovalRelatedRegistry extends ScriptedRelatedRegistry {
  RemovalRelatedRegistry(super.store);
  @override
  String browseSessionContext(String id) =>
      store.metadata(id) == null ? 'missing' : super.browseSessionContext(id);
}

Widget relatedPage(
  RelatedRegistry registry, [
  WorkRef work = const WorkRef('sample.one', 'work'),
]) => app(
  registry,
  Scaffold(body: SingleChildScrollView(child: RelatedWorks(registry, work))),
);

List<Map<String, dynamic>> loaded(WidgetTester tester) =>
    tester.widget<SourceWorkSliver>(find.byType(SourceWorkSliver)).items;

Map<String, dynamic> relatedPageData(List<String> ids, [Object? cursor]) => {
  'items': [
    for (final id in ids) {'id': id, 'title': id, 'assets': []},
  ],
  if (cursor != null) 'cursor': cursor,
};

void main() {
  testWidgets('detail list reuses its painted layer after independent shrink', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final registry = ScriptedRelatedRegistry((await fixture()).store);
    final scroll = ScrollController();
    final height = ValueNotifier<double>(300);
    addTearDown(scroll.dispose);
    addTearDown(height.dispose);
    final recommendations = RelatedWorks(
      registry,
      const WorkRef('sample.one', 'work'),
    );
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: GalleryDetailLayout(
            work: SourceWork.fromJson('sample.one', {'id': 'work'}),
            mediaScrollController: scroll,
            media: ValueListenableBuilder<double>(
              valueListenable: height,
              builder: (_, value, _) => SizedBox(height: value),
            ),
            information: [
              Column(children: [const SizedBox(height: 450), recommendations]),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(registry.requests, isEmpty);
    final related = find.byType(RelatedWorks, skipOffstage: false);
    final state = tester.state(related);
    expect(scroll.offset, 0);
    height.value = 0;
    await tester.pump();
    expect(tester.state(related), same(state));
    expect(scroll.offset, 0);
    expect(registry.requests, hasLength(1));
    registry.pending.single.complete(
      relatedPageData(['retained-layer-shrink']),
    );
    await tester.pumpAndSettle();
    expect(loaded(tester).single['id'], 'retained-layer-shrink');
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets(
    'independent content shrink starts newly visible recommendations',
    (tester) async {
      final registry = ScriptedRelatedRegistry((await fixture()).store);
      final scroll = ScrollController();
      final height = ValueNotifier<double>(900);
      addTearDown(scroll.dispose);
      addTearDown(height.dispose);
      final recommendations = RelatedWorks(
        registry,
        const WorkRef('sample.one', 'work'),
      );
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  ValueListenableBuilder<double>(
                    valueListenable: height,
                    builder: (_, value, _) => SizedBox(height: value),
                  ),
                  recommendations,
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(registry.requests, isEmpty);
      expect(scroll.offset, 0);
      height.value = 100;
      await tester.pump();
      expect(scroll.offset, 0);
      expect(registry.requests, hasLength(1));
      registry.pending.single.complete(
        relatedPageData(['after-content-shrink']),
      );
      await tester.pumpAndSettle();
      expect(loaded(tester).single['id'], 'after-content-shrink');
      expect(tester.binding.hasScheduledFrame, isFalse);
    },
  );

  testWidgets('covered route defers a new account page until it returns', (
    tester,
  ) async {
    final registry = ScriptedRelatedRegistry((await fixture()).store);
    await tester.pumpWidget(relatedPage(registry));
    registry.pending.single.complete(relatedPageData(['old-account']));
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Covering route')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    registry.epoch++;
    await registry.store.save(registry.store.find('sample.one'));
    await tester.pump();
    await tester.pump();
    expect(registry.requests, hasLength(1));
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(registry.requests, hasLength(2));
    registry.pending.last.complete(relatedPageData(['current-account']));
    await tester.pumpAndSettle();
    expect(loaded(tester).single['id'], 'current-account');
    expect(find.text('old-account'), findsNothing);
  });

  testWidgets('viewport resize starts newly visible recommendations', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final registry = ScriptedRelatedRegistry((await fixture()).store);
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                const SizedBox(height: 900),
                RelatedWorks(registry, const WorkRef('sample.one', 'work')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(registry.requests, isEmpty);
    tester.view.physicalSize = const Size(800, 1200);
    await tester.pump();
    expect(registry.requests, hasLength(1));
    registry.pending.single.complete(relatedPageData(['after-resize']));
    await tester.pumpAndSettle();
    expect(loaded(tester).single['id'], 'after-resize');
  });

  testWidgets('offscreen related work waits until the viewport approaches', (
    tester,
  ) async {
    final registry = ScriptedRelatedRegistry((await fixture()).store);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: [
                const SizedBox(height: 2400),
                RelatedWorks(registry, const WorkRef('sample.one', 'work')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(registry.requests, isEmpty);
    scroll.jumpTo(1700);
    await tester.pump();
    expect(registry.requests, hasLength(1));
    registry.pending.single.complete(relatedPageData(['near-viewport']));
    await tester.pumpAndSettle();
    expect(loaded(tester).single['id'], 'near-viewport');
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    scroll.jumpTo(1700);
    await tester.pumpAndSettle();
    expect(registry.requests, hasLength(1));
  });

  testWidgets('related works keep the full page and append on scroll', (
    tester,
  ) async {
    final registry = RelatedRegistry((await fixture()).store);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: [
                const SizedBox(height: 1800),
                RelatedWorks(registry, const WorkRef('sample.one', 'work')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(registry.requests, isEmpty);
    scroll.jumpTo(1300);
    await tester.pumpAndSettle();
    expect(registry.requests, hasLength(1));
    expect(
      tester.widget<SourceWorkSliver>(find.byType(SourceWorkSliver)).items,
      hasLength(12),
    );
    expect(find.text('查看全部关联作品'), findsNothing);
    registry.failNext = true;
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -10000),
    );
    await tester.pumpAndSettle();
    expect(registry.requests, hasLength(2));
    expect(find.textContaining('Related page failed'), findsOneWidget);
    expect(
      tester.widget<SourceWorkSliver>(find.byType(SourceWorkSliver)).items,
      hasLength(12),
    );
    await tester.ensureVisible(find.text('重试'));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(registry.requests, hasLength(3));
    expect(registry.requests.last['cursor'], {'page': 2});
    final items = tester
        .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
        .items;
    expect(items, hasLength(15));
    expect(items.map((item) => item['id']).toSet(), hasLength(15));
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -10000),
    );
    await tester.pumpAndSettle();
    expect(registry.requests, hasLength(3));
  });
  testWidgets('empty terminal page removes the whole related region', (
    tester,
  ) async {
    final registry = ScriptedRelatedRegistry((await fixture()).store);
    await tester.pumpWidget(relatedPage(registry));
    registry.pending.single.complete(relatedPageData([]));
    await tester.pumpAndSettle();
    expect(find.byType(SourceWorkSliver), findsNothing);
    expect(find.text('相关作品'), findsNothing);
  });

  testWidgets(
    'optional empty message retains region without advertising another page',
    (tester) async {
      final registry = ScriptedRelatedRegistry((await fixture()).store);
      await tester.pumpWidget(relatedPage(registry));
      registry.pending.single.complete({
        ...relatedPageData([]),
        'emptyMessage': 'No native recommendations supplied',
        'notice': 'Further results are not confirmed',
      });
      await tester.pumpAndSettle();
      expect(find.text('相关作品'), findsOneWidget);
      expect(find.text('No native recommendations supplied'), findsOneWidget);
      expect(find.text('Further results are not confirmed'), findsOneWidget);
      expect(loaded(tester), isEmpty);
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -2000),
      );
      await tester.pumpAndSettle();
      expect(registry.requests, [
        {'id': 'work'},
      ]);
    },
  );

  testWidgets(
    'work change rejects stale status and network retry restores opted-in empty region',
    (tester) async {
      final registry = ScriptedRelatedRegistry((await fixture()).store);
      await tester.pumpWidget(relatedPage(registry));
      await tester.pumpWidget(
        relatedPage(registry, const WorkRef('sample.one', 'child')),
      );
      registry.pending[1].complete({
        ...relatedPageData([]),
        'emptyMessage': 'Child has no recommendations',
      });
      await tester.pumpAndSettle();
      registry.pending[0].complete({
        ...relatedPageData([]),
        'emptyMessage': 'Stale parent',
      });
      await tester.pumpAndSettle();
      expect(find.text('Stale parent'), findsNothing);
      expect(find.text('Child has no recommendations'), findsOneWidget);
      await tester.pumpWidget(
        relatedPage(registry, const WorkRef('sample.one', 'third')),
      );
      registry.pending[2].completeError(
        const PluginExecutionException('Network failed', code: 'network'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Child has no recommendations'), findsNothing);
      expect(find.textContaining('Network failed'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pump();
      registry.pending[3].complete({
        ...relatedPageData([]),
        'emptyMessage': 'Third has no recommendations',
      });
      await tester.pumpAndSettle();
      expect(find.text('Third has no recommendations'), findsOneWidget);
      expect(registry.requests, [
        {'id': 'work'},
        {'id': 'child'},
        {'id': 'third'},
        {'id': 'third'},
      ]);
    },
  );

  testWidgets(
    'notice accompanies verified items without altering their order',
    (tester) async {
      final registry = ScriptedRelatedRegistry((await fixture()).store);
      await tester.pumpWidget(relatedPage(registry));
      registry.pending.single.complete({
        ...relatedPageData(['first', 'second']),
        'emptyMessage': 'No items',
        'notice': 'Remaining boundary unverified',
      });
      await tester.pumpAndSettle();
      expect(loaded(tester).map((w) => w['id']), ['first', 'second']);
      expect(find.text('No items'), findsNothing);
      expect(find.text('Remaining boundary unverified'), findsOneWidget);
      expect(registry.requests, hasLength(1));
    },
  );

  testWidgets('filters focal and duplicate works without reordering the page', (
    tester,
  ) async {
    final registry = ScriptedRelatedRegistry((await fixture()).store);
    await tester.pumpWidget(relatedPage(registry));
    registry.pending.single.complete(relatedPageData(['b', 'work', 'a', 'b']));
    await tester.pumpAndSettle();
    expect(loaded(tester).map((v) => v['id']), ['b', 'a']);
  });

  testWidgets('empty pages continue, repeated cursor terminates', (
    tester,
  ) async {
    final registry = ScriptedRelatedRegistry((await fixture()).store);
    await tester.pumpWidget(relatedPage(registry));
    registry.pending[0].complete(relatedPageData([], {'page': 1}));
    await tester.pump();
    await tester.pump();
    expect(registry.requests, hasLength(2));
    registry.pending[1].complete(relatedPageData(['next'], {'page': 1}));
    await tester.pumpAndSettle();
    expect(loaded(tester).single['id'], 'next');
    expect(registry.requests, hasLength(2));
  });

  testWidgets('advancing empty pages pause and continue only on demand', (
    tester,
  ) async {
    final registry = ScriptedRelatedRegistry((await fixture()).store);
    await tester.pumpWidget(relatedPage(registry));
    for (var page = 0; page < 3; page++) {
      registry.pending[page].complete(relatedPageData([], {'page': page + 1}));
      await tester.pump();
      await tester.pump();
    }
    expect(registry.requests, hasLength(3));
    await tester.tap(find.text('继续加载'));
    await tester.pump();
    expect(registry.requests, hasLength(4));
    expect(registry.requests.last['cursor'], {'page': 3});
    registry.pending[3].complete(relatedPageData(['after-empty']));
    await tester.pumpAndSettle();
    expect(loaded(tester).single['id'], 'after-empty');
  });

  for (final oldFails in [false, true]) {
    testWidgets(
      'instance replacement ignores stale ${oldFails ? 'failure' : 'success'}',
      (tester) async {
        final registry = ScriptedRelatedRegistry((await fixture()).store);
        await tester.pumpWidget(relatedPage(registry));
        await tester.pumpWidget(
          relatedPage(registry, const WorkRef('sample.two', 'other')),
        );
        registry.pending[1].complete(relatedPageData(['new']));
        await tester.pumpAndSettle();
        if (oldFails) {
          registry.pending[0].completeError(
            const PluginExecutionException('stale error'),
          );
        } else {
          registry.pending[0].complete(relatedPageData(['old'], {'page': 9}));
        }
        await tester.pumpAndSettle();
        expect(loaded(tester).map((v) => v['id']), ['new']);
        expect(registry.instances, ['sample.one', 'sample.two']);
        expect(find.textContaining('stale error'), findsNothing);
      },
    );
  }

  testWidgets(
    'account changes clear loaded data and reject a pending old page',
    (tester) async {
      final registry = ScriptedRelatedRegistry((await fixture()).store);
      await tester.pumpWidget(relatedPage(registry));
      registry.pending[0].complete(relatedPageData(['old'], {'page': 1}));
      await tester.pump();
      await tester.pump();
      expect(registry.requests, hasLength(2));
      registry.epoch++;
      await registry.store.save(registry.store.find('sample.one'));
      await tester.pump();
      await tester.pump();
      expect(loaded(tester), isEmpty);
      expect(registry.requests, hasLength(3));
      registry.pending[1].complete(relatedPageData(['late-old']));
      registry.pending[2].complete(relatedPageData(['new-account']));
      await tester.pumpAndSettle();
      expect(loaded(tester).single['id'], 'new-account');
      expect(registry.requests.last, {'id': 'work'});
    },
  );
  testWidgets(
    'removing mounted source clears status without localization crash',
    (tester) async {
      final registry = RemovalRelatedRegistry((await fixture()).store);
      await tester.pumpWidget(relatedPage(registry));
      registry.pending[0].complete({
        ...relatedPageData([]),
        'emptyMessage': 'Prior empty state',
      });
      await tester.pumpAndSettle();
      final other = registry.store.find('sample.two');
      await registry.store.preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([other.toJson()]),
      );
      await registry.store.save(other);
      await tester.pump();
      registry.pending[1].completeError(
        const PluginExecutionException('Instance removed', code: 'config'),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Prior empty state'), findsNothing);
      expect(find.textContaining('Instance removed'), findsOneWidget);
    },
  );
}
