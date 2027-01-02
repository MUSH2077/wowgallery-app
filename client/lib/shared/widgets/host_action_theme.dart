import 'package:flutter/material.dart';
import '../../core/theme.dart';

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
