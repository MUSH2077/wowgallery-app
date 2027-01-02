import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/features/source_host/gallery_pinch_config.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';
import 'package:wowgallery/shared/widgets/gallery_density.dart';

void main() {
  test('resized cards keep the 120dp minimum unless metadata is hidden', () {
    expect(galleryColumns(320, 320, 6, dense: false, resized: true), 2);
    expect(galleryColumns(360, 120, 3, dense: false, resized: true), 3);
    expect(galleryColumns(320, 120, 4, dense: true, resized: true), 4);
  });

  for (final remember in [false, true]) {
    testWidgets('pinch keeps anchor and respects session scope ($remember)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'wowgallery_preferences_local_v1': jsonEncode({
          'rememberBrowsePinch': remember,
        }),
      });
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      );
      final gallery = GalleryState(store);
      final scroll = ScrollController(initialScrollOffset: 900);
      addTearDown(scroll.dispose);
      var refresh = 0, held = 0;
      var selecting = false;
      final values = {'layout': 'grid', 'columnsLandscape': 2};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryPinch(
              config: gridPinchConfig(gallery, 'library', values, host: true),
              canStart: () => !selecting,
              child: RefreshIndicator(
                onRefresh: () async {
                  refresh++;
                },
                child: CustomScrollView(
                  controller: scroll,
                  slivers: [
                    GalleryCardSliver(
                      settings: values,
                      itemCount: 100,
                      itemKey: (i) => 'work-$i',
                      cardBuilder: (_, i, _) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onLongPress: () => held++,
                        child: SizedBox(height: 120, child: Text('work $i')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final anchor = find.text('work 18');
      final before = tester.getTopLeft(anchor);
      Future<void> pinch() async {
        final a = await tester.startGesture(
          const Offset(200, 280),
          pointer: 11,
        );
        final b = await tester.startGesture(
          const Offset(600, 280),
          pointer: 12,
        );
        await a.moveTo(const Offset(270, 280));
        await b.moveTo(const Offset(530, 280));
        await tester.pump();
        await a.up();
        await b.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
      }

      await pinch();
      expect(
        tester.widget<GalleryDensity>(find.byType(GalleryDensity)).columns,
        3,
      );
      expect(tester.getTopLeft(anchor).dy, closeTo(before.dy, 1));
      expect(
        gallery.hostDisplayOverrides('library')['columnsLandscape'],
        remember ? 3 : isNull,
      );
      expect(gallery.hostDisplayOverrides('other'), isEmpty);
      expect(refresh, 0);
      expect(held, 0);
      await tester.pump(const Duration(seconds: 1));
      selecting = true;
      await pinch();
      expect(
        tester.widget<GalleryDensity>(find.byType(GalleryDensity)).columns,
        3,
      );
      await tester.longPress(anchor);
      expect(held, 1);
      selecting = false;
      scroll.jumpTo(0);
      await tester.pump();
      await tester.dragFrom(const Offset(200, 90), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(refresh, 1);
    });
  }

  test(
    'compact, balanced, and comfortable densities yield distinct columns and spacing on phones',
    () {
      for (final width in const [360.0, 390.0, 412.0]) {
        final compactCols = galleryColumns(
          width,
          galleryCardWidth(const {'densityPortrait': 'compact'}),
          0,
          dense: false,
          compact: true,
        );
        final balancedCols = galleryColumns(
          width,
          galleryCardWidth(const {'densityPortrait': 'balanced'}),
          0,
          dense: false,
        );
        final comfortableCols = galleryColumns(
          width,
          galleryCardWidth(const {'densityPortrait': 'comfortable'}),
          0,
          dense: false,
        );
        expect(compactCols, 3, reason: 'compact cols at width=$width');
        expect(balancedCols, 2, reason: 'balanced cols at width=$width');
        expect(comfortableCols, 1, reason: 'comfortable cols at width=$width');
      }
      final compactGap = galleryEffectiveSpacing(const {
        'densityPortrait': 'compact',
        'spacingDp': 8,
      });
      final balancedGap = galleryEffectiveSpacing(const {
        'densityPortrait': 'balanced',
        'spacingDp': 8,
      });
      final comfortableGap = galleryEffectiveSpacing(const {
        'densityPortrait': 'comfortable',
        'spacingDp': 8,
      });
      expect(compactGap, lessThan(balancedGap));
      expect(balancedGap, lessThan(comfortableGap));
    },
  );
}
