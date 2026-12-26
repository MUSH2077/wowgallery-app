import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/browsing_experience_editor.dart';
import 'package:wowgallery/features/source_host/gallery_declarative_layouts.dart';
import 'package:wowgallery/features/source_host/gallery_reader_layout.dart';
import 'package:wowgallery/features/source_host/host_settings.dart';
import 'package:wowgallery/features/source_host/source_switcher.dart';
import 'package:wowgallery/features/source_host/surface/source_surface_host.dart';
import 'package:wowgallery/features/source_host/visual_browsing_studios.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';
import 'package:wowgallery/shared/widgets/wow_motion_kit.dart';
import 'source_host_test.dart' show FixtureRegistry;

void main() {
  group('T-20/T-21/T-22/T-23/T-24 Phase 2 UX & Declarative Frontend', () {
    test(
      'isMangaWork is strictly true only for explicit manga works (T-20)',
      () {
        final illust = SourceWork.fromJson('pixiv', {
          'id': '1',
          'type': 'illust',
          'assets': [
            {'id': 'p0', 'mediaKind': 'image'},
            {'id': 'p1', 'mediaKind': 'image'},
          ],
        });
        final manga = SourceWork.fromJson('pixiv', {
          'id': '2',
          'type': 'manga',
          'assets': [
            {'id': 'p0', 'mediaKind': 'image'},
            {'id': 'p1', 'mediaKind': 'image'},
          ],
        });
        expect(isMangaWork(illust), isFalse);
        expect(isMangaWork(manga), isTrue);
      },
    );

    test('SourceSwitchOverlay reserves zero top-left dead space (T-21)', () {
      expect(SourceSwitchOverlay.inset, 0.0);
      expect(SourceSwitchOverlay.top, 0.0);
      expect(SourceSwitchOverlay.height, 0.0);
      expect(SourceSwitchOverlay.widthFor(null), 0.0);
      expect(SourceSwitchOverlay.widthFor('pixiv'), 0.0);
    });

    testWidgets('FloatingSourceOrb expands anchored popover on tap (T-21)', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: const SourceSwitchOverlay(
              child: Scaffold(body: Center(child: Text('Home Body'))),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('floating_source_orb')), findsOneWidget);
      expect(find.byKey(const Key('source_orb_popover_panel')), findsNothing);

      await tester.tap(find.byKey(const Key('floating_source_orb')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('source_orb_popover_panel')), findsOneWidget);
      expect(find.byKey(const Key('floating_source_orb')), findsNothing);

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('source_orb_popover_panel')), findsNothing);
      expect(find.byKey(const Key('floating_source_orb')), findsOneWidget);
    });

    testWidgets(
      'WowPillSearchTrigger triggers search and embedded image search (T-22)',
      (tester) async {
        var tappedSearch = false;
        var tappedImageSearch = false;
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(
              appBar: AppBar(
                title: WowPillSearchTrigger(
                  hintText: '搜索作品或作者',
                  onTap: () => tappedSearch = true,
                  onImageSearch: () => tappedImageSearch = true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('top_pill_search_trigger')));
        await tester.pump();
        expect(tappedSearch, isTrue);

        await tester.tap(
          find.byKey(const ValueKey('top_pill_image_search_button')),
        );
        await tester.pump();
        expect(tappedImageSearch, isTrue);
      },
    );

    test(
      'resolveDeclarativeDisplayOverrides applies preset & columns without clobbering user overrides (T-23)',
      () {
        final masonry = SourceEntryPresentation.fromJson({
          'layoutPreset': 'editorial_masonry',
          'layoutConfig': {'columns': 3},
        });
        final resolved = resolveDeclarativeDisplayOverrides(
          masonry,
          currentDisplay: {'layout': 'grid', 'columns': 2},
          userOverrideKeys: const {},
        );
        expect(resolved, isNotNull);
        expect(resolved!['layout'], 'masonry');
        expect(resolved['columns'], 3);

        final respected = resolveDeclarativeDisplayOverrides(
          masonry,
          currentDisplay: {'layout': 'list', 'columns': 2},
          userOverrideKeys: const {'layout', 'columns'},
        );
        expect(respected, isNull);
      },
    );

    test(
      'resolveDeclaredSurfaceId resolves entry and default surfaces only with renderSurface capability (T-24)',
      () {
        final withSurface = SourceDescription.fromJson({
          'operations': ['browse', 'renderSurface', 'onAction'],
          'entries': [
            {'id': 'discover', 'label': '发现', 'surfaceId': 'discover_home'},
            {'id': 'home', 'label': '首页'},
          ],
          'presentation': {
            'surfaces': {'default': 'main_surface'},
          },
        });
        expect(
          resolveDeclaredSurfaceId(withSurface, entryId: 'discover'),
          'main_surface',
        );

        final entrySpecific = SourceDescription.fromJson({
          'operations': ['browse', 'renderSurface'],
          'entries': [
            {'id': 'discover', 'label': '发现', 'surfaceId': 'discover_home'},
          ],
        });
        expect(
          resolveDeclaredSurfaceId(entrySpecific, entryId: 'discover'),
          'discover_home',
        );

        final withoutCap = SourceDescription.fromJson({
          'operations': ['browse'],
          'presentation': {
            'surfaces': {'default': 'main_surface'},
          },
        });
        expect(resolveDeclaredSurfaceId(withoutCap, entryId: 'home'), isNull);
      },
    );

    test(
      'HostSettings splits Local Management into separate history, localTags, and blocking',
      () {
        final allSections = HostSettings.groups.values
            .expand((v) => v)
            .toList();
        expect(allSections, contains(HostSettingsSection.library));
        expect(allSections, contains(HostSettingsSection.localTags));
        expect(allSections, contains(HostSettingsSection.blocking));
      },
    );

    testWidgets(
      'VisualCardFeedStudio supports long-press resize and long-press element delete',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final changes = <(String, dynamic)>[];
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(
              body: SingleChildScrollView(
                child: VisualCardFeedStudio(
                  values: const {
                    'layout': 'masonry',
                    'showTitle': true,
                    'showCreator': true,
                    'showSourceBadge': true,
                    'showMediaBadges': true,
                    'showLocalStatus': true,
                  },
                  preferences: prefs,
                  onChanged: (k, v) async => changes.add((k, v)),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('declarative-card-studio')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('declarative-component-palette')),
          findsOneWidget,
        );

        // Long-press a placed element -> delete confirmation pill appears -> tap removes it.
        await tester.longPress(
          find.byKey(const ValueKey('placed-el:showSourceBadge')),
        );
        await tester.pumpAndSettle();
        final deleteBtn = find.byKey(
          const ValueKey('studio-confirm-delete:showSourceBadge'),
        );
        expect(deleteBtn, findsOneWidget);
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        expect(changes, contains(('showSourceBadge', false)));

        // Switch layout visually via thumbnail card.
        await tester.tap(find.byKey(const ValueKey('studio-layout:grid')));
        await tester.pumpAndSettle();
        expect(changes, contains(('layout', 'grid')));
      },
    );

    testWidgets(
      'BrowsingExperienceEditorScreen -> double-tap card -> CardCanvasEditorScreen jiggle delete & shatter',
      (tester) async {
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
        final registry = FixtureRegistry(store);

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: BrowsingExperienceEditorScreen(registry),
          ),
        );
        await tester.pumpAndSettle();

        // Stage 1: live sample browsing feed renders.
        expect(
          find.byKey(const ValueKey('browsing-experience-feed')),
          findsOneWidget,
        );
        final firstCard = find.byKey(const ValueKey('experience-card:0'));
        expect(firstCard, findsOneWidget);

        // Double-tap sample card -> smooth Hero transition into Stage 2 Card Canvas.
        final center = tester.getCenter(firstCard);
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(center);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('card-canvas-palette')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('canvas-el:showSourceBadge')),
          findsOneWidget,
        );

        // Long-press a placed card element -> enters launcher jiggle mode with top-right × delete badge.
        await tester.longPress(
          find.byKey(const ValueKey('canvas-el:showSourceBadge')),
        );
        await tester.pump(const Duration(milliseconds: 120));

        final deleteBadge = find.byKey(
          const ValueKey('canvas-delete:showSourceBadge'),
        );
        expect(deleteBadge, findsOneWidget);

        // Tap top-right × -> confirmation dialog -> confirm removes element with shatter burst.
        await tester.tap(deleteBadge);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('移除「来源角标」？'), findsOneWidget);

        await tester.tap(find.text('确认移除'));
        await tester.pump(const Duration(milliseconds: 80));
        expect(registry.gallery.defaultDisplay['showSourceBadge'], isFalse);

        // Let shatter burst finish cleanly.
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.byKey(const ValueKey('canvas-el:showSourceBadge')),
          findsNothing,
        );
      },
    );

    testWidgets('WowShatterBurst plays and notifies onCompleted cleanly', (
      tester,
    ) async {
      var completed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: WowShatterBurst(
                color: Colors.blueAccent,
                size: 64,
                onCompleted: () => completed = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(completed, isFalse);
      await tester.pumpAndSettle();
      expect(completed, isTrue);
    });
  });
}
