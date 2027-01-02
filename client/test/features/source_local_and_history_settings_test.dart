import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/gallery_declarative_layouts.dart';
import 'package:wowgallery/features/source_host/gallery_library.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/primary_navigation_view.dart';
import 'package:wowgallery/features/source_host/source_local_screen.dart';
import 'package:wowgallery/features/source_host/source_settings.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';
import 'package:wowgallery/shared/widgets/gallery_density.dart';
import 'package:wowgallery/shared/widgets/gallery_options_sheet.dart';
import 'package:wowgallery/shared/widgets/wow_hierarchy_rails.dart';

import 'source_host_test.dart' show FixtureRegistry;

Future<(SourceStore, FixtureRegistry)> _makeFixture() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = SourceStore(
    prefs,
    SourceSecrets(
      read: (_) async => null,
      write: (_, __) async {},
      delete: (_) async {},
    ),
  );
  await store.save(
    const SourceInstance(id: 'sample.one', pluginId: 'sample', name: 'Sample'),
  );
  return (store, FixtureRegistry(store));
}

void main() {
  testWidgets(
    'SourceLocalScreen reuses WowEditorialTabStrip and PrimaryNavigationViewport at 360dp / 2.0x text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (_, registry) = await _makeFixture();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 640),
                textScaler: TextScaler.linear(2.0),
              ),
              child: const SourceLocalScreen('sample.one'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WowEditorialTabStrip), findsOneWidget);
      expect(find.byType(PrimaryNavigationViewport), findsOneWidget);
      expect(find.byKey(const ValueKey('local-subtab:0')), findsOneWidget);

      // Switch to History subtab (index 3) and back to Library (index 0).
      await tester.ensureVisible(find.byKey(const ValueKey('local-subtab:3')));
      await tester.tap(find.byKey(const ValueKey('local-subtab:3')));
      await tester.pumpAndSettle();
      expect(find.byType(GalleryLibrary), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'GalleryLibrary history uses GalleryCardView, GalleryOptionsButton, and confirms clear',
    (tester) async {
      HostStrings.locale = const Locale('zh');
      final (_, registry) = await _makeFixture();
      await registry.gallery.updateLocal(
        'sample.one',
        (s) => {
          ...s,
          'history': [
            {
              'id': 'w1',
              'title': 'History Work One',
              'visitedAt': '2027-01-01T10:00:00Z',
              'creator': {'id': 'c1', 'name': 'Alice'},
              'assets': [
                {'id': 'a1', 'kind': 'image', 'width': 800, 'height': 1000},
              ],
            },
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: GalleryLibrary(registry, 'sample.one'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(ht('hRecordBrowsingHistory258')), findsNothing);
      expect(find.byType(GalleryOptionsButton), findsOneWidget);
      expect(find.byType(ThumbnailRecoveryScope), findsOneWidget);
      expect(find.byType(SourceWorkSliver), findsOneWidget);
      expect(find.byType(GalleryCardSliver), findsOneWidget);
      expect(find.byType(GalleryPinch), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(SourceWorkSliver),
          matching: find.byType(SliverPadding),
        ),
        findsNothing,
      );
      expect(find.byType(GalleryCardView), findsOneWidget);
      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.text('History Work One'), findsOneWidget);

      // Open history browse-options sheet and verify localized label and isolated scope.
      await tester.tap(find.byType(GalleryOptionsButton));
      await tester.pumpAndSettle();
      expect(find.text('hDisplay420'), findsNothing);
      expect(find.text('浏览历史的布局独立保存，不会影响站点浏览页'), findsOneWidget);
      expect(registry.gallery.displayOverrides('sample.one'), isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // Open confirm dialog and cancel -> history remains intact.
      await tester.tap(find.byKey(const ValueKey('history-clear-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, ht('hCancel393')));
      await tester.pumpAndSettle();
      expect(
        jsonMaps(registry.gallery.local('sample.one')['history']),
        hasLength(1),
      );

      // Confirm clear -> history is emptied.
      await tester.tap(find.byKey(const ValueKey('history-clear-button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, ht('hClearBrowsingHistory382')),
      );
      await tester.pumpAndSettle();
      expect(
        jsonMaps(registry.gallery.local('sample.one')['history']),
        isEmpty,
      );
    },
  );

  testWidgets(
    'SourceSettings history section toggles recordHistory and persists state',
    (tester) async {
      HostStrings.locale = const Locale('zh');
      final (_, registry) = await _makeFixture();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('zh'),
            home: SourceSettings('sample.one', section: 'history'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(
        const ValueKey('source-settings-record-history'),
      );
      expect(toggle, findsOneWidget);
      expect(
        registry.gallery.local('sample.one')['recordHistory'],
        isNot(false),
      );

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(registry.gallery.local('sample.one')['recordHistory'], isFalse);
      expect(
        find.byKey(const ValueKey('source-settings-open-history')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('source-settings-clear-history')),
        findsOneWidget,
      );
    },
  );

  test('timeline grouping prioritizes visitedAt over older postedAt', () {
    final now = DateTime(2027, 1, 2, 12, 0);
    final groups = groupWorksForTimeline(
      [
        SourceWork.fromJson('sample.one', {
          'id': 'w1',
          'title': 'Visited Today',
          'visitedAt': DateTime(2027, 1, 2, 9, 0).toIso8601String(),
          'postedAt': DateTime(2024, 5, 10, 0, 0).toIso8601String(),
        }),
      ],
      groupBy: 'day',
      now: now,
    );
    expect(groups, hasLength(1));
    expect(groups.single.key, '2027-01-02');
  });
}
