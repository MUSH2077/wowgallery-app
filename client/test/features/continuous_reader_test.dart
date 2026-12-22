import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/gallery_continuous_reader.dart';

void main() {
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
