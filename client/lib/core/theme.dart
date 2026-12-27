import 'package:flutter/material.dart';

import 'design_tokens.dart';

const wowAccent = Color(0xFF2563EB);

ThemeData buildLightTheme({Color accent = wowAccent}) {
  final scheme = ColorScheme.fromSeed(seedColor: accent).copyWith(
    primary: accent,
    onPrimary: _accentInk(accent),
    surface: const Color(0xFFFFFFFF),
    onSurface: const Color(0xFF111827),
    outline: const Color(0x2E0F172A),
    outlineVariant: const Color(0x1F0F172A),
    error: const Color(0xFFDC2626),
  );
  return _theme(
    scheme,
    canvas: const Color(0xFFF7F8FA),
    surface: const Color(0xFFFFFFFF),
    raised: const Color(0xFFFFFFFF),
    subtle: const Color(0xFFEFF1F5),
    muted: const Color(0xFF6B7280),
    success: const Color(0xFF16A34A),
    warning: const Color(0xFFD97706),
    glassFill: const Color(0xD8FFFFFF),
    glassBorder: const Color(0x260F172A),
  );
}

/// Warm archival paper light theme with high text contrast (T-11).
ThemeData buildPaperTheme({Color accent = const Color(0xFF9A3412)}) {
  final scheme = ColorScheme.fromSeed(seedColor: accent).copyWith(
    primary: accent,
    onPrimary: _accentInk(accent),
    surface: const Color(0xFFFBF8F1),
    onSurface: const Color(0xFF1F1B16),
    outline: const Color(0x333F3223),
    outlineVariant: const Color(0x1F3F3223),
    error: const Color(0xFFB91C1C),
  );
  return _theme(
    scheme,
    canvas: const Color(0xFFF4EFE4),
    surface: const Color(0xFFFBF8F1),
    raised: const Color(0xFFFFFDF8),
    subtle: const Color(0xFFECE5D5),
    muted: const Color(0xFF6B5E4E),
    success: const Color(0xFF15803D),
    warning: const Color(0xFFB45309),
    glassFill: const Color(0xDDFBF8F1),
    glassBorder: const Color(0x2E3F3223),
  );
}

const darkroomAccent = Color(0xffc8ff00);
const darkroomInk = Color(0xff111111);

Color _accentInk(Color accent) =>
    accent.computeLuminance() >= .20 ? darkroomInk : Colors.white;

/// Preserve hue when lifting a custom accent for dark surfaces.
Color _onDark(Color accent, Color surface) {
  final target = (surface.computeLuminance() + .05) * 4.5 - .05;
  for (var i = 0; i <= 20; i++) {
    final lifted = Color.lerp(accent, Colors.white, i / 20)!;
    if (lifted.computeLuminance() >= target) return lifted;
  }
  return Colors.white;
}

ThemeData buildDarkroomTheme({
  bool deep = false,
  Color accent = darkroomAccent,
}) {
  final canvas = deep ? const Color(0xff3c3e43) : const Color(0xff7c7e82);
  final surface = deep ? const Color(0xff2c2e33) : const Color(0xff6f7175);
  final ink = deep ? const Color(0xfff4f4f5) : darkroomInk;
  final primary = deep ? _onDark(accent, canvas) : accent;
  final raised = deep ? const Color(0xff393b41) : const Color(0xff929498);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: deep ? Brightness.dark : Brightness.light,
      ).copyWith(
        surface: surface,
        onSurface: ink,
        onSurfaceVariant: ink,
        primary: primary,
        onPrimary: _accentInk(primary),
        outline: ink.withValues(alpha: .36),
        outlineVariant: ink.withValues(alpha: .07),
        surfaceContainerLowest: surface,
        surfaceContainerLow: raised,
        surfaceContainer: raised,
        surfaceContainerHigh: raised,
        surfaceContainerHighest: raised,
      );
  return _theme(
    scheme,
    canvas: canvas,
    surface: surface,
    raised: raised,
    subtle: deep ? const Color(0xff34363b) : const Color(0xff898b8e),
    muted: deep ? const Color(0xffd2d3d6) : darkroomInk,
    success: deep ? const Color(0xff86efac) : const Color(0xff072912),
    warning: deep ? const Color(0xffffcf79) : const Color(0xff281b04),
    glassFill: raised.withValues(alpha: .94),
    glassBorder: scheme.outlineVariant,
  );
}

