import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

import 'gallery_preview_settings_test.dart' show PreviewRegistry, app;
import 'source_host_test.dart' show fixture;

class DetailLoadingRegistry extends PreviewRegistry {
  DetailLoadingRegistry(super.store, super.file);

  final pending = <Completer<SourceWork>>[];
  final requested = <WorkRef>[];

  @override
  Future<SourceWork> getWork(WorkRef ref, {PluginCancellation? cancellation}) {
    requested.add(ref);
    final response = Completer<SourceWork>();
    pending.add(response);
    return response.future;
  }
}

SourceWork detailWork(String title) => SourceWork.fromJson('sample.one', {
  'id': 'work',
  'title': title,
  'assets': [],
});

void main() {
  testWidgets('detail retry uses the current widget reference', (tester) async {
    final registry = DetailLoadingRegistry(
      (await fixture()).store,
      File('unused'),
    );
    await tester.pumpWidget(
      app(registry, const SourceWorkDetail(WorkRef('sample.one', 'first'))),
    );
    await tester.pump();
    await tester.pump();
    registry.pending.single.complete(detailWork('First title'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      app(registry, const SourceWorkDetail(WorkRef('sample.one', 'second'))),
    );
    await registry.invalidateAccount('sample.one');
    await tester.pumpAndSettle();
    tester.widget<SourceFailure>(find.byType(SourceFailure)).retry!();
    await tester.pump();
    await tester.pump();
    expect(registry.requested.last.id, 'second');
    registry.pending.last.complete(detailWork('Second title'));
    await tester.pumpAndSettle();
    expect(find.text('Second title'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail ignores the old account response before retry succeeds', (
    tester,
  ) async {
    final registry = DetailLoadingRegistry(
      (await fixture()).store,
      File('unused'),
    );
    await tester.pumpWidget(app(registry, SourceWorkDetail(registry.work.ref)));
    await tester.pump();
    await tester.pump();
    expect(registry.pending, hasLength(1));

    await registry.invalidateAccount('sample.one');
    registry.pending.first.complete(detailWork('Old account title'));
    await tester.pumpAndSettle();
    expect(find.text('Old account title'), findsNothing);
    expect(find.byType(SourceFailure), findsOneWidget);
    expect(registry.gallery.local('sample.one')['history'] ?? [], isEmpty);

    tester.widget<SourceFailure>(find.byType(SourceFailure)).retry!();
    await tester.pump();
    await tester.pump();
    expect(registry.pending, hasLength(2));
    registry.pending.last.complete(detailWork('Current account title'));
    await tester.pumpAndSettle();
    expect(find.text('Current account title'), findsWidgets);
    expect(find.text('Old account title'), findsNothing);
    expect(find.byType(SourceFailure), findsNothing);
    expect(
      (registry.gallery.local('sample.one')['history'] as List).single['title'],
      'Current account title',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail can close with a request pending without a late update', (
    tester,
  ) async {
    final registry = DetailLoadingRegistry(
      (await fixture()).store,
      File('unused'),
    );
    await tester.pumpWidget(app(registry, SourceWorkDetail(registry.work.ref)));
    await tester.pump();
    await tester.pump();
    expect(registry.pending, hasLength(1));

    await tester.pumpWidget(
      app(registry, const Scaffold(body: Text('Closed'))),
    );
    registry.pending.single.complete(detailWork('Late title'));
    await tester.pumpAndSettle();
    expect(find.text('Closed'), findsOneWidget);
    expect(find.text('Late title'), findsNothing);
    expect(registry.gallery.local('sample.one')['history'] ?? [], isEmpty);
    expect(tester.takeException(), isNull);
  });
}
