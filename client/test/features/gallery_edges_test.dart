import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_actions.dart';
import 'package:wowgallery/features/source_host/gallery_comments.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/global_search_screen.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;

class EdgeRegistry extends FixtureRegistry {
  EdgeRegistry(super.store);
  final parameters = <Map<String, dynamic>>[];
  Completer<Map<String, dynamic>>? delayedPage, pendingComment;
  bool failComments = false;
  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> values, {
    PluginCancellation? cancellation,
  }) async {
    parameters.add({'op': operation, ...values});
    if (operation == 'describe') {
      final value = await super.call(instanceId, operation, values);
      value['operations'] = [
        'browse',
        'search',
        'creatorWorks',
        'comments',
        'sendComment',
      ];
      value['browseSpecs'] = [
        {
          'entry': 'home',
          'filters': [
            {'key': 'term', 'label': '远端筛选'},
          ],
        },
        {
          'entry': 'ranking',
          'sorts': [
            {'value': 'week', 'label': '每周'},
            {'value': 'day', 'label': '每日'},
          ],
          'defaults': {'sort': 'day'},
        },
        {
          'operation': 'search',
          'sorts': [
            {'value': 'date_desc', 'reverse': 'date_asc', 'label': '时间'},
          ],
          'defaults': {'sort': 'date_desc'},
        },
      ];
      return value;
    }
    if (operation == 'followInfo') {
      return {'value': false, 'restrict': 'public'};
    }
    if (operation == 'editFollow') return {'ok': true};
    if (operation == 'comments') return {'comments': []};
    if (operation == 'sendComment') {
      if (failComments) {
        throw const PluginExecutionException('Synthetic failure');
      }
      return pendingComment?.future ?? Future.value({'ok': true});
    }
    if (values['cursor'] != null && delayedPage != null) {
      return delayedPage!.future;
    }
    return super.call(
      instanceId,
      operation,
      values,
      cancellation: cancellation,
    );
  }
}

Widget app(EdgeRegistry registry, Widget home, {double textScale = 1}) =>
    ProviderScope(
      overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      ),
    );

void main() {
  testWidgets(
    'changing remote filter during pagination ends the abandoned request',
    (tester) async {
      final base = await fixture();
      final registry = EdgeRegistry(base.store)..delayedPage = Completer();
      await tester.pumpWidget(
        app(registry, const SourceBrowser(instanceId: 'sample.one')),
      );
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).last,
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 100));
      expect(registry.parameters.any((p) => p['cursor'] != null), true);
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextFormField).first, 'new');
      await tester.pump(const Duration(milliseconds: 400));
      registry.delayedPage!.complete({
        'items': [
          {'id': 'stale', 'title': 'STALE'},
        ],
        'cursor': null,
      });
      await tester.pumpAndSettle();
      expect(
        registry.parameters.where((p) => p['op'] == 'browse').last['term'],
        'new',
      );
      expect(find.text('STALE'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('new author page does not inherit home local filtering', (
    tester,
  ) async {
    final base = await fixture();
    final instance = base.store.find('sample.one');
    await base.store.save(
      instance.copyWith(
        navigation: {
          ...instance.navigation,
          'filters': {'localAnimation': 'only'},
        },
      ),
    );
    final registry = EdgeRegistry(base.store);
    await tester.pumpWidget(
      app(
        registry,
        const SourceBrowser(
          instanceId: 'sample.one',
          operation: 'creatorWorks',
          parameters: {'id': 'artist'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('home Work 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('search and ranking keep separate valid ordering', (
    tester,
  ) async {
    final registry = EdgeRegistry((await fixture()).store);
    await tester.pumpWidget(
      app(
        registry,
        const SourceBrowser(
          instanceId: 'sample.one',
          parameters: {'entry': 'ranking'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('浏览选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每周'));
    await tester.pump(const Duration(milliseconds: 400));
    Navigator.of(tester.element(find.byType(SingleChildScrollView).last)).pop();
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      app(
        registry,
        GlobalSearchScreen(registry: registry, initialInstance: 'sample.one'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'sky');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(
      registry.parameters.where((p) => p['op'] == 'search').last['sort'],
      'date_desc',
    );
    await tester.pumpWidget(
      app(
        registry,
        const SourceBrowser(
          instanceId: 'sample.one',
          parameters: {'entry': 'ranking'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      registry.parameters.where((p) => p['op'] == 'browse').last['sort'],
      'week',
    );
  });
  testWidgets('320px grid and options remain usable at 2x text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final registry = EdgeRegistry((await fixture()).store);
    await registry.gallery.setDisplay('sample.one', 'layout', 'grid');
    await tester.pumpWidget(
      app(
        registry,
        const SourceBrowser(instanceId: 'sample.one'),
        textScale: 2,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('浏览选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets('action switch can toggle twice and saves its visible state', (
    tester,
  ) async {
    final registry = EdgeRegistry((await fixture()).store);
    await tester.pumpWidget(
      app(
        registry,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showGalleryAction(
                context,
                registry,
                const WorkRef('sample.one', '3'),
                {
                  'id': 'editFollow',
                  'read': 'followInfo',
                  'label': '关注设置',
                  'fields': [
                    {'key': 'value', 'type': 'boolean', 'label': '关注作者'},
                  ],
                },
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      true,
    );
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      false,
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(registry.parameters.last['value'], false);
  });
  testWidgets(
    'comment failure retains draft and successful send clears it after leaving',
    (tester) async {
      final registry = EdgeRegistry((await fixture()).store)
        ..failComments = true;
      await tester.pumpWidget(
        app(
          registry,
          GalleryComments(registry, const WorkRef('sample.one', '9')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'test draft');
      await tester.tap(find.byTooltip('发送评论'));
      await tester.pumpAndSettle();
      expect(
        jsonMap(registry.gallery.local('sample.one')['drafts'])['9:'],
        'test draft',
      );
      registry.failComments = false;
      registry.pendingComment = Completer();
      await tester.tap(find.byTooltip('发送评论'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      registry.pendingComment!.complete({'ok': true});
      await tester.pumpAndSettle();
      expect(
        jsonMap(registry.gallery.local('sample.one')['drafts'])['9:'],
        isNull,
      );
    },
  );
}
