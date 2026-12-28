import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/visual_quality_tier.dart';
import 'package:wowgallery/shared/widgets/shaders/wow_2d_shaders.dart';

void main() {
  for (final glass in [true, false]) {
    final name = glass ? 'glass' : 'ambient';
    testWidgets(
      '$name preserves its child across shader load and quality changes',
      (tester) async {
        final mounts = <BuildContext>{};
        const marker = ValueKey('stateful content');
        final child = Builder(
          key: marker,
          builder: (context) {
            mounts.add(context);
            return const SizedBox(width: 140, height: 72);
          },
        );
        Widget surface(VisualQualityTier tier) => MaterialApp(
          home: Center(
            child: glass
                ? WowGlassSurface(tier: tier, child: child)
                : WowAmbientBackdrop(
                    colorA: Colors.blue,
                    colorB: Colors.white,
                    colorC: Colors.orange,
                    tier: tier,
                    child: child,
                  ),
          ),
        );
        await tester.pumpWidget(surface(VisualQualityTier.tier1Balanced));
        final first = tester.element(find.byKey(marker));
        final rect = tester.getRect(find.byKey(marker));
        final program = await WowShaderRegistry.load(
          glass
              ? WowShaderRegistry.glassSurfaceAsset
              : WowShaderRegistry.ambientGlowAsset,
        );
        expect(program, isNotNull, reason: 'Exercise the real compiled shader');
        await tester.pumpAndSettle();
        expect(mounts, hasLength(1), reason: 'cold shader completion');
        for (final tier in [
          VisualQualityTier.tier2High,
          VisualQualityTier.tier0Lite,
          VisualQualityTier.tier1Balanced,
        ]) {
          await tester.pumpWidget(surface(tier));
          await tester.pumpAndSettle();
          expect(
            tester.element(find.byKey(marker)),
            same(first),
            reason: tier.name,
          );
          expect(tester.getRect(find.byKey(marker)), rect);
          expect(mounts, hasLength(1));
          final layer = find.byType(
            glass ? WowGlassSurface : WowAmbientBackdrop,
          );
          final paint = tester.widget<CustomPaint>(
            find.descendant(of: layer, matching: find.byType(CustomPaint)),
          );
          final lite = tier == VisualQualityTier.tier0Lite;
          expect(paint.painter, lite ? isNull : isNotNull);
          if (glass) {
            final clip = tester.widget<ClipRRect>(
              find.descendant(of: layer, matching: find.byType(ClipRRect)),
            );
            expect(clip.clipBehavior, lite ? Clip.none : Clip.antiAlias);
          }
        }
      },
    );
  }
}
