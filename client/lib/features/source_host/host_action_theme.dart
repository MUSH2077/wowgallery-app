import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/widgets/host_action_theme.dart';
import 'source_branding.dart';

export '../../shared/widgets/host_action_theme.dart';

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
