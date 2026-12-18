import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme.dart';
import '../../features/source_host/source_branding.dart';

enum HostActionTone { host, star }

class HostTheme extends InheritedWidget {
  const HostTheme({required this.data, required super.child, super.key});
  final ThemeData data;
  static ThemeData of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HostTheme>()?.data ??
      (Theme.of(context).brightness == Brightness.dark
          ? buildDarkTheme()
          : buildLightTheme());
  @override
  bool updateShouldNotify(HostTheme oldWidget) => oldWidget.data != data;
}

/// Resolves the host-owned accent color for local actions (L3 dual color
/// temperature: remote actions follow plugin brand, local actions follow host
/// theme or warm amber for star).
Color hostActionAccentColor(
  ThemeData hostTheme, {
  HostActionTone tone = HostActionTone.host,
}) => switch (tone) {
  HostActionTone.host => hostTheme.colorScheme.primary,
  HostActionTone.star =>
    hostTheme.brightness == Brightness.dark
        ? const Color(0xFFF59E0B)
        : const Color(0xFFD97706),
};

class HostActionTheme extends ConsumerWidget {
  const HostActionTheme({
    required this.child,
    this.instanceId,
    this.mark = false,
    this.selected = false,
    this.tone = HostActionTone.host,
    this.borderRadius = 14,
    super.key,
  });
  final Widget child;
  final String? instanceId;
  final bool mark;
  final bool selected;
  final HostActionTone tone;
  final double borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = HostTheme.of(context);
    final brand = instanceId == null
        ? null
        : ref.watch(sourceBrandingProvider(instanceId!)).asData?.value;
    final source = applySourceBranding(base, brand);
    if (!mark) return Theme(data: source, child: child);

    final isDark = base.brightness == Brightness.dark;
    final accent = hostActionAccentColor(base, tone: tone);
    final color = selected
        ? accent
        : Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.16 : 0.09),
            base.colorScheme.surfaceContainerHighest,
          );
    final borderColor = selected
        ? accent
        : accent.withValues(alpha: isDark ? 0.42 : 0.30);
    final foreground = sourceContrast(
      color,
      preferred: selected ? base.colorScheme.onPrimary : accent,
    );
    final radius = BorderRadius.circular(borderRadius);
    final shape = RoundedRectangleBorder(borderRadius: radius);

    final theme = base.copyWith(
      colorScheme: base.colorScheme.copyWith(
        primary: color,
        onPrimary: foreground,
        primaryContainer: color,
        onPrimaryContainer: foreground,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: color,
          foregroundColor: foreground,
          disabledBackgroundColor: color,
          disabledForegroundColor: foreground,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: shape,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: foreground,
          disabledForegroundColor: foreground,
          minimumSize: const Size(48, 48),
          shape: shape,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          backgroundColor: color,
          foregroundColor: foreground,
          disabledBackgroundColor: color,
          disabledForegroundColor: foreground,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: shape,
        ),
      ),
    );

    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final content = AnimatedContainer(
      duration: disableAnim ? Duration.zero : const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(color: color, borderRadius: radius),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: borderColor, width: 1),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: IconTheme.merge(
          data: IconThemeData(color: foreground),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: foreground),
            child: child,
          ),
        ),
      ),
    );
    return Theme(data: theme, child: content);
  }
}

/// L1+L3 container tray for grouping host-local actions visually apart from
/// remote plugin actions without harsh single-button stripes.
class HostLocalActionTray extends StatelessWidget {
  const HostLocalActionTray({
    required this.child,
    this.label,
    this.padding = const EdgeInsets.all(8),
    super.key,
  });

  final Widget child;
  final String? label;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final hostTheme = HostTheme.of(context);
    final isDark = hostTheme.brightness == Brightness.dark;
    final accent = hostTheme.colorScheme.primary;
    final surface = hostTheme.colorScheme.surfaceContainerLow;
    final border = accent.withValues(alpha: isDark ? 0.24 : 0.16);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border, width: 1),
      ),
      child: Padding(
        padding: padding,
        child: label == null
            ? child
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 2, bottom: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.smartphone_rounded,
                          size: 13,
                          color: accent.withValues(alpha: 0.85),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          label!,
                          style: hostTheme.textTheme.labelSmall?.copyWith(
                            color: accent.withValues(alpha: 0.9),
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  child,
                ],
              ),
      ),
    );
  }
}

class HostActionIcon extends StatelessWidget {
  const HostActionIcon(
    this.instanceId,
    this.icon, {
    this.selected = false,
    this.busy = false,
    this.tone,
    super.key,
  });
  final String? instanceId;
  final IconData icon;
  final bool selected, busy;
  final HostActionTone? tone;

  HostActionTone get _effectiveTone =>
      tone ??
      (icon == Icons.star ||
              icon == Icons.star_outline ||
              icon == Icons.star_rounded
          ? HostActionTone.star
          : HostActionTone.host);

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 32,
    child: HostActionTheme(
      instanceId: instanceId,
      mark: true,
      selected: selected,
      tone: _effectiveTone,
      borderRadius: 10,
      child: Center(
        child: busy ? const HostActionProgress() : Icon(icon, size: 19),
      ),
    ),
  );
}

class HostActionProgress extends StatelessWidget {
  const HostActionProgress({this.color, super.key});
  final Color? color;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 20,
    height: 20,
    child: CircularProgressIndicator(
      strokeWidth: 2,
      color: color ?? Theme.of(context).colorScheme.onPrimary,
    ),
  );
}
