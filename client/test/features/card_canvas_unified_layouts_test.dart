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
import 'package:wowgallery/shared/widgets/wow_hierarchy_rails.dart';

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

  testWidgets(
    'CardCanvasEditorScreen lays out all 4 corners truly horizontally and toggles vertically',
    (tester) async {
      HostStrings.locale = const Locale('zh');
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      for (final slot in const [
        CardSnapSlot.topLeft,
        CardSnapSlot.topRight,
        CardSnapSlot.bottomLeft,
        CardSnapSlot.bottomRight,
      ]) {
        final registry = await _makeRegistry();
        await registry.gallery.editCardComponent(
          'sample.one',
          'showLocalStatus',
          true,
          slot: slot,
        );
        await registry.gallery.editCardComponent(
          'sample.one',
          'showPageCount',
          true,
          slot: slot,
        );
        await registry.gallery.setCardSlotDirection(
          'sample.one',
          slot,
          CardSlotDirection.horizontal,
        );
        for (final layout in const ['masonry', 'list']) {
          await registry.gallery.setDisplay('sample.one', 'layout', layout);
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('zh'),
              home: CardCanvasEditorScreen(
                registry: registry,
                instanceId: 'sample.one',
                description: SourceDescription.fromJson(const {
                  'operations': ['browse'],
                }),
                sampleIndex: 0,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final a = tester.getCenter(
            find.byKey(const ValueKey('canvas-el:showLocalStatus')),
          );
          final b = tester.getCenter(
            find.byKey(const ValueKey('canvas-el:showPageCount')),
          );
          expect(
            (a.dy - b.dy).abs(),
            lessThan(1.0),
            reason: 'Expected horizontal row in ${slot.name} ($layout)',
          );
          expect(
            (a.dx - b.dx).abs(),
            greaterThan(10.0),
            reason: 'Expected separated chips in ${slot.name} ($layout)',
          );
          expect(tester.takeException(), isNull);
        }

        await registry.gallery.setCardSlotDirection(
          'sample.one',
          slot,
          CardSlotDirection.vertical,
        );
        await tester.pumpAndSettle();
        final va = tester.getCenter(
          find.byKey(const ValueKey('canvas-el:showLocalStatus')),
        );
        final vb = tester.getCenter(
          find.byKey(const ValueKey('canvas-el:showPageCount')),
        );
        expect(
          (va.dy - vb.dy).abs(),
          greaterThan(10.0),
          reason: 'Expected vertical stack in ${slot.name}',
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'GalleryCardView.withOverlays keeps horizontal tags on one row across all 4 corners on narrow cards',
    (tester) async {
      for (final slot in const [
        CardSnapSlot.topLeft,
        CardSnapSlot.topRight,
        CardSnapSlot.bottomLeft,
        CardSnapSlot.bottomRight,
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 160,
                height: 120,
                child: GalleryCardView.withOverlays(
                  const ColoredBox(color: Colors.blueGrey),
                  {
                    slot: const [
                      WowCoverTag(label: 'LongTagAlpha'),
                      WowCoverTag(label: 'LongTagBeta'),
                    ],
                  },
                  directions: {slot: CardSlotDirection.horizontal},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final a = tester.getCenter(find.text('LongTagAlpha'));
        final b = tester.getCenter(find.text('LongTagBeta'));
        expect(
          (a.dy - b.dy).abs(),
          lessThan(1.0),
          reason: 'Expected single horizontal row in ${slot.name}',
        );
        expect(
          (a.dx - b.dx).abs(),
          greaterThan(10.0),
          reason: 'Expected distinct horizontal positions in ${slot.name}',
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  test(
    'galleryCardFields deduplicates pageCount and suppresses fallback video stats on local/declared sources',
    () {
      final legacyManga = SourceDescription.fromJson({
        'operations': ['browse'],
        'presentation': {
          'work.card': {
            'blocks': [
              {
                'id': 'pages',
                'type': 'statistics',
                'dataKey': 'pageCount',
                'label': '正文',
              },
              {
                'id': 'replies',
                'type': 'statistics',
                'dataKey': 'stats.replies',
                'label': '评论数',
              },
            ],
          },
        },
      });
      expect(
        galleryCardFields(legacyManga).map((b) => b.dataKey),
        equals(['stats.replies']),
      );

      final localContainersOnly = SourceDescription.fromJson({
        'operations': ['browse'],
        'playback': {
          'containers': ['video/mp4', 'video/webm'],
        },
      });
      final localKeys = galleryCardAllComponents(
        localContainersOnly,
        video: galleryVideoCardSource(localContainersOnly),
      ).map((c) => c.prefKey);
      expect(localKeys, contains('showVideoDuration'));
      expect(localKeys, isNot(contains('showVideoViews')));
      expect(localKeys, isNot(contains('showVideoDanmaku')));

      final declaredVideo = SourceDescription.fromJson({
        'operations': ['browse'],
        'playback': {
          'containers': ['video/mp4'],
          'detailPresentation': 'video',
        },
        'presentation': {
          'work.card': {
            'blocks': [
              {
                'id': 'workshopType',
                'type': 'badge',
                'dataKey': 'extensions.workshopType',
                'label': '壁纸类型',
              },
            ],
          },
        },
      });
      final declaredKeys = galleryCardAllComponents(
        declaredVideo,
        video: galleryVideoCardSource(declaredVideo),
      ).map((c) => c.prefKey);
      expect(declaredKeys, contains('field.workshopType'));
      expect(declaredKeys, contains('showVideoDuration'));
      expect(declaredKeys, isNot(contains('showVideoViews')));
      expect(declaredKeys, isNot(contains('showVideoDanmaku')));
    },
  );

  testWidgets(
    'legacy showMediaBadges=false reconciles with explicit showPageCount=true and editCardComponent clears it',
    (tester) async {
      HostStrings.locale = const Locale('zh');
      final resolved = GalleryPreferences.resolveGranularBadges(
        const {
          'showMediaBadges': false,
          'showPageCount': true,
          'showAiBadge': true,
          'showRatingBadge': true,
          'showAnimationBadge': false,
          'showSeriesBadge': false,
        },
        const {
          'showMediaBadges': false,
          'showPageCount': true,
          'showAiBadge': true,
          'showRatingBadge': true,
        },
      );
      expect(resolved['showMediaBadges'], isTrue);
      expect(
        GalleryPreferences.badgeVisible(resolved, 'showPageCount'),
        isTrue,
      );
      expect(GalleryPreferences.badgeVisible(resolved, 'showAiBadge'), isTrue);
      expect(
        GalleryPreferences.badgeVisible(resolved, 'showAnimationBadge'),
        isFalse,
      );

      final registry = await _makeRegistry();
      await registry.gallery.setDefaultDisplay('showMediaBadges', false);
      await registry.gallery.editCardComponent(null, 'showPageCount', true);
      expect(registry.gallery.defaultDisplay['showMediaBadges'], isTrue);
      expect(registry.gallery.defaultDisplay['showPageCount'], isTrue);
      expect(registry.gallery.defaultDisplay['showAnimationBadge'], isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryCardView(
              settings: registry.gallery.defaultDisplay,
              media: const ColoredBox(color: Colors.blueGrey),
              title: 'Multi-page',
              pageCount: 12,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('12P'), findsOneWidget);
    },
  );

  testWidgets('buildWowDetailTabBar defaults to TabAlignment.start', (
    tester,
  ) async {
    TabBar? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: DefaultTabController(
          length: 2,
          child: Scaffold(
            body: Builder(
              builder: (context) {
                captured = buildWowDetailTabBar(
                  context,
                  tabs: const [
                    Tab(text: '作品'),
                    Tab(text: '评论'),
                  ],
                );
                return captured!;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(captured?.tabAlignment, TabAlignment.start);
  });
}
