import 'package:flutter/material.dart';
import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/seen_work_actions.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/library/host_database.dart';
import 'source_host_test.dart' show fixture, FixtureRegistry;
import 'observability_settings_test.dart' show show;
import 'package:wowgallery/features/source_host/gallery_library.dart';
import '../support/wait_for_observable.dart';

class SeenActionsRegistry extends FixtureRegistry {
  SeenActionsRegistry(super.store);
}

class GatedSeenRegistry extends SeenActionsRegistry {
  GatedSeenRegistry(super.store, Future<HostDatabase> Function() ready) {
    state = GalleryState(store, databaseReady: ready);
  }
  late final GalleryState state;
  @override
  GalleryState get gallery => state;
}

void main() {
  testWidgetsWithIo(
    'history policy and scoped clear fit both languages at large text',
    (tester) async {
      addTearDown(() => HostStrings.locale = const Locale('zh'));
      for (final locale in [const Locale('en'), const Locale('zh')]) {
        HostStrings.locale = locale;
        final registry = SeenActionsRegistry((await fixture()).store);
        await registry.initializeLibraryFixture();
        addTearDown(registry.disposeLibraryFixture);
        const first = WorkRef('sample.one', 'manual'),
            second = WorkRef('sample.two', 'manual');
        await registry.gallery.seen.mark(first, true);
        await registry.gallery.seen.mark(second, true);
        await show(tester, registry, GalleryLibrary(registry, 'sample.one'));
        await tester.tap(find.byTooltip(ht('hSeenHistoryPolicy')));
        await settleWithIo(tester);
        expect(find.text(ht('hHistorySeenHint')), findsOneWidget);
        await tester.ensureVisible(find.text(ht('hClose222')));
        await tester.tap(find.text(ht('hClose222')));
        await settleWithIo(tester);
        await tester.ensureVisible(find.text(ht('hClearHistorySeen')));
        await tester.tap(find.text(ht('hClearHistorySeen')));
        await settleWithIo(tester);
        final states = await registry.gallery.seen.states([first, second]);
        expect(states[registry.gallery.seen.key(first)], false);
        expect(states[registry.gallery.seen.key(second)], true);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
  testWidgetsWithIo(
    'dismissing during a queued mark never pops the detail underneath',
    (tester) async {
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final gate = Completer<HostDatabase>();
      var readyCalls = 0;
      final registry = GatedSeenRegistry(
        (await fixture()).store,
        () => readyCalls++ == 0 ? Future.value(db) : gate.future,
      );
      await registry.initializeLibraryFixture(database: db);
      addTearDown(registry.disposeLibraryFixture);
      const ref = WorkRef('sample.one', 'queued');
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (detailContext) => Scaffold(
                      appBar: AppBar(title: const Text('Detail')),
                      body: TextButton(
                        onPressed: () => showSeenWorkDialog(
                          detailContext,
                          registry,
                          ref,
                          current: () => detailContext.mounted,
                        ),
                        child: const Text('Open'),
                      ),
                    ),
                  ),
                ),
                child: const Text('Home'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Home'));
      await settleWithIo(tester);
      await tester.tap(find.text('Open'));
      await settleWithIo(tester);
      await tester.tap(find.text('标记已看'));
      await tester.pump();
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      gate.complete(db);
      await tester.pump();
      await settleWithIo(tester);
      expect(find.text('Detail'), findsOneWidget);
      expect(find.text('Home'), findsNothing);
      expect((await registry.gallery.seen.states([ref])).values.single, false);
    },
  );
  testWidgetsWithIo(
    'local mark and undo work at 320dp and 200 percent without site writes',
    (tester) async {
      HostStrings.locale = const Locale('en');
      addTearDown(() => HostStrings.locale = const Locale('zh'));
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final registry = SeenActionsRegistry((await fixture()).store);
      await registry.initializeLibraryFixture();
      addTearDown(registry.disposeLibraryFixture);
      const ref = WorkRef('sample.one', 'manual');
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showSeenWorkDialog(
                  context,
                  registry,
                  ref,
                  current: () => context.mounted,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await settleWithIo(tester);
      await tester.ensureVisible(find.text('Mark as seen'));
      await tester.tap(find.text('Mark as seen'));
      await settleWithIo(tester);
      expect((await registry.gallery.seen.states([ref])).values.single, true);
      await tester.tap(find.text('Open'));
      await settleWithIo(tester);
      await tester.ensureVisible(find.text('Undo seen mark'));
      await tester.tap(find.text('Undo seen mark'));
      await settleWithIo(tester);
      expect((await registry.gallery.seen.states([ref])).values.single, false);
      expect(registry.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
