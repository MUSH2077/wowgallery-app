import 'package:wowgallery/shared/widgets/motion/wow_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';

Map<int, double> itemsPositions(WidgetTester tester) {
  final cards = <MapEntry<int, double>>[];
  for (var i = 0; i < 80; i++) {
    final finder = find.byKey(ValueKey(i));
    if (finder.evaluate().isEmpty) continue;
    final top = tester.getTopLeft(finder).dy;
    if (top > -140 && top < 600) cards.add(MapEntry(i, top));
  }
  cards.sort((a, b) => a.value.compareTo(b.value));
  return Map.fromEntries(cards);
}

void main() {
  testWidgets('FLIP preserves item keys between list, grid and masonry', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    for (final layout in ['list', 'grid', 'masonry', 'list']) {
      await tester.pumpWidget(
        MaterialApp(
          home: CustomScrollView(
            controller: scroll,
            slivers: [
              GalleryCardSliver(
                settings: {'layout': layout, 'columnsLandscape': 2},
                itemCount: 4,
                itemKey: (i) => 'work-$i',
                cardBuilder: (ctx, i, fixed) =>
                    SizedBox(height: 80, child: Text('Work $i')),
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 90));
      expect(find.byType(WowFlipItem), findsNWidgets(4));
      for (var i = 0; i < 4; i++) {
        expect(find.byKey(ValueKey<Object>('work-$i')), findsOneWidget);
      }
      await tester.pumpAndSettle();
      expect(scroll.offset, 0);
      expect(tester.takeException(), isNull);
    }
  });

  for (final layout in ['grid', 'masonry', 'timeline']) {
    testWidgets(
      '$layout keeps the visible card anchored when newer cards are inserted',
      (tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);
        late StateSetter update;
        var ids = List.generate(80, (i) => i);
        Widget card(int id) =>
            SizedBox(key: ValueKey(id), height: 140, child: Text('Work $id'));
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                final items = ids;
                final settings = <String, dynamic>{
                  'layout': layout,
                  'columnsPortrait': 2,
                  'columnsLandscape': 2,
                };
                return Scaffold(
                  body: CustomScrollView(
                    controller: controller,
                    slivers: [
                      if (layout == 'timeline')
                        GalleryCardSliver.custom(
                          settings: settings,
                          itemCount: items.length,
                          itemKey: (index) => items[index],
                          preserveOnReorder: true,
                          sliverBuilder: (context, wrap) => SliverGrid.builder(
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  mainAxisExtent: 140,
                                ),
                            itemCount: items.length,
                            itemBuilder: (_, index) =>
                                wrap(items[index], card(items[index])),
                          ),
                        )
                      else
                        GalleryCardSliver(
                          settings: settings,
                          itemCount: items.length,
                          itemKey: (index) => items[index],
                          preserveOnReorder: true,
                          cardBuilder: (_, index, fixed) => card(items[index]),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
        controller.jumpTo(950);
        await tester.pumpAndSettle();
        final visible = itemsPositions(tester);
        final target = visible.entries.first;
        update(() => ids = [-4, -3, -2, -1, ...ids]);
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.byKey(ValueKey(target.key))).dy,
          closeTo(target.value, 2),
        );
      },
    );
  }

  for (final layout in ['masonry', 'grid', 'list']) {
    testWidgets('$layout scrolling reuses unchanged visible cards', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final builds = <int, int>{};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              controller: controller,
              slivers: [
                GalleryCardSliver(
                  settings: {
                    'layout': layout,
                    'columnsPortrait': 2,
                    'columnsLandscape': 2,
                  },
                  itemCount: 100,
                  cardBuilder: (_, index, fixed) {
                    builds.update(index, (v) => v + 1, ifAbsent: () => 1);
                    return SizedBox(
                      key: ValueKey('card-$index'),
                      height: 180,
                      child: Text('Card $index'),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      final before = builds[0]!;
      for (final offset in [12.0, 24.0, 36.0]) {
        controller.jumpTo(offset);
        await tester.pump();
      }
      expect(find.byKey(const ValueKey('card-0')), findsOneWidget);
      expect(builds[0], before);
    });
  }

  testWidgets('new items, layout and callbacks replace the previous cards', (
    tester,
  ) async {
    late StateSetter update;
    var version = 'Before', layout = 'masonry', count = 1;
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (_, setState) {
            update = setState;
            final current = version;
            return Scaffold(
              body: CustomScrollView(
                slivers: [
                  GalleryCardSliver(
                    settings: {'layout': layout},
                    itemCount: count,
                    cardBuilder: (_, index, fixed) => GestureDetector(
                      onTap: () => taps.add(current),
                      child: SizedBox(
                        height: 180,
                        child: Text('$current $index fixed=$fixed'),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('Before 0 fixed=false'));
    update(() {
      version = 'After';
      layout = 'grid';
      count = 2;
    });
    await tester.pump();
    expect(find.textContaining('Before'), findsNothing);
    expect(find.text('After 1 fixed=true'), findsOneWidget);
    await tester.tap(find.text('After 0 fixed=true'));
    expect(taps, ['Before', 'After']);
  });

  testWidgets('resizing relays new widths and recalculates the column limit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              GalleryCardSliver(
                settings: const {'columnsPortrait': 4},
                itemCount: 10,
                cardBuilder: (_, index, fixed) =>
                    SizedBox(key: ValueKey('card-$index'), height: 180),
              ),
            ],
          ),
        ),
      ),
    );
    final card = find.byKey(const ValueKey('card-0'));
    expect(tester.getSize(card).width, 140);
    tester.view.physicalSize = const Size(620, 900);
    await tester.pump();
    expect(tester.getSize(card).width, 145);
    tester.view.physicalSize = const Size(400, 900);
    await tester.pump();
    expect(tester.getSize(card).width, 188);
  });
}
