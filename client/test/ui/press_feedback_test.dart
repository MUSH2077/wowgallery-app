import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/shared/widgets/motion/wow_motion.dart';

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'press preserves child, long press, swipe and tap (reduced=$reduced)',
      (tester) async {
        var taps = 0, longs = 0, buttons = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(disableAnimations: reduced),
                child: PageView(
                  children: [
                    WowSpringPress(
                      onTap: () => taps++,
                      onLongPress: () => longs++,
                      child: Center(
                        child: IconButton(
                          onPressed: () => buttons++,
                          icon: const Icon(Icons.star),
                        ),
                      ),
                    ),
                    const Center(child: Text('next')),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byIcon(Icons.star));
        await tester.tapAt(const Offset(40, 40));
        final touch = await tester.startGesture(const Offset(40, 40));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final transform = tester.widget<Transform>(
          find
              .descendant(
                of: find.byType(WowSpringPress),
                matching: find.byType(Transform),
              )
              .first,
        );
        expect(
          transform.transform.entry(0, 0),
          closeTo(reduced ? 1 : .96, .002),
        );
        await touch.up();
        await tester.dragFrom(const Offset(720, 100), const Offset(-600, 0));
        await tester.pumpAndSettle();
        expect(find.text('next'), findsOneWidget);
        expect([taps, longs, buttons], [1, 1, 1]);
      },
    );
  }
}
