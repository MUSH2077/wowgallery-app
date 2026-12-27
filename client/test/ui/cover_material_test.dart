import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/visual_quality_tier.dart';
import 'package:wowgallery/shared/widgets/cover_backdrop.dart';
import 'package:wowgallery/shared/widgets/shaders/wow_2d_shaders.dart';

void main() {
  test('bright covers leave white controls readable', () {
    final tones = coverTones(
      Uint8List.fromList([
        255,
        255,
        255,
        255,
        180,
        0,
        100,
        255,
        34,
        0,
        60,
        255,
      ]),
    );
    expect(tones.toSet().length, 3);
    for (final c in tones) {
      expect(1.05 / (.05 + c.computeLuminance()), greaterThanOrEqualTo(4.5));
    }
  });
  testWidgets(
    'theme switching reuses its child, coalesces and skips lite and reduced motion',
    (tester) async {
      final key = GlobalKey();
      Future<void> show(
        int id, {
        bool reduced = false,
        VisualQualityTier tier = VisualQualityTier.tier2High,
      }) => tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: WowThemeReveal(
              revision: id,
              tier: tier,
              child: SizedBox(key: key),
            ),
          ),
        ),
      );
      await show(1);
      final ctx = key.currentContext;
      await show(2);
      await tester.pump(const Duration(milliseconds: 100));
      await show(3);
      expect(find.byType(WowRevealTransition), findsOneWidget);
      expect(key.currentContext, same(ctx));
      await show(4, reduced: true);
      expect(find.byType(WowRevealTransition), findsNothing);
      await show(5, tier: VisualQualityTier.tier0Lite);
      expect(find.byType(WowRevealTransition), findsNothing);
      await tester.pumpAndSettle();
    },
  );
}
