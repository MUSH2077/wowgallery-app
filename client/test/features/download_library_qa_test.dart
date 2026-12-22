import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/creator_library_screen.dart';
import 'package:wowgallery/features/source_host/group_tree_ui.dart';
import 'package:wowgallery/features/source_host/local_favorites_screen.dart';
import 'package:wowgallery/features/source_host/source_download_screen.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/shared/widgets/wow_selection_bar.dart';

import '../support/download_list_fixture.dart';
import 'source_host_test.dart' show fixture;

typedef DeviceCaptureFn =
    Future<void> Function(WidgetTester tester, String name, {bool settle});

Widget _zhDarkApp(Widget child) {
  HostStrings.locale = const Locale('zh');
  return MaterialApp(
    locale: const Locale('zh'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: buildDarkTheme(),
    home: child,
  );
}

void main({DeviceCaptureFn? capture}) {
  testWidgets(
    'QA: Download screen Plan A list, A1 liquid progress, and multi-select exit',
    (tester) async {
      final dl = await DownloadListFixture.create(history: 2, active: 1);
      addTearDown(dl.dispose);
      dl.progress(61);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(
              dl.registry.store.preferences,
            ),
            sourceRegistryProvider.overrideWith((ref) async => dl.registry),
            sourceDownloadsProvider.overrideWith((ref) async => dl.queue),
          ],
          child: _zhDarkApp(const SourceDownloadScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(ListView), findsOneWidget);
      expect(find.textContaining('正在下载 0'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('历史图片 0'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Scrollable &&
                    axisDirectionToAxis(w.axisDirection) == Axis.vertical,
              ),
            )
            .first,
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('历史图片 0'), findsOneWidget);
      await capture?.call(tester, 'qa_download_plan_a_list', settle: false);

      // Enter multi-select via long press on a completed history item.
      await tester.longPress(find.textContaining('历史图片 0'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(WowSelectionBar), findsOneWidget);

      // Select a second item and verify clean visual state.
      await tester.tap(find.textContaining('历史图片 1'));
      await tester.pump(const Duration(milliseconds: 250));
      await capture?.call(
        tester,
        'qa_download_plan_a_multiselect',
        settle: false,
      );

      // Exit multi-select cleanly via the selection bar close icon.
      await tester.tap(
        find.descendant(
          of: find.byType(WowSelectionBar),
          matching: find.byIcon(Icons.close_rounded),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pump();
      expect(find.byType(WowSelectionBar), findsNothing);
    },
  );

  testWidgets(
    'QA: Work library single-row nested groups, Starred, and red Recycle Bin',
    (tester) async {
      final registry = await fixture();
      final root = Directory.systemTemp.createTempSync('qa-work-library-');
      addTearDown(() => root.deleteSync(recursive: true));
      final source = registry.store.find('sample.one');
      late LocalFavoriteStore store;
      late String artId;
      await tester.runAsync(() async {
        store = LocalFavoriteStore(root);
        await store.load();
        await store.ensureDefaultGroups();
        artId = await store.createCategory('插画');
        await store.createCategory('原神', parentId: artId);
        await store.createCategory('明日方舟', parentId: artId);
        await store.setDefaultCategory(artId);
        final w1 = SourceWork.fromJson('sample.one', const {
          'id': 'qa-w1',
          'title': '星标插画示例',
        });
        final w2 = SourceWork.fromJson('sample.one', const {
          'id': 'qa-w2',
          'title': '待清理草稿',
        });
        await store.add(w1, source, starred: true);
        await store.add(w2, source);
        await store.moveToRecycleBin(w2.ref);
      });
      addTearDown(store.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localFavoritesProvider.overrideWith((ref) async => store),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: _zhDarkApp(const LocalFavoritesScreen()),
        ),
      );
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );

      // Verify Starred chip, red Recycle Bin chip, and zero manage-group buttons.
      expect(find.byKey(const Key('group_bar_starred_chip')), findsOneWidget);
      expect(
        find.byKey(const Key('group_bar_recycle_bin_chip')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.account_tree_outlined), findsNothing);
      expect(find.byIcon(Icons.folder_open_outlined), findsNothing);

      // Enter nested group "插画" and verify single horizontal scroll row.
      await tester.tap(find.text('插画'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );
      expect(
        find.descendant(
          of: find.byType(GroupBreadcrumbBar),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
      expect(find.text('原神'), findsOneWidget);
      expect(find.text('明日方舟'), findsOneWidget);
      await capture?.call(tester, 'qa_work_library_nested_row');

      // Return to root and enter Recycle Bin.
      await tester.tap(find.widgetWithText(ActionChip, '全部'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );
      final workRecycleChip = find.byKey(
        const Key('group_bar_recycle_bin_chip'),
      );
      await tester.ensureVisible(workRecycleChip);
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );
      await tester.tap(workRecycleChip);
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );
      expect(find.byType(RecycleBinBanner), findsOneWidget);
      expect(
        find.byKey(const Key('recycle_bin_retention_button')),
        findsOneWidget,
      );
      expect(find.textContaining('30 天后自动清理'), findsOneWidget);
      expect(find.text('待清理草稿'), findsOneWidget);
      await capture?.call(tester, 'qa_work_library_recycle_bin');
    },
  );

  testWidgets(
    'QA: Creator library single-row groups, refresh-all button, Recycle Bin, and detail star/delete',
    (tester) async {
      final registry = await fixture();
      final root = Directory.systemTemp.createTempSync('qa-creator-library-');
      addTearDown(() => root.deleteSync(recursive: true));
      late CreatorLibraryStore library;
      late String groupId;
      late String activeCreatorId;
      await tester.runAsync(() async {
        library = CreatorLibraryStore(root);
        await library.load();
        await library.ensureDefaultGroups();
        groupId = await library.createGroup('常看画师');
        await library.createGroup('日系', parentId: groupId);
        await library.createGroup('厚涂', parentId: groupId);
        await library.setDefaultGroup(groupId);
        final c1 = await library.add('Mika Pikazo');
        activeCreatorId = c1.id;
        await library.toggleStar(c1.id);
        await library.add('Yuki');
        final c2 = await library.add('Deleted Artist');
        await library.moveToRecycleBin(c2.id);
      });
      addTearDown(library.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
            creatorLibraryProvider.overrideWith((ref) async => library),
          ],
          child: _zhDarkApp(const CreatorLibraryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // AppBar has Refresh All Mappings, NO Undo, NO Manage Groups.
      expect(
        find.byKey(const Key('creator_library_refresh_all_button')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.undo), findsNothing);
      expect(find.byIcon(Icons.folder_open_outlined), findsNothing);
      expect(find.byIcon(Icons.account_tree_outlined), findsNothing);

      final count = find.byKey(const Key('creator-group-count'));
      expect(tester.widget<Text>(count).data, '2');
      final firstCreator = find.text('Mika Pikazo');
      final lastCreator = find.text('Yuki');
      expect(
        tester.getTopLeft(lastCreator).dy,
        lessThan(tester.getTopLeft(firstCreator).dy),
      );
      await tester.tap(find.byKey(const Key('creator-library-sort')));
      await tester.pumpAndSettle();
      await capture?.call(tester, 'qa_creator_sort_options');
      await tester.tap(find.byKey(const Key('creator-order-nameAsc')));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(firstCreator).dy,
        lessThan(tester.getTopLeft(lastCreator).dy),
      );
      final starred = find.byKey(const Key('group_bar_starred_chip'));
      await tester.tap(starred);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(count).data, '1');
      expect(lastCreator, findsNothing);
      await tester.tap(starred);
      await tester.pumpAndSettle();

      // Enter nested group "常看画师" and confirm single-row layout.
      await tester.ensureVisible(find.text('常看画师'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('常看画师'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(GroupBreadcrumbBar),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
      expect(find.text('日系'), findsOneWidget);
      expect(find.text('厚涂'), findsOneWidget);
      expect(tester.widget<Text>(count).data, '2');
      await capture?.call(tester, 'qa_creator_library_nested_row');

      // A short breadcrumb must let us return without scrolling back manually.
      final creatorHome = find.widgetWithText(ActionChip, '全部');
      expect(creatorHome.hitTestable(), findsOneWidget);
      await tester.tap(creatorHome);
      await tester.pumpAndSettle();
      final creatorRecycleChip = find.byKey(
        const Key('group_bar_recycle_bin_chip'),
      );
      await tester.ensureVisible(creatorRecycleChip);
      await tester.pumpAndSettle();
      await tester.tap(creatorRecycleChip);
      await tester.pumpAndSettle();
      expect(find.byType(RecycleBinBanner), findsOneWidget);
      expect(find.textContaining('30 天后自动清理'), findsOneWidget);
      expect(find.text('Deleted Artist'), findsOneWidget);
      expect(tester.widget<Text>(count).data, '1');
      await capture?.call(tester, 'qa_creator_library_recycle_bin');

      // Mount Creator Detail screen and verify Star + Delete header actions.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
            creatorLibraryProvider.overrideWith((ref) async => library),
          ],
          child: _zhDarkApp(MixedCreatorScreen(activeCreatorId)),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('creator_detail_star_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('creator_detail_delete_button')),
        findsOneWidget,
      );
      await capture?.call(tester, 'qa_creator_detail_star_delete');

      // Verify Star button actually toggles state in store.
      expect(library.find(activeCreatorId)!.starred, isTrue);
      await tester.tap(find.byKey(const Key('creator_detail_star_button')));
      await tester.pump();
      for (var i = 0; i < 100 && library.find(activeCreatorId)!.starred; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(library.find(activeCreatorId)!.starred, isFalse);
    },
  );
}
