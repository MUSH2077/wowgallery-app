import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_search_screen.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;
import 'gallery_frontend_test.dart' show app;

class DirectoryRegistry extends FixtureRegistry {
  DirectoryRegistry(super.store, this.description);
  final Map<String, dynamic> description;
  final requests = <Map<String, dynamic>>[];
  Completer<Map<String, dynamic>>? delayedPage;

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'describe') {
      return description;
    }
    requests.add({...args, 'instance': id});
    if (args['cursor'] != null &&
        args['sort'] == 'natural' &&
        delayedPage != null) {
      return delayedPage!.future;
    }
    final descending = args['sort'] == 'natural_desc';
    final offset = (jsonMap(args['cursor'])['offset'] as int?) ?? 0;
    final order = descending
        ? [for (var i = 65; i > 0; i--) i]
        : [for (var i = 1; i <= 65; i++) i];
    return {
      'items': [
        for (final n in order.skip(offset).take(60))
          {'id': '$n.jpg', 'title': '$n.jpg', 'assets': []},
      ],
      'cursor': offset == 0 ? {'offset': 60} : null,
    };
  }
}

Future<DirectoryRegistry> directoryRegistry({String plugin = 'webdav'}) async {
  final description = jsonMap(
    await const PluginRuntime().execute(
      source: File('../plugins/$plugin/main.dart').readAsStringSync(),
      request: {'operation': 'describe', 'parameters': {}, 'config': {}},
      host: (_, __) async => {},
    ),
  );
  final registry = DirectoryRegistry((await fixture()).store, description);
  for (final id in ['sample.one', 'sample.two']) {
    await registry.store.save(registry.store.find(id).copyWith(navigation: {}));
  }
  return registry;
}

Future<void> selectNatural(
  WidgetTester tester, {
  bool pendingPage = false,
}) async {
  await tester.tap(find.byTooltip('浏览选项'));
  if (pendingPage) {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  } else {
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text('排序'));
  if (pendingPage) {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  } else {
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text('自然文件名'));
  await tester.pumpAndSettle();
  Navigator.of(tester.element(find.byType(SingleChildScrollView).last)).pop();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'device search restores folder ordering when switching from albums',
    (tester) async {
      final registry = (await tester.runAsync(
        () => directoryRegistry(plugin: 'device'),
      ))!;
      await registry.gallery.updateNavigation(
        'sample.one',
        (navigation) => {
          ...navigation,
          'sortPreferences': {'directoryFilename': 'natural_desc'},
        },
      );
      await tester.pumpWidget(
        app(
          registry,
          SourceSearchScreen(
            'sample.one',
            registry: registry,
            parameters: const {'query': 'image'},
            autoSubmit: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.requests.last['entry'], 'albums');
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('相册名称／所选相册文件名'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('指定文件夹当前目录').last);
      await tester.pumpAndSettle();
      expect(registry.requests.last['entry'], 'directories');
      expect(registry.requests.last['sort'], 'natural_desc');
      expect(
        jsonMap(
          registry.store.find('sample.one').navigation['sortPreferences'],
        )['directoryFilename'],
        'natural_desc',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('standalone source search shares the directory sort preference', (
    tester,
  ) async {
    final registry = (await tester.runAsync(directoryRegistry))!;
    await registry.gallery.updateNavigation(
      'sample.one',
      (navigation) => {
        ...navigation,
        'sortPreferences': {'directoryFilename': 'natural_desc'},
      },
    );
    await tester.pumpWidget(
      app(
        registry,
        SourceSearchScreen(
          'sample.one',
          registry: registry,
          parameters: const {'query': 'image'},
          autoSubmit: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(registry.requests.last['sort'], 'natural_desc');
    await selectNatural(tester);
    expect(registry.requests.last['sort'], 'natural');
    expect(
      jsonMap(
        registry.store.find('sample.one').navigation['sortPreferences'],
      )['directoryFilename'],
      'natural',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'directory order is shared by cross-page viewer and retained per instance',
    (tester) async {
      final registry = (await tester.runAsync(directoryRegistry))!;
      await tester.pumpWidget(
        app(registry, const SourceBrowser(instanceId: 'sample.one')),
      );
      await tester.pumpAndSettle();
      expect(registry.requests.last['sort'], 'name');
      await selectNatural(tester);
      final sequence = tester
          .widget<SourceWorkCard>(find.byType(SourceWorkCard).first)
          .sequence!;
      expect(sequence.refs.map((ref) => ref.id), [
        for (var i = 1; i <= 60; i++) '$i.jpg',
      ]);
      final next = sequence.move(const WorkRef('sample.one', '60.jpg'), 1);
      await tester.pumpAndSettle();
      expect((await next)?.id, '61.jpg');
      expect(
        (await sequence.move(const WorkRef('sample.one', '61.jpg'), -1))?.id,
        '60.jpg',
      );
      expect(sequence.refs.map((ref) => ref.id), [
        for (var i = 1; i <= 65; i++) '$i.jpg',
      ]);
      expect(registry.requests.last['sort'], 'natural');
      expect(registry.requests.last['cursor'], {'offset': 60});
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        app(registry, const SourceBrowser(instanceId: 'sample.two')),
      );
      await tester.pumpAndSettle();
      expect(registry.requests.last['sort'], 'name');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        app(
          registry,
          const SourceBrowser(
            instanceId: 'sample.one',
            parameters: {'collection': '/child'},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.requests.last['sort'], 'natural');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('late old-sort pages cannot join a new directory order', (
    tester,
  ) async {
    final registry = (await tester.runAsync(directoryRegistry))!;
    await tester.pumpWidget(
      app(registry, const SourceBrowser(instanceId: 'sample.one')),
    );
    await tester.pumpAndSettle();
    await selectNatural(tester);
    registry.delayedPage = Completer();
    final oldSequence = tester
        .widget<SourceWorkCard>(find.byType(SourceWorkCard).first)
        .sequence!;
    final pending = oldSequence.move(const WorkRef('sample.one', '60.jpg'), 1);
    await tester.pump();
    await selectNatural(
      tester,
      pendingPage: true,
    ); // Existing sort row toggles its reverse.
    expect(registry.requests.last['sort'], 'natural_desc');
    registry.delayedPage!.complete({
      'items': [
        {'id': 'late-old', 'title': 'Late old sort', 'assets': []},
      ],
      'cursor': null,
    });
    await tester.pumpAndSettle();
    await pending;
    final current = tester
        .widget<SourceWorkCard>(find.byType(SourceWorkCard).first)
        .sequence!;
    expect(current.refs.map((ref) => ref.id), [
      for (var i = 65; i >= 6; i--) '$i.jpg',
    ]);
    expect(current.refs.any((ref) => ref.id == 'late-old'), false);
    expect(tester.takeException(), isNull);
  });
}
