import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/browsing_experience_editor.dart';
import 'package:wowgallery/features/source_host/gallery_card_fields.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/gallery_preferences.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';

import 'source_host_test.dart' show FixtureRegistry;

Future<FixtureRegistry> _makeRegistry() async {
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
  return FixtureRegistry(store);
}

void main() {
  test(
    'galleryCardAllComponents exposes granular tags and plugin-declared badge/tag/text blocks',
    () {
      final desc = SourceDescription.fromJson({
        'operations': ['browse'],
        'presentation': {
          'work.card': {
            'blocks': [
              {
                'id': 'vip',
                'type': 'badge',
                'dataKey': 'badgeLabel',
                'label': 'VIP',
                'defaultVisible': true,
                'defaultSlot': 'topLeft',
              },
              {
                'id': 'genre',
                'type': 'tag',
                'dataKey': 'genre',
                'label': 'Genre',
                'defaultVisible': true,
              },
              {
                'id': 'score',
                'type': 'statistics',
                'dataKey': 'stats.score',
                'label': 'Score',
                'defaultVisible': true,
              },
            ],
          },
        },
      });
      final components = galleryCardAllComponents(desc, video: false);
      final keys = components.map((c) => c.prefKey).toSet();
      expect(
        keys,
        containsAll([
          'showTitle',
          'showCreator',
          'showSourceBadge',
          'showLocalStatus',
          'showPageCount',
          'showRatingBadge',
          'showAiBadge',
          'showAnimationBadge',
          'showSeriesBadge',
          'field.vip',
          'field.genre',
          'field.score',
        ]),
      );
      expect(
        GalleryPreferences.badgeVisible(const {
          'showAiBadge': false,
        }, 'showAiBadge'),
        isFalse,
      );
      expect(
        GalleryPreferences.badgeVisible(const {
          'showAiBadge': false,
        }, 'showRatingBadge'),
        isTrue,
      );
      expect(
        GalleryPreferences.badgeVisible(const {
          'showMediaBadges': false,
        }, 'showRatingBadge'),
        isFalse,
      );
    },
  );

  testWidgets(
    'GalleryCardView suppresses 1P in list mode and honors granular cardSlots across layouts',
    (tester) async {
      HostStrings.locale = const Locale('zh');
      Widget buildView(Map<String, dynamic> settings, {int pages = 1}) =>
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(
              body: GalleryCardView(
                settings: settings,
                media: const ColoredBox(color: Colors.blueGrey),
                title: 'Sample Work',
                pageCount: pages,
                cardTags: {
                  'showAiBadge': (
                    cover: const WowCoverTag(label: 'AI'),
                    footer: const WowStatusBadge(label: 'AI'),
                  ),
                  'showRatingBadge': (
                    cover: const WowCoverTag(label: 'R18'),
                    footer: const WowStatusBadge(label: 'R18'),
                  ),
                },
              ),
            ),
          );

      // List mode with 1 page -> never displays '1P'.
      await tester.pumpWidget(
        buildView({'layout': 'list', 'showPageCount': true}, pages: 1),
      );
      await tester.pumpAndSettle();
      expect(find.text('1P'), findsNothing);
      expect(find.text('AI'), findsOneWidget);
      expect(find.text('R18'), findsOneWidget);

      // Hiding just showAiBadge removes AI without hiding R18.
      await tester.pumpWidget(
        buildView({
          'layout': 'list',
          'showAiBadge': false,
          'showRatingBadge': true,
        }, pages: 3),
      );
      await tester.pumpAndSettle();
      expect(find.text('3P'), findsOneWidget);
      expect(find.text('AI'), findsNothing);
      expect(find.text('R18'), findsOneWidget);

      // Image mode honors cover-corner slot placement.
      await tester.pumpWidget(
        buildView({
          'layout': 'image',
          'cardSlots': {'showAiBadge': 'bottomRight'},
        }, pages: 1),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('card-slot:bottomRight')),
        findsOneWidget,
      );
      expect(find.text('AI'), findsOneWidget);
      expect(find.text('R18'), findsNothing);
    },
  );

  testWidgets(
    'CardCanvasEditorScreen switches cleanly across all 6 layouts at 360dp / 2.0x text',
    (tester) async {
      HostStrings.locale = const Locale('zh');
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final registry = await _makeRegistry();
      final desc = SourceDescription.fromJson({
        'operations': ['browse'],
        'presentation': {
          'work.card': {
            'blocks': [
              {
                'id': 'edition',
                'type': 'badge',
                'dataKey': 'edition',
                'label': '限定',
                'defaultVisible': true,
              },
            ],
          },
        },
      });

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 740),
              textScaler: TextScaler.linear(2.0),
            ),
            child: CardCanvasEditorScreen(
              registry: registry,
              instanceId: 'sample.one',
              description: desc,
              sampleIndex: 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Plugin-declared badge is visible in the canvas palette (scroll if needed on 360dp / 2x).
      final paletteScroll = find.descendant(
        of: find.byKey(const ValueKey('card-canvas-palette')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('canvas-palette:field.edition')),
        120,
        scrollable: paletteScroll,
      );
      expect(
        find.byKey(const ValueKey('canvas-palette:field.edition')),
        findsOneWidget,
      );

      for (final layout in const [
        'masonry',
        'grid',
        'image',
        'list',
        'post',
        'timeline',
      ]) {
        final chip = find.byKey(ValueKey('canvas-layout:$layout'));
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(registry.gallery.display('sample.one')['layout'], layout);
        expect(tester.takeException(), isNull, reason: 'Overflow in $layout');
      }
    },
  );
}
