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
    'peer and push differ and bypass transitions with reduced motion',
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
            find.ancestor(
              of: page,
              matching: find.byType(
                level == WowRouteLevel.peer ? ScaleTransition : SlideTransition,
              ),
            ),
            reduced ? findsNothing : findsOneWidget,
          );
        }
      }
    },
  );
}
