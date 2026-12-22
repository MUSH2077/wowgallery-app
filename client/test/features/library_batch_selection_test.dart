import 'dart:io';
import 'package:drift/native.dart';
import 'package:wowgallery/shared/widgets/wow_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/local_favorites_screen.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/primary_navigation.dart';
import 'package:wowgallery/features/source_host/work_selection_overlay.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'source_host_test.dart' show fixture;

void main({Future<void> Function(WidgetTester, String)? capture}) {
  testWidgets(
    'hidden retained library selection does not intercept another tab back and legacy select button is removed',
    (tester) async {
      final registry = await fixture();
      final root = Directory.systemTemp.createTempSync(
        'retained-library-back-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final store = LocalFavoriteStore(root);
      addTearDown(store.dispose);
      final source = registry.store.find('sample.one');
      await tester.runAsync(
        () => store.add(
          SourceWork.fromJson('sample.one', const {
            'id': '1',
            'title': 'Work 1',
          }),
          source,
        ),
      );
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localFavoritesProvider.overrideWith((ref) async => store),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ValueListenableBuilder<bool>(
                        valueListenable: active,
                        child: const LocalFavoritesScreen(),
                        builder: (_, selected, child) => Stack(
                          children: [
                            Offstage(
                              offstage: !selected,
                              child: PrimaryPageScope(
                                id: 'library',
                                selected: selected,
                                interactive: selected,
                                onDescription: null,
                                child: child!,
                              ),
                            ),
                            if (!selected)
                              const Scaffold(body: Text('Other tab')),
                          ],
                        ),
                      ),
                    ),
                  ),
                  child: const Text('Open retained library'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open retained library'));
      await tester.pumpAndSettle();
      // Legacy top-bar checklist selection button must not exist.
      expect(find.byTooltip(ht('hLibrarySelect')), findsNothing);
      expect(find.byIcon(Icons.checklist_outlined), findsNothing);
      // Enter capsule selection via WorkSelectionScope (long-press animation flow).
      final cardEl = find.byType(SourceWorkCard).evaluate().first;
      final sel = WorkSelectionScope.readOf(cardEl)!;
      sel.toggle(
        SourceWork.fromJson('sample.one', const {'id': '1', 'title': 'Work 1'}),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('selection_stack_capsule')), findsOneWidget);
      active.value = false;
      await tester.pumpAndSettle();
      expect(find.text('Other tab'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Open retained library'), findsOneWidget);
      expect(find.text('Other tab'), findsNothing);
    },
  );
  for (final language in ['en', 'zh']) {
    testWidgets(
      'long-press capsule selection retains filtered refs and supports star/category/remove without legacy toolbar ($language)',
      (tester) async {
        HostStrings.locale = Locale(language);
        addTearDown(() => HostStrings.locale = const Locale('zh'));
        tester.view.physicalSize = const Size(380, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final root = Directory.systemTemp.createTempSync('batch-selection-');
        addTearDown(() => root.deleteSync(recursive: true));
        final db = HostDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        Future<void> settle() async {
          for (var pass = 0; pass < 8; pass++) {
            await tester.pump();
            await tester.runAsync(() => db.customSelect('SELECT 1').get());
          }
          await tester.pumpAndSettle(
            const Duration(milliseconds: 50),
            EnginePhase.sendSemanticsUpdate,
            const Duration(seconds: 2),
          );
        }

        await tester.runAsync(() async {
          await db.load();
          await db.write('library', {
            'items': [
              for (var i = 0; i < 75; i++)
                {
                  'ref': {
                    'instanceId': i.isEven ? 'sample.one' : 'sample.two',
                    'id': '${i ~/ 2}',
                  },
                  'title': 'Work $i',
                  'savedAt': DateTime.utc(
                    2026,
                    1,
                    1,
                  ).add(Duration(minutes: i)).toIso8601String(),
                  'starred': false,
                  'snapshot': {
                    'id': '${i ~/ 2}',
                    'title': 'Work $i',
                    'assets': [],
                  },
                  'categoryIds': [],
                },
            ],
            'categories': {'one': 'Category one'},
          });
        });
        final store = LocalFavoriteStore(root, database: db);
        addTearDown(store.dispose);
        await store.load();
        final registry = (await tester.runAsync(() => fixture(database: db)))!;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localFavoritesProvider.overrideWith((ref) async => store),
              sourceRegistryProvider.overrideWith((ref) async => registry),
            ],
            child: MaterialApp(home: const LocalFavoritesScreen()),
          ),
        );
        await settle();
        final calls = registry.calls.length;
        expect(find.byTooltip(ht('hLibrarySelect')), findsNothing);

        WorkSelectionController selectionController() =>
            WorkSelectionScope.readOf(
              find.byType(SourceWorkCard).evaluate().first,
            )!;

        // Start selection via long-press drag across first two cards.
        final cards = find.byType(SourceWorkCard);
        final firstCenter = tester.getCenter(cards.at(0));
        final secondCenter = tester.getCenter(cards.at(1));
        final gesture = await tester.startGesture(firstCenter);
        await tester.pump(const Duration(milliseconds: 650));
        await gesture.moveTo(secondCenter);
        await tester.pump(const Duration(milliseconds: 80));
        await gesture.up();
        await settle();
        expect(
          find.byKey(const Key('selection_stack_capsule')),
          findsOneWidget,
        );
        expect(selectionController().count, 2);

        // Select all 60 loaded works via the floating capsule bar.
        await tester.tap(find.byTooltip(ht('hLibrarySelectLoaded')));
        await settle();
        expect(selectionController().count, 60);

        // Scroll to Work 0 and tap to add the 61st work.
        for (
          var pass = 0;
          pass < 25 && find.text('Work 0').evaluate().isEmpty;
          pass++
        ) {
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, -800),
          );
          await settle();
        }
        expect(find.text('Work 0'), findsOneWidget);
        await tester.ensureVisible(find.text('Work 0'));
        await settle();
        await tester.tap(find.text('Work 0'));
        await settle();
        expect(selectionController().count, 61);

        // Filter to Work 72: all 61 selected refs stay retained in the capsule.
        await tester.enterText(find.byType(TextField).first, 'Work 72');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settle();
        expect(selectionController().count, 61);

        await capture?.call(
          tester,
          'library_selection_${language}_filtered_batch',
        );
        // Star all 61 selected works from the floating bar.
        await tester.tap(find.text(ht('hStar68')).last);
        for (
          var i = 0;
          i < 30 && store.items.where((item) => item.starred).length != 61;
          i++
        ) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }
        await settle();
        expect(store.items.where((item) => item.starred), hasLength(61));
        expect(store.find(const WorkRef('sample.one', '0'))!.starred, isTrue);
        expect(store.find(const WorkRef('sample.two', '0'))!.starred, isFalse);
        expect(find.byKey(const Key('selection_stack_capsule')), findsNothing);
        // Starring immediately updates the list without a noisy popup.
        expect(find.byType(WowToast), findsNothing);

        // Select Work 72 -> Add Category -> confirm stored.
        selectionController().toggle(
          SourceWork.fromJson('sample.one', const {
            'id': '36',
            'title': 'Work 72',
          }),
        );
        await settle();
        final addCat = find.text(ht('hLibraryBatchAddCategory')).last;
        await tester.ensureVisible(addCat);
        await tester.tap(addCat);
        await settle();
        await tester.tap(find.text('Category one').last);
        await settle();
        expect(store.find(const WorkRef('sample.one', '36'))!.categoryIds, {
          'one',
        });
        expect(find.byType(WowToast), findsNothing);

        // Select Work 72 -> Move to Recycle Bin -> open Recycle Bin.
        final isZh = language == 'zh';
        final moveToBinLabel = isZh ? '移至回收站' : 'Move to bin';
        final deletePermLabel = isZh ? '彻底删除' : 'Delete permanently';
        selectionController().toggle(
          SourceWork.fromJson('sample.one', const {
            'id': '36',
            'title': 'Work 72',
          }),
        );
        await settle();
        final trashBtn = find.text(moveToBinLabel).last;
        await tester.ensureVisible(trashBtn);
        await tester.tap(trashBtn);
        await settle();
        expect(
          store.isInRecycleBin(store.find(const WorkRef('sample.one', '36'))!),
          isTrue,
        );
        expect(find.byType(WowToast), findsOneWidget);
        hideWowToast();
        await settle();

        // Enter Recycle Bin -> select Work 72 -> Delete permanently -> cancel -> Back clears selection.
        final recycleChip = find.byKey(const Key('group_bar_recycle_bin_chip'));
        await tester.ensureVisible(recycleChip);
        await tester.tap(recycleChip);
        await settle();
        selectionController().toggle(
          SourceWork.fromJson('sample.one', const {
            'id': '36',
            'title': 'Work 72',
          }),
        );
        await settle();
        final removeBtn = find.text(deletePermLabel).last;
        await tester.ensureVisible(removeBtn);
        await tester.tap(removeBtn);
        await settle();
        expect(find.text(ht('hLibraryBatchRemoveExplanation')), findsOneWidget);
        await tester.tap(find.text(ht('hCancel393')).last);
        await settle();
        expect(store.items, hasLength(75));
        await tester.binding.handlePopRoute();
        await settle();
        expect(find.byKey(const Key('selection_stack_capsule')), findsNothing);

        // Select Work 72 inside Recycle Bin -> Delete permanently -> confirm -> deleted.
        selectionController().toggle(
          SourceWork.fromJson('sample.one', const {
            'id': '36',
            'title': 'Work 72',
          }),
        );
        await settle();
        final removeBtn2 = find.text(deletePermLabel).last;
        await tester.ensureVisible(removeBtn2);
        await tester.tap(removeBtn2);
        await settle();
        await tester.tap(find.widgetWithText(FilledButton, deletePermLabel));
        await settle();
        expect(store.items, hasLength(74));
        expect(store.find(const WorkRef('sample.one', '36')), isNull);
        expect(store.find(const WorkRef('sample.two', '36')), isNotNull);
        expect(registry.calls.length, calls);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }
}
