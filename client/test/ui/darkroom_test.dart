import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/core/design_tokens.dart';

void main() {
  test(
    'darkroom palette preserves neutral canvas and uses dark ink on lime',
    () {
      for (final deep in [true, false]) {
        final theme = buildDarkroomTheme(deep: deep);
        final colors = theme.extension<WowDesignTokens>()!;
        expect(theme.brightness, deep ? Brightness.dark : Brightness.light);
        expect(colors.canvas, Color(deep ? 0xff3c3e43 : 0xff7c7e82));
        expect(colors.surface, Color(deep ? 0xff2c2e33 : 0xff6f7175));
        expect(colors.accent, darkroomAccent);
        expect(theme.colorScheme.onPrimary, darkroomInk);
      }
      final dark = buildDarkTheme(accent: const Color(0xff101010)).colorScheme;
      expect(
        (dark.primary.computeLuminance() + .05) /
            (dark.surface.computeLuminance() + .05),
        greaterThanOrEqualTo(4.5),
      );
    },
  );
}
