import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_declarative_layouts.dart';
import 'package:wowgallery/features/source_host/gallery_reader_layout.dart';
import 'package:wowgallery/features/source_host/source_switcher.dart';
import 'package:wowgallery/features/source_host/surface/source_surface_host.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';

void main() {
  group('T-20/T-21/T-22/T-23/T-24 Phase 2 UX & Declarative Frontend', () {
    test('isMangaWork is strictly true only for explicit manga works (T-20)', () {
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
    });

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

    testWidgets('WowPillSearchTrigger triggers search and embedded image search (T-22)', (
      tester,
    ) async {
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
    });

    test('resolveDeclarativeDisplayOverrides applies preset & columns without clobbering user overrides (T-23)', () {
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
    });

    test('resolveDeclaredSurfaceId resolves entry and default surfaces only with renderSurface capability (T-24)', () {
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
    });
  });
}
