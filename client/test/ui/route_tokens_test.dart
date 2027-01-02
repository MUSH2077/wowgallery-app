import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/design_tokens.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/shared/widgets/wow_motion_kit.dart';

void main() {
  test('typography and motion defaults', () {
    for (final theme in [
      buildLightTheme(),
      buildDarkTheme(),
      buildPaperTheme(),
    ]) {
      final text = theme.textTheme;
      expect(
        [
          text.bodySmall!.fontSize,
          text.labelMedium!.fontSize,
          text.titleSmall!.fontSize,
        ],
        [13, 12, 14],
      );
    }
    expect(WowDesignTokens.sharedElementMotion.inMilliseconds, 380);
  });
  testWidgets(
    'peer uses calm fade, push uses subtle slide, and reduced motion bypasses both',
    (tester) async {
      for (final reduced in [true, false]) {
        for (final level in WowRouteLevel.values) {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                data: MediaQueryData(disableAnimations: reduced),
                child: Builder(
                  builder: (context) => wowPageTransition(
                    context,
                    const AlwaysStoppedAnimation(.45),
                    const Text('page'),
                    level: level,
                  ),
                ),
              ),
            ),
          );
          final page = find.text('page');
          expect(
            find.ancestor(of: page, matching: find.byType(ScaleTransition)),
            findsNothing,
          );
          expect(
            find.ancestor(of: page, matching: find.byType(FadeTransition)),
            reduced ? findsNothing : findsOneWidget,
          );
          final slides = find.ancestor(
            of: page,
            matching: find.byType(SlideTransition),
          );
          if (reduced || level == WowRouteLevel.peer) {
            expect(slides, findsNothing);
          } else {
            expect(slides, findsOneWidget);
            final slide = tester.widget<SlideTransition>(slides);
            expect(slide.position.value.dx, lessThanOrEqualTo(0.03));
          }
        }
      }
    },
  );
}
