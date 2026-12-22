import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/gallery_danmaku.dart';

void main() {
  const top = DanmakuItemType.top;
  const bottom = DanmakuItemType.bottom;
  const scroll = DanmakuItemType.scroll;
  for (final area in [0.25, 0.65, 1.0]) {
    testWidgets('fixed and moving cues share the visible $area area safely', (
      tester,
    ) async {
      late DanmakuController<void> canvas;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 344,
              height: 480,
              child: DanmakuScreen<void>(
                option: DanmakuPreferences(area: area).toOption(),
                createdController: (value) => canvas = value,
              ),
            ),
          ),
        ),
      );
      void add(DanmakuItemType type, String label) =>
          canvas.addWithoutOverlap(DanmakuContentItem<void>(label, type: type));
      for (final first in [top, scroll]) {
        canvas.clear();
        add(first, 'first');
        add(first == top ? scroll : top, 'next');
        add(bottom, 'bottom');
        await tester.pump();
        expect(canvas.scrollDanmaku, hasLength(1));
        expect(canvas.staticDanmaku, hasLength(2));
        for (var i = 0; i < 50; i++) {
          add([top, bottom, scroll][i % 3], 'cue $i');
        }
        await tester.pump();
        final rows = <Rect>[];
        for (final item in canvas.staticDanmaku.followedBy(
          canvas.scrollDanmaku,
        )) {
          expect(item.yPosition + item.height, lessThanOrEqualTo(480 * area));
          final y = item.content.type == bottom
              ? canvas.viewHeight - item.yPosition - item.height
              : item.yPosition;
          final rect = Rect.fromLTWH(0, y, 344, item.height);
          expect(rows.any(rect.overlaps), isFalse);
          rows.add(rect);
        }
        expect(rows.length, inInclusiveRange(3, 30));
      }
      canvas.clear();
      add(scroll, 'early');
      final first = canvas.scrollDanmaku.single;
      first.xPosition = 120;
      add(scroll, 'short');
      expect(canvas.scrollDanmaku.last.yPosition, first.yPosition);
      add(scroll, 'much longer line that will catch the first cue');
      expect(canvas.scrollDanmaku.last.yPosition, greaterThan(first.yPosition));
      canvas.clear();
      canvas.updateOption(canvas.option.copyWith(hideTop: true));
      add(top, 'hidden');
      expect(canvas.staticDanmaku, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