ThemeData buildDarkTheme({bool amoled = false, Color accent = wowAccent}) {
  final canvas = amoled ? Colors.black : const Color(0xFF0B0D10);
  final surface = amoled ? const Color(0xFF0E0E10) : const Color(0xFF14171C);
  final primary = accent == wowAccent
      ? const Color(0xff93c5fd)
      : _onDark(accent, surface);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
      ).copyWith(
        primary: primary,
        onPrimary: _accentInk(primary),
        surface: surface,
        onSurface: const Color(0xFFF3F4F6),
        outline: const Color(0x33FFFFFF),
        outlineVariant: const Color(0x1FFFFFFF),
        error: const Color(0xFFF87171),
      );
  return _theme(
    scheme,
    canvas: canvas,
    surface: surface,
    raised: amoled ? const Color(0xFF18181B) : const Color(0xFF1C2028),
    subtle: amoled ? const Color(0xFF18181B) : const Color(0xFF242933),
    muted: const Color(0xFF9CA3AF),
    success: const Color(0xFF4ADE80),
    warning: const Color(0xFFFBBF24),
    glassFill: amoled ? const Color(0xD90E0E10) : const Color(0xCC161A21),
    glassBorder: const Color(0x24FFFFFF),
  );
}

ThemeData _theme(
  ColorScheme scheme, {
  required Color canvas,
  required Color surface,
  required Color raised,
  required Color subtle,
  required Color muted,
  required Color success,
  required Color warning,
  required Color glassFill,
  required Color glassBorder,
}) {
  const controlRadius = BorderRadius.all(
    Radius.circular(WowDesignTokens.controlRadius),
  );
  const cardRadius = BorderRadius.all(
    Radius.circular(WowDesignTokens.cardRadius),
  );
  const pillRadius = BorderRadius.all(
    Radius.circular(WowDesignTokens.pillRadius),
  );
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: canvas,
    canvasColor: canvas,
    cardColor: surface,
    appBarTheme: AppBarTheme(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: canvas,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: cardRadius,
        side: BorderSide(color: scheme.outlineVariant, width: 0.5),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: subtle,
      border: OutlineInputBorder(
        borderRadius: controlRadius,
        borderSide: BorderSide(color: scheme.outlineVariant, width: 0.5),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: controlRadius,
        borderSide: BorderSide(color: scheme.outlineVariant, width: 0.5),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 0.5,
    ),
    chipTheme: ChipThemeData(
      side: BorderSide(color: scheme.outlineVariant, width: 0.5),
      shape: const RoundedRectangleBorder(borderRadius: pillRadius),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      indicatorShape: const RoundedRectangleBorder(borderRadius: pillRadius),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: raised,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(WowDesignTokens.sheetRadius),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: raised,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(
          Radius.circular(WowDesignTokens.dialogRadius),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 6,
      backgroundColor: const Color(0xE8171B22),
      contentTextStyle: const TextStyle(
        color: Color(0xFFF3F4F6),
        fontSize: 13,
        height: 1.35,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: const Color(0xFF93C5FD),
      shape: RoundedRectangleBorder(
        borderRadius: cardRadius,
        side: const BorderSide(color: Color(0x2EFFFFFF), width: 0.5),
      ),
      insetPadding: const EdgeInsets.symmetric(
        horizontal: WowDesignTokens.space16,
        vertical: WowDesignTokens.space12,
      ),
    ),
  );
  final textTheme = base.textTheme.copyWith(
    bodySmall: base.textTheme.bodySmall?.copyWith(fontSize: 13, height: 1.4),
    labelMedium: base.textTheme.labelMedium?.copyWith(
      fontSize: 12,
      height: 1.4,
    ),
    titleSmall: base.textTheme.titleSmall?.copyWith(fontSize: 14, height: 1.4),
    headlineMedium: base.textTheme.headlineMedium?.copyWith(
      fontSize: 28,
      height: 34 / 28,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
    ),
    titleLarge: base.textTheme.titleLarge?.copyWith(
      fontSize: 21,
      height: 27 / 21,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
    ),
    titleMedium: base.textTheme.titleMedium?.copyWith(
      fontSize: 16,
      height: 22 / 16,
      fontWeight: FontWeight.w600,
    ),
    bodyMedium: base.textTheme.bodyMedium?.copyWith(
      fontSize: 15,
      height: 22 / 15,
    ),
    labelSmall: base.textTheme.labelSmall?.copyWith(
      fontSize: 12,
      height: 16 / 12,
      fontWeight: FontWeight.w500,
    ),
  );
  return base.copyWith(
    textTheme: textTheme,
    extensions: [
      WowDesignTokens(
        canvas: canvas,
        surface: surface,
        raised: raised,
        subtle: subtle,
        border: scheme.outlineVariant,
        text: scheme.onSurface,
        muted: muted,
        accent: scheme.primary,
        success: success,
        warning: warning,
        danger: scheme.error,
        glassFill: glassFill,
        glassBorder: glassBorder,
      ),
    ],
  );
}
