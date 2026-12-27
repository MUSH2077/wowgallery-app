import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/shared/widgets/inertial_scrub.dart';

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'scrub commits once after fling and overscroll (reduced=$reduced)',
      (tester) async {
        final commits = <double>[];
        var last = 0.0;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Center(
                child: SizedBox(
                  width: 400,
                  height: 80,
                  child: InertialScrub(
                    enabled: true,
                    target: 'video',
                    onPreview: (v) => last = v,
                    onCommit: commits.add,
                    onCancel: () {},
                    tick: (v) => (v * 10).floor(),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        );
        final bar = find.byType(InertialScrub);
        await tester.tap(bar);
        expect(commits.single, .5);
        await tester.flingFrom(
          tester.getCenter(bar),
          const Offset(80, 0),
          1100,
        );
        await tester.pumpAndSettle();
        expect(commits, hasLength(2));
        expect(last, reduced ? closeTo(.7, .02) : greaterThan(.7));
        await tester.dragFrom(tester.getCenter(bar), const Offset(-280, 0));
        await tester.pumpAndSettle();
        expect(commits, hasLength(3));
        expect(commits.last, 0);
      },
    );
  }
}
