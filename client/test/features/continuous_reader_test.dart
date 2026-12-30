import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/gallery_continuous_reader.dart';

void main() {
  test(
    'page gutters never enter the saved image fraction or trail the last page',
    () {
      final geometry = ReaderGeometry(
        List.filled(3, const Size(100, 200)),
        const Size(100, 150),
        'width',
        gap: 16,
      );
      expect(geometry.offsets, [0, 216, 432, 632]);
      expect(geometry.anchorAt(208).fraction, 1);
      expect(geometry.anchorAt(216).index, 1);
      expect(geometry.offsetFor(const ReaderAnchor(1, .5)), 316);
      expect(geometry.visible(210, 30), {0, 1});
    },
  );
  test('normalized anchors survive width, fit and decoded size changes', () {
    final old = ReaderGeometry(
      [const Size(100, 500), null, const Size(100, 100)],
      const Size(400, 600),
      'width',
    );
    final anchor = old.anchorAt(1000);
    expect(anchor.index, 0);
    expect(anchor.fraction, .5);
    final rotated = ReaderGeometry(
      [const Size(100, 500), const Size(100, 200), const Size(100, 100)],
      const Size(600, 400),
      'width',
    );
    expect(rotated.offsetFor(anchor), 1500);
    expect(rotated.anchorAt(rotated.offsetFor(anchor)).fraction, .5);
  });
  testWidgets(
    '100 page work builds visible pages, jumps directly and preserves anchor after rotation',
    (tester) async {
      final controller = ContinuousReaderController()
        ..anchor = const ReaderAnchor(73, .25);
      addTearDown(controller.dispose);
      var gap = 0.0;
      var width = 400.0;
      final built = <int>{};
      Set<int> visible = {};
      Future<void> render() => tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: width,
              height: 300,
              child: GalleryContinuousReader(
                controller: controller,
                gap: gap,
                fit: 'width',
                sizes: List.filled(100, const Size(100, 200)),
                onAnchor: (_) {},
                onVisible: (value) => visible = value,
                pageBuilder: (_, index, size, viewport) {
                  built.add(index);
                  return SizedBox.fromSize(size: size, child: Text('$index'));
                },
              ),
            ),
          ),
        ),
      );
      await render();
      await tester.pumpAndSettle();
      expect(controller.anchor.index, 73);
      expect(controller.anchor.fraction, closeTo(.25, .001));
      expect(visible, {73});
      expect(built.length, lessThan(8));
      gap = 24;
      await render();
      await tester.pumpAndSettle();
      expect(controller.anchor.index, 73);
      expect(controller.anchor.fraction, closeTo(.25, .001));
      expect(tester.getTopLeft(find.text('73')).dy, closeTo(-50, .1));
      width = 600;
      await render();
      await tester.pumpAndSettle();
      expect(controller.anchor.index, 73);
      expect(controller.anchor.fraction, closeTo(.25, .001));
      controller.jump(const ReaderAnchor(99));
      await tester.pumpAndSettle();
      expect(visible, {99});
      expect(tester.takeException(), isNull);
    },
  );
}
