import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/features/source_host/creator_library_screen.dart';
import 'package:wowgallery/features/source_host/primary_navigation.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';
import 'source_host_test.dart' show fixture;

void main() {
  testWidgets('compare standalone creator library with real five-tab host', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding(top: 32, bottom: 24);
    tester.view.viewPadding = FakeViewPadding(top: 32, bottom: 24);
    addTearDown(tester.view.reset);
    final registry = await fixture();
    final root = Directory.systemTemp.createTempSync('qa-creator-library-');
    addTearDown(() => root.deleteSync(recursive: true));
    late CreatorLibraryStore library;
    late String groupId;

    await tester.runAsync(() async {
      library = CreatorLibraryStore(root);
      await library.load();
      await library.ensureDefaultGroups();
      groupId = await library.createGroup('常看画师');
      await library.createGroup('日系', parentId: groupId);
      await library.createGroup('厚涂', parentId: groupId);
      await library.setDefaultGroup(groupId);
      final c1 = await library.add('Mika Pikazo');

      await library.toggleStar(c1.id);
      await library.add('Yuki');
      final c2 = await library.add('Deleted Artist');
      await library.moveToRecycleBin(c2.id);
    });
    addTearDown(library.dispose);

    for (final mode in ['standalone', 'hostFloating', 'hostDocked']) {
      final host = PrimaryNavigationShell(
        key: ValueKey(mode),
        selected: '/creator-library',
        onSelected: (_) {},
        floatingNav: mode == 'hostFloating',
        showSourceSwitch: true,
        destinations: [
          for (final i in [0, 1, 2, 3, 4])
            PrimaryDestination(
              id: [
                '/',
                '/library',
                '/creator-library',
                '/downloads',
                '/settings',
              ][i],
              label: ['首页', '图库', '创作者', '下载', '设置'][i],
              icon: hostPrimaryIcon(i),
              builder: (_) => i == 2
                  ? const CreatorLibraryScreen()
                  : const SizedBox.shrink(),
            ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
            creatorLibraryProvider.overrideWith((ref) async => library),
          ],
          child: MaterialApp(
            theme: buildDarkTheme(),
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: mode == 'standalone' ? const CreatorLibraryScreen() : host,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final fab = tester.getRect(find.byType(FloatingActionButton));
      final nav = tester.getRect(find.byType(NavigationBar));
      final bar = tester.getRect(find.byType(AppBar));
      final search = tester.getRect(find.byType(WowSearchBar));
      expect(fab.bottom, lessThanOrEqualTo(nav.top), reason: mode);
      expect(search.top, greaterThanOrEqualTo(bar.top), reason: mode);
      expect(search.bottom, lessThanOrEqualTo(bar.bottom), reason: mode);
      expect(search.left, greaterThanOrEqualTo(bar.left), reason: mode);
      expect(search.right, lessThanOrEqualTo(bar.right), reason: mode);
    }
  });
}
