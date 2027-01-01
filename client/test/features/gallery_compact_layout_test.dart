import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/gallery_controls.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/source_branding.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';
import 'gallery_creator_pages_test.dart' show CreatorRegistry;
import 'gallery_preview_settings_test.dart' show app;
import 'source_host_test.dart' show fixture;

void main() {
  testWidgets(
    'source badges stay right aligned in narrow cards without squeezing the creator',
    (tester) async {
      final registry = await fixture();
      for (final name in ['X', 'A very long source instance name']) {
        await registry.store.save(
          registry.store.find('sample.one').copyWith(name: name),
        );
        for (final width in [128.0, 136.0, 220.0]) {
          for (final scale in [1.0, 2.0]) {
            await tester.pumpWidget(
              app(
                registry,
                Scaffold(
                  body: SingleChildScrollView(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: width,
                        child: SourceWorkCard(
                          registry,
                          SourceWork.fromJson('sample.one', {
                            'id': 'narrow',
                            'title': 'Narrow work',
                            'creator': {
                              'id': 'author',
                              'name': 'Long creator name',
                            },
                            'assets': [],
                          }),
                        ),
                      ),
                    ),
                  ),
                ),
                scale: scale,
              ),
            );
            await tester.pumpAndSettle();
            final badge = tester.getRect(find.byType(SourceBrandBadge));
            final card = tester.getRect(find.byType(SourceWorkCard));
            expect(badge.right, closeTo(card.right - 8, .1));
            expect(
              tester.getRect(find.text('Long creator name')).right,
              lessThanOrEqualTo(badge.left - 5.9),
            );
            expect(
              tester.getTopLeft(find.text(name)).dy,
              closeTo(tester.getTopLeft(find.text('Long creator name')).dy, .1),
            );
            expect(tester.takeException(), isNull);
          }
        }
      }
    },
  );
  testWidgets(
    'card timestamps wrap within the information area at large text',
    (tester) async {
      final registry = await fixture();
      await registry.gallery.setDisplay('sample.one', 'showTime', true);
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SingleChildScrollView(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 250,
                  child: SourceWorkCard(
                    registry,
                    SourceWork.fromJson('sample.one', {
                      'id': 'time',
                      'title': 'Time',
                      'assets': [],
                      'postedAt': '2026-10-01T12:00:00Z',
                      'timestampKind': 'published',
                    }),
                  ),
                ),
              ),
            ),
          ),
          scale: 2,
        ),
      );
      await tester.pumpAndSettle();
      final timestamp = find.byWidgetPredicate(
        (widget) => widget is Text && widget.data?.contains('2026') == true,
      );
      expect(timestamp, findsOneWidget);
      final timeBounds = tester.getRect(timestamp);
      final cardBounds = tester.getRect(find.byType(SourceWorkCard));
      expect(timeBounds.right, lessThanOrEqualTo(cardBounds.right - 8));
      expect(timeBounds.height, greaterThan(32));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'later status badges do not reserve blank information on plain grid rows',
    (tester) async {
      tester.view.physicalSize = const Size(400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final registry = await fixture();
      await registry.gallery.setDisplay('sample.one', 'layout', 'grid');
      await registry.gallery.setDisplay('sample.one', 'columnsPortrait', 2);
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: CustomScrollView(
              slivers: [
                SourceWorkSliver(registry, 'sample.one', [
                  for (var i = 0; i < 5; i++)
                    {
                      'id': '$i',
                      'title': 'Work $i',
                      'creator': {'id': 'author', 'name': 'Author'},
                      'isAiGenerated': i == 2,
                      'assets': [],
                    },
                ]),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final cards = find.byType(GalleryWorkCard);
      final plain = tester.getRect(cards.at(0)),
          other = tester.getRect(cards.at(1)),
          badge = tester.getRect(cards.at(2));
      expect(plain.height, other.height);
      expect(badge.height, greaterThan(plain.height + 10));
      expect(badge.top, closeTo(plain.bottom + 8, 0.1));
      expect(plain.width, other.width);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'collapsed creator tabs stay pinned at top without overlapping the floating source orb',
    (tester) async {
      final registry = CreatorRegistry((await fixture()).store, File('unused'));
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        app(registry, const SourceCreator(CreatorRef('sample.one', 'author'))),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -900),
      );
      await tester.pumpAndSettle();
      final source = tester.getRect(find.byTooltip('切换来源'));
      final tabs = tester.getRect(find.byType(TabBar));
      expect(tabs.top, lessThanOrEqualTo(8));
      expect(tabs.bottom, lessThanOrEqualTo(64));
      expect(tabs.overlaps(source), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'changing density preserves explicit column width and column count',
    (tester) async {
      final registry = await fixture();
      await registry.gallery.setDisplay('sample.one', 'columnWidth', 280);
      await registry.gallery.setDisplay('sample.one', 'columnsPortrait', 2);
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SingleChildScrollView(
              child: GalleryDisplayControls(
                registry,
                'sample.one',
                section: GalleryDisplaySection.layout,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('紧凑'));
      await tester.pumpAndSettle();
      expect(registry.gallery.display('sample.one')['columnWidth'], 280);
      expect(registry.gallery.display('sample.one')['columnsPortrait'], 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'grid combinations remain compact without overflow at large text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final registry = await fixture();
      await registry.gallery.setDisplay('sample.one', 'layout', 'grid');
      for (var flags = 0; flags < 8; flags++) {
        await registry.gallery.setDisplay(
          'sample.one',
          'showTitle',
          flags & 1 != 0,
        );
        await registry.gallery.setDisplay(
          'sample.one',
          'showCreator',
          flags & 2 != 0,
        );
        await registry.gallery.setDisplay(
          'sample.one',
          'showBadges',
          flags & 4 != 0,
        );
        await tester.pumpWidget(
          app(
            registry,
            Scaffold(
              body: CustomScrollView(
                slivers: [
                  SourceWorkSliver(registry, 'sample.one', [
                    {
                      'id': 'one',
                      'title': '很长的作品标题',
                      'isAiGenerated': true,
                      'isFavorite': true,
                      'rating': 'r18',
                      'type': 'ugoira',
                      'series': {'id': 'series', 'title': '很长的系列名称'},
                      'creator': {'id': 'author', 'name': '很长的作者名称'},
                      'assets': [],
                    },
                  ]),
                ],
              ),
            ),
            scale: 2,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'flags=$flags');
      }
    },
  );
  testWidgets('creator name, follow and deposit occupy the same row', (
    tester,
  ) async {
    final registry = CreatorRegistry((await fixture()).store, File('unused'));
    await tester.pumpWidget(
      app(registry, const SourceCreator(CreatorRef('sample.one', 'author'))),
    );
    await tester.pumpAndSettle();
    final name = tester.getRect(find.text('作者').first);
    final follow = tester.getRect(find.widgetWithText(FilledButton, '关注'));
    final dock = find.byKey(const ValueKey('detail-library-dock'));
    expect(dock, findsOneWidget);
    expect((name.center.dy - follow.center.dy).abs(), lessThan(12));
    expect(tester.getRect(dock).top, greaterThan(follow.bottom));
    final tabs = tester.getRect(find.byType(TabBar));
    expect(tabs.height, lessThanOrEqualTo(64));
    expect(tester.takeException(), isNull);
  });

  testWidgets('grid without metadata has no reserved information area', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final registry = (await fixture());
    for (final entry in {
      'layout': 'grid',
      'columnsPortrait': 2,
      'showTitle': false,
      'showCreator': false,
      'showBadges': false,
    }.entries) {
      await registry.gallery.setDisplay('sample.one', entry.key, entry.value);
    }
    await tester.pumpWidget(
      app(
        registry,
        Scaffold(
          body: CustomScrollView(
            slivers: [
              SourceWorkSliver(registry, 'sample.one', [
                {'id': 'one', 'title': 'hidden', 'assets': []},
                {'id': 'two', 'title': 'hidden', 'assets': []},
              ]),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final card = tester.getRect(find.byType(GalleryWorkCard).first);
    expect(card.height, lessThanOrEqualTo(card.width + 8));
    expect(find.text('hidden'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
