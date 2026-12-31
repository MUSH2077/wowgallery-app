import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/design_tokens.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/gallery_controls.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/gallery_preferences.dart';
import 'package:wowgallery/shared/widgets/gallery_card_color.dart';
import 'package:wowgallery/shared/widgets/gallery_options_sheet.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';

import '../features/gallery_preview_settings_test.dart'
    show PreviewRegistry, app;
import '../features/source_host_test.dart' show fixture;

void main() {
  group('PixEz-style card styles', () {
    test('GalleryPreferences validates cardStyle choices', () {
      expect(GalleryPreferences.defaults['cardStyle'], 'standard');
      expect(GalleryPreferences.cardKeys, contains('cardStyle'));
      for (final mode in ['standard', 'dynamicColor', 'frostedOverlay']) {
        final validated = GalleryPreferences.validate({'cardStyle': mode});
        expect(validated['cardStyle'], mode);
      }
      expect(
        () => GalleryPreferences.validate({'cardStyle': 'invalid_style'}),
        throwsFormatException,
      );
    });

    test(
      'GalleryCardColorCache extracts dominant color from a real PNG fixture',
      () async {
        final bytes = File(
          'test/fixtures/gallery_preview.png',
        ).readAsBytesSync();
        final sampled = await GalleryCardColorCache.instance.extractFromBytes(
          'test-fixture-key',
          bytes,
        );
        expect(sampled, isNotNull);
        expect(
          GalleryCardColorCache.instance.peek('test-fixture-key'),
          sampled,
        );
      },
    );

    test(
      'GalleryCardColorCache downscales a 120x80 PNG and matches its dominant color',
      () async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 120, 80),
          Paint()..color = const Color(0xFF2563EB),
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(120, 80);
        picture.dispose();
        final pngBytes = (await image.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
        image.dispose();

        final sampled = await GalleryCardColorCache.instance.extractFromBytes(
          'test-downscale-key',
          pngBytes,
        );
        expect(sampled, isNotNull);
        expect((sampled!.b * 255).round(), greaterThan(200));
        expect((sampled.r * 255).round(), lessThan(80));
      },
    );

    for (final mode in ['standard', 'dynamicColor', 'frostedOverlay']) {
      for (final dark in [false, true]) {
        testWidgets(
          'GalleryWorkCard renders cardStyle=$mode (dark=$dark) cleanly',
          (tester) async {
            await tester.pumpWidget(
              MaterialApp(
                theme: dark ? buildDarkTheme() : buildLightTheme(),
                home: Scaffold(
                  body: SizedBox(
                    width: 200,
                    child: GalleryWorkCard(
                      cardStyle: mode,
                      dynamicColor: sampleCardSeedColor(1),
                      media: const SizedBox(
                        width: 200,
                        height: 240,
                        child: ColoredBox(color: Color(0xFF3B82F6)),
                      ),
                      title: 'Sample Artwork',
                      creator: const Text('Artist'),
                      statuses: const [WowStatusBadge(label: 'AI')],
                      onTap: () {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('Sample Artwork'), findsOneWidget);
            expect(find.text('Artist'), findsOneWidget);
            if (mode == 'frostedOverlay') {
              expect(find.byType(BackdropFilter), findsOneWidget);
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets('GalleryCardStylePicker updates selection', (tester) async {
      String selected = 'standard';
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: GalleryCardStylePicker(
                value: selected,
                onChanged: (next) => setState(() => selected = next),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('card-style-option:dynamicColor')),
      );
      await tester.pumpAndSettle();
      expect(selected, 'dynamicColor');
      await tester.tap(
        find.byKey(const ValueKey('card-style-option:frostedOverlay')),
      );
      await tester.pumpAndSettle();
      expect(selected, 'frostedOverlay');
      expect(tester.takeException(), isNull);
    });

    testWidgets('SourceWorkCard dynamicColor updates live on style toggle', (
      tester,
    ) async {
      final file = File('test/fixtures/gallery_preview.png');
      final work = SourceWork.fromJson('sample.one', {
        'id': 'dyn-1',
        'type': 'image',
        'title': 'Dynamic card',
        'assets': [
          {
            'id': 'a1',
            'kind': 'image',
            'width': 400,
            'height': 400,
            'thumbnailUrl': 'https://example.invalid/dyn.png',
          },
        ],
      });
      GalleryCardColorCache.instance.put(
        'sample.one|dyn-1|a1',
        const Color(0xFF3B82F6),
      );
      final registry = PreviewRegistry((await fixture()).store, file)
        ..customWork = work;

      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SizedBox(
              width: 180,
              child: SourceWorkCard(
                registry,
                work,
                displayOverride: const {'cardStyle': 'standard'},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tokens = WowDesignTokens.of(
        tester.element(find.byType(GalleryWorkCard)),
      );
      final standardMaterial = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(GalleryWorkCard),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(standardMaterial.color, tokens.surface);

      // Toggle standard -> dynamicColor without dropping SourceImage.
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SizedBox(
              width: 180,
              child: SourceWorkCard(
                registry,
                work,
                displayOverride: const {'cardStyle': 'dynamicColor'},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final dynamicMaterial = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(GalleryWorkCard),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(dynamicMaterial.color, isNot(equals(tokens.surface)));
      expect(tester.takeException(), isNull);
    });
  });

  group('Declarative GalleryOptionsSpec & WowOptionSectionCard', () {
    testWidgets(
      'GalleryOptionsButton.declarative omits Sort tab when undeclared and renders section cards',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildDarkTheme(),
            home: Scaffold(
              body: GalleryOptionsButton.declarative(
                spec: GalleryOptionsSpec(
                  active: true,
                  sections: [
                    GalleryOptionsSectionSpec(
                      id: 'filter',
                      label: '筛选',
                      icon: Icons.filter_alt_outlined,
                      badgeCount: 1,
                      builder: (_, _) => const WowOptionSectionCard(
                        title: '站点请求条件',
                        icon: Icons.cloud_outlined,
                        child: Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('Filter Body'),
                        ),
                      ),
                    ),
                    GalleryOptionsSectionSpec(
                      id: 'display',
                      label: '显示',
                      icon: Icons.palette_outlined,
                      builder: (_, _) => const WowOptionSectionCard(
                        title: '布局',
                        icon: Icons.grid_view_rounded,
                        child: Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('Display Body'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.tune));
        await tester.pumpAndSettle();

        expect(find.text('浏览选项'), findsNothing);
        expect(find.byTooltip('关闭浏览选项'), findsOneWidget);
        expect(find.text('筛选'), findsOneWidget);
        expect(find.text('显示'), findsOneWidget);
        expect(find.text('排序'), findsNothing);
        expect(find.byType(WowOptionSectionCard), findsOneWidget);
        expect(find.text('Filter Body'), findsOneWidget);

        await tester.tap(find.text('显示'));
        await tester.pumpAndSettle();
        expect(find.text('Display Body'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
