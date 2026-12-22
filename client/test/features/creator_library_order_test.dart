import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/creator_library_order.dart';
import 'package:wowgallery/features/source_host/creator_library_screen.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/shared/widgets/wow_alphabet_index_bar.dart';

import 'source_host_test.dart' show fixture;

LibraryCreator creator(String id, String name, int accounts) =>
    LibraryCreator.fromJson({
      'id': id,
      'name': name,
      'accounts': [
        for (var i = 0; i < accounts; i++) {'id': '$id-$i', 'name': 'user $i'},
      ],
    });

void main() {
  test(
    'six stable orders preserve stored positions, including name and count ties',
    () {
      final rows = [
        creator('a', 'Beta', 1),
        creator('b', 'artist 10', 2),
        creator('c', 'Artist 2', 0),
        creator('d', 'Beta', 1),
      ];
      for (final entry in {
        CreatorLibraryOrder.newest: 'dcba',
        CreatorLibraryOrder.oldest: 'abcd',
        CreatorLibraryOrder.nameAsc: 'cbda',
        CreatorLibraryOrder.nameDesc: 'dabc',
        CreatorLibraryOrder.fewest: 'cdab',
        CreatorLibraryOrder.most: 'bdac',
      }.entries) {
        expect(
          entry.key.arrange(rows).map((e) => e.id).join(),
          entry.value,
          reason: entry.key.name,
        );
      }
      expect(rows.map((e) => e.id).join(), 'abcd');
    },
  );

  test(
    'names use shared Han and kana initials, with unindexed names at the end',
    () {
      final rows = [
        creator('z', '张三', 0),
        creator('a', 'あか', 0),
        creator('s', '孙明', 0),
        creator('n', '123', 0),
      ];
      expect(
        CreatorLibraryOrder.nameAsc.arrange(rows).map((e) => e.id).join(),
        'aszn',
      );
      expect(
        CreatorLibraryOrder.nameDesc.arrange(rows).map((e) => e.id).join(),
        'zsan',
      );
    },
  );

  testWidgets(
    'creator order survives reopen, cancellation and membership filters',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('creator-order-');
      addTearDown(() => root.deleteSync(recursive: true));
      late CreatorLibraryStore library;
      final registry = await fixture();
      final previousLocale = HostStrings.locale;
      addTearDown(() => HostStrings.locale = previousLocale);
      await tester.runAsync(() async {
        library = CreatorLibraryStore(root);
        await library.load();
        await library.ensureDefaultGroups();
        final parent = await library.createGroup('Parent');
        final child = await library.createGroup('Child', parentId: parent);
        await library.createGroup('Another subgroup', parentId: parent);
        final alpha = await library.add('Alpha');
        final beta = await library.add('Beta');
        await library.add('Gamma');
        await library.editManyGroups([alpha.id], groupId: parent, add: true);
        await library.editManyGroups(
          [alpha.id, beta.id],
          groupId: child,
          add: true,
        );
        await library.toggleStar(alpha.id);
        await library.moveToRecycleBin((await library.add('Trashed')).id);
      });
      addTearDown(library.dispose);
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> open({double scale = 1}) async {
        HostStrings.locale = const Locale('zh');
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((ref) async => registry),
              creatorLibraryProvider.overrideWith((ref) async => library),
            ],
            child: MaterialApp(
              locale: const Locale('zh'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(360, 800),
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: const CreatorLibraryScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      final sort = find.byKey(const Key('creator-library-sort'));
      final count = find.byKey(const Key('creator-group-count'));
      void shows(String text) {
        expect(count, findsOneWidget);
        expect(tester.widget<Text>(count).data, text);
        expect(tester.getRect(count).right, lessThanOrEqualTo(360));
      }

      void before(String a, String b) => expect(
        tester.getTopLeft(find.text(a)).dy,
        lessThan(tester.getTopLeft(find.text(b)).dy),
      );
      await open();
      shows('3');
      before('Gamma', 'Alpha');
      await tap(sort);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      before('Gamma', 'Alpha');
      await tap(sort);
      await tap(find.byKey(const Key('creator-order-nameAsc')));
      before('Alpha', 'Gamma');
      expect(
        CreatorLibraryOrder.read(registry.store.preferences),
        CreatorLibraryOrder.nameAsc,
      );
      await tester.pumpWidget(const SizedBox());
      await open();
      before('Alpha', 'Gamma');
      await tap(find.byKey(const Key('group_bar_starred_chip')));
      shows('1');
      await tap(find.byKey(const Key('group_bar_starred_chip')));
      await tap(find.text('Parent'));
      shows('2');
      // Opening a group near the end must not leave a short path scrolled.
      final home = find.widgetWithText(ActionChip, '全部');
      expect(home.hitTestable(), findsOneWidget);
      await tester.tap(home);
      await tester.pumpAndSettle();
      shows('3');
      await tap(find.text('Parent'));
      await tap(find.text('Child'));
      shows('2');
      await tester.enterText(find.byType(EditableText), 'beta');
      await tester.pumpAndSettle();
      shows('1 / 2');
      expect(find.text('Alpha'), findsNothing);
      await tester.enterText(find.byType(EditableText), 'missing');
      await tester.pumpAndSettle();
      shows('0 / 2');
      await tester.enterText(find.byType(EditableText), '');
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(ActionChip, '全部'));
      await tap(find.byKey(const Key('group_bar_recycle_bin_chip')));
      shows('1');
      expect(find.text('Trashed'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await open(scale: 2);
      shows('3');
      await tap(sort);
      await tap(find.byKey(const Key('creator-order-oldest')));
      expect(
        CreatorLibraryOrder.read(registry.store.preferences),
        CreatorLibraryOrder.oldest,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('index targets refer to the ordered list', () {
    final rows = [
      for (var i = 0; i < 30; i++)
        creator('$i', i < 11 ? 'Bob $i' : 'Alice $i', 1),
    ];
    final sorted = CreatorLibraryOrder.nameDesc.arrange(rows);
    expect(buildAlphabetIndexMap(sorted, (c) => c.name), {'B': 0, 'A': 11});
  });
}
