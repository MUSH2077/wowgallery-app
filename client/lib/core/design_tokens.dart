import 'package:flutter/material.dart';

@immutable
class WowDesignTokens extends ThemeExtension<WowDesignTokens> {
  const WowDesignTokens({
    required this.canvas,
    required this.surface,
    required this.raised,
    required this.subtle,
    required this.border,
    required this.text,
    required this.muted,
    required this.accent,
    required this.success,
    required this.warning,
    required this.danger,
    Color? glassFill,
    Color? glassBorder,
    Color? scrim,
  }) : glassFill = glassFill ?? raised,
       glassBorder = glassBorder ?? border,
       scrim = scrim ?? const Color(0x99000000);

  static const double space2 = 2;
  static const double space4 = 4;
  static const double space8 = 8;
  static const double space12 = 12;
  static const double space16 = 16;
  static const double space20 = 20;
  static const double space24 = 24;
  static const double space32 = 32;
  static const double tileRadius = 2;
  static const double controlRadius = 12;
  static const double cardRadius = 16;
  static const double dialogRadius = 20;
  static const double sheetRadius = 24;
  static const double pillRadius = 999;
  static const double glassBlur = 18;
  static const double compactBreakpoint = 600;
  static const double expandedBreakpoint = 840;
  static const Duration fastMotion = Duration(milliseconds: 140);
  static const Duration standardMotion = Duration(milliseconds: 260);
  static const Duration standardReverseMotion = Duration(milliseconds: 240);
  static const Duration badgeMotion = Duration(milliseconds: 120);
  static const Duration sharedElementMotion = Duration(milliseconds: 380);
  static const Duration layoutMotion = Duration(milliseconds: 420);
  static const Duration layoutStagger = Duration(milliseconds: 18);
  static const Duration imageMotion = Duration(milliseconds: 300);
  static const Duration revealMotion = Duration(milliseconds: 460);
  static const Duration chargeHold = Duration(milliseconds: 1050);
  static const Duration downloadPulse = Duration(milliseconds: 520);
  static const Duration downloadCelebration = Duration(milliseconds: 680);
  static const Curve outQuintEnter = Cubic(0.23, 1, 0.32, 1);
  static const Curve outQuadExit = Cubic(0.25, 0.46, 0.45, 0.94);
  static const Curve emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);
  static const Curve flightFade = Interval(.55, 1, curve: Curves.easeOut);
  static const Curve standardEasing = Cubic(0.2, 0.0, 0.0, 1.0);
  // Symmetric bidirectional route motion curves (forward & return matched).
  static const Curve symmetricEnterCurve = outQuintEnter;
  static const Curve symmetricExitCurve = outQuadExit;
  // Interruptible 2D spring presets (T-13, zero 3D transforms).
  static const SpringDescription fastSpring = SpringDescription(
    mass: 1.0,
    stiffness: 520.0,
    damping: 36.0,
  );
  static const SpringDescription standardSpring = SpringDescription(
    mass: 1.0,
    stiffness: 340.0,
    damping: 30.0,
  );
  static const SpringDescription gentleSpring = SpringDescription(
    mass: 1.0,
    stiffness: 220.0,
    damping: 26.0,
  );

  final Color canvas;
  final Color surface;
  final Color raised;
  final Color subtle;
  final Color border;
  final Color text;
  final Color muted;
  final Color accent;
  final Color success;
  final Color warning;
  final Color danger;
  final Color glassFill;
  final Color glassBorder;
  final Color scrim;

  static WowDesignTokens of(BuildContext context) {
    final theme = Theme.of(context);
    final configured = theme.extension<WowDesignTokens>();
    if (configured != null) return configured;
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return WowDesignTokens(
      canvas: theme.scaffoldBackgroundColor,
      surface: scheme.surface,
      raised: scheme.surfaceContainerHigh,
      subtle: scheme.surfaceContainer,
      border: scheme.outlineVariant,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
      accent: scheme.primary,
      success: dark ? const Color(0xFF4ADE80) : const Color(0xFF16A34A),
      warning: dark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
      danger: scheme.error,
      glassFill: dark ? const Color(0xCC161A21) : const Color(0xD8FFFFFF),
      glassBorder: dark ? const Color(0x24FFFFFF) : const Color(0x260F172A),
      scrim: const Color(0x99000000),
    );
  }

  @override
  WowDesignTokens copyWith({
    Color? canvas,
    Color? surface,
    Color? raised,
    Color? subtle,
    Color? border,
    Color? text,
    Color? muted,
    Color? accent,
    Color? success,
    Color? warning,
    Color? danger,
    Color? glassFill,
    Color? glassBorder,
    Color? scrim,
  }) {
    return WowDesignTokens(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      raised: raised ?? this.raised,
      subtle: subtle ?? this.subtle,
      border: border ?? this.border,
      text: text ?? this.text,
      muted: muted ?? this.muted,
      accent: accent ?? this.accent,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      glassFill: glassFill ?? this.glassFill,
      glassBorder: glassBorder ?? this.glassBorder,
      scrim: scrim ?? this.scrim,
    );
  }

  @override
  WowDesignTokens lerp(covariant WowDesignTokens? other, double t) {
    if (other == null) return this;
    return WowDesignTokens(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      raised: Color.lerp(raised, other.raised, t)!,
      subtle: Color.lerp(subtle, other.subtle, t)!,
      border: Color.lerp(border, other.border, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
    );
  }
}

/// Adds the ambient bottom [MediaQuery] padding (system gesture bar plus any
/// floating primary navigation bar clearance) to [base] so scrollable lists
/// with explicit padding never leave their last items obscured.
EdgeInsets wowScrollPadding(
  BuildContext context, [
  EdgeInsets base = EdgeInsets.zero,
]) => base.copyWith(bottom: base.bottom + MediaQuery.paddingOf(context).bottom);
