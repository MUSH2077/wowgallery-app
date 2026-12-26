import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/design_tokens.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/core/visual_quality_tier.dart';
import 'package:wowgallery/shared/widgets/motion/wow_motion.dart';
import 'package:wowgallery/shared/widgets/shaders/wow_2d_shaders.dart';

void main() {
  group('T-11 VisualQualityTier & Paper Theme', () {
    test('auto tier drops to tier0Lite when disableAnimations is true', () {
      expect(
        resolveVisualQualityTier(
          override: VisualQualityOverride.auto,
          disableAnimations: true,
        ),
        VisualQualityTier.tier0Lite,
      );
      expect(
        resolveVisualQualityTier(
          override: VisualQualityOverride.auto,
          disableAnimations: false,
          isLowEndDevice: true,
        ),
        VisualQualityTier.tier1Balanced,
      );
      expect(
        resolveVisualQualityTier(
          override: VisualQualityOverride.tier2High,
          disableAnimations: true,
        ),
        VisualQualityTier.tier2High,
      );
    });

    test('paper theme provides high contrast text on warm paper surface', () {
      final paper = buildPaperTheme();
      final tokens = paper.extension<WowDesignTokens>()!;
      expect(tokens.canvas.computeLuminance(), greaterThan(0.85));
      expect(tokens.text.computeLuminance(), lessThan(0.05));
    });
  });

  group('T-12 2D Shader Widgets & Tier Degradation', () {
    testWidgets(
      'WowGlassSurface, WowScrollEdgeBlur, WowAmbientBackdrop, WowRevealTransition render safely across tiers',
      (tester) async {
        for (final tier in VisualQualityTier.values) {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildDarkTheme(),
              home: Scaffold(
                body: WowAmbientBackdrop(
                  colorA: const Color(0xFF1E3A8A),
                  colorB: const Color(0xFF0F172A),
                  colorC: const Color(0xFF090D16),
                  tier: tier,
                  child: Column(
                    children: [
                      WowScrollEdgeBlur(edge: VerticalDirection.up, tier: tier),
                      WowRevealTransition(
                        progress: 0.5,
                        tier: tier,
                        child: WowGlassSurface(
                          tier: tier,
                          padding: const EdgeInsets.all(12),
                          child: Text('Tier ${tier.name}'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(find.text('Tier ${tier.name}'), findsOneWidget);
        }
      },
    );
  });

  group('T-13 Interruptible Spring & FlipLayoutSwitcher', () {
    testWidgets(
      'FlipLayoutSwitcher switches modes cleanly with and without reduced motion',
      (tester) async {
        var tapped = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(),
            home: Scaffold(
              body: FlipLayoutSwitcher(
                mode: FlipViewMode.list,
                child: WowSpringPress(
                  onTap: () => tapped = true,
                  child: const Text('List View'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('List View'));
        await tester.pumpAndSettle();
        expect(tapped, isTrue);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(),
            home: const MediaQuery(
              data: MediaQueryData(disableAnimations: true),
              child: Scaffold(
                body: FlipLayoutSwitcher(
                  mode: FlipViewMode.masonry,
                  child: Text('Masonry View'),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Masonry View'), findsOneWidget);
      },
    );
  });
}
