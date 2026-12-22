import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'gallery_detail_loading_test.dart'
    show DetailLoadingRegistry, detailWork;
import 'gallery_preview_settings_test.dart' show app;
import 'source_host_test.dart' show fixture;
import '../support/wait_for_observable.dart';
import 'package:wowgallery/features/source_host/gallery_detail_preview.dart';

class SeenDetailRegistry extends DetailLoadingRegistry {
  SeenDetailRegistry(super.store, super.file);
}

void main() {
  testWidgetsWithIo(
    'local seen action stays below inherited detail text at handoff',
    (tester) async {
      tester.view.physicalSize = const Size(420, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final registry = SeenDetailRegistry(
        (await fixture()).store,
        File('unused'),
      );
      await registry.initializeLibraryFixture();
      addTearDown(registry.disposeLibraryFixture);
      final work = SourceWork.fromJson('sample.one', {
        ...detailWork('Synthetic title').data,
        'description': 'Synthetic inherited body',
      });
      final preview = GalleryDetailPreview.capture(
        registry,
        work,
        registry.browseSessionContext(work.instanceId),
      );
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(work.ref, preview: preview)),
      );
      await tester.pump();
      await tester.pump();
      final body = find.textContaining(
        'Synthetic inherited body',
        findRichText: true,
      );
      final before = tester.getTopLeft(body).dy;
      registry.pending.single.complete(work);
      await waitForObservable(
        tester,
        () async =>
            (await registry.gallery.seen.states([work.ref])).values.single,
        reason: 'Fresh detail did not finish its accepted handoff',
      );
      await tester.pump();
      expect(tester.getTopLeft(body).dy, closeTo(before, .5));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgetsWithIo(
    'metadata preload does not mark seen; an accepted detail does',
    (tester) async {
      final registry = SeenDetailRegistry(
        (await fixture()).store,
        File('unused'),
      );
      await registry.initializeLibraryFixture();
      addTearDown(registry.disposeLibraryFixture);
      const ref = WorkRef('sample.one', 'work');
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'title': 'Synthetic seen detail',
        'assets': [],
      });
      final preload = registry.getWork(ref);
      registry.pending.single.complete(work);
      await preload;
      expect((await registry.gallery.seen.states([ref])).values.single, false);
      await tester.pumpWidget(app(registry, const SourceWorkDetail(ref)));
      await tester.pump();
      await tester.pump();
      expect((await registry.gallery.seen.states([ref])).values.single, false);
      registry.pending.last.complete(work);
      await settleWithIo(tester);
      await waitForObservable(
        tester,
        () async => (await registry.gallery.seen.states([ref])).values.single,
        reason: 'Accepted detail did not finish recording its local seen state',
      );
      expect((await registry.gallery.seen.states([ref])).values.single, true);
      expect(find.text('Synthetic seen detail'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
