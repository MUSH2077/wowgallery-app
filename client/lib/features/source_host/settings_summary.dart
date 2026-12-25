import 'package:flutter/material.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_containers.dart';

class SettingsHelpAction extends StatelessWidget {
  const SettingsHelpAction(this.paragraphs, {super.key});
  final List<String> paragraphs;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: ht('hSettingsHelp'),
    icon: const Icon(Icons.help_outline),
    onPressed: () => showWowFormSheet<void>(
      context: context,
      builder: (context) => WowFormSheet(
        title: ht('hSettingsHelp'),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            WowDesignTokens.space20,
            WowDesignTokens.space8,
            WowDesignTokens.space20,
            WowDesignTokens.space20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < paragraphs.length; i++) ...[
                if (i > 0) const SizedBox(height: WowDesignTokens.space12),
                Text(
                  paragraphs[i],
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: WowDesignTokens.of(context).text,
                    height: 1.5,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

typedef SettingsMetric = ({String label, String value, VoidCallback? onTap});

class SettingsMetricItem {
  const SettingsMetricItem({
    required this.label,
    required this.value,
    this.subtitle,
    this.accent,
    this.onTap,
  });
  final String label;
  final String value;
  final String? subtitle;
  final Color? accent;
  final VoidCallback? onTap;
}

/// Wrap instead of a fixed-height grid so large text never clips a metric.
class SettingsMetrics extends StatelessWidget {
  const SettingsMetrics(this.values, {this.items, super.key});
  final List<SettingsMetric> values;
  final List<SettingsMetricItem>? items;

  factory SettingsMetrics.rich(List<SettingsMetricItem> items, {Key? key}) =>
      SettingsMetrics(const [], items: items, key: key);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final resolved =
          items ??
          [
            for (final metric in values)
              SettingsMetricItem(
                label: metric.label,
                value: metric.value,
                onTap: metric.onTap,
              ),
          ];
      final single =
          constraints.maxWidth < 360 &&
          MediaQuery.textScalerOf(context).scale(16) > 20;
      final theme = Theme.of(context);
      final tokens = WowDesignTokens.of(context);
      Widget buildCard(SettingsMetricItem metric) => Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
          side: BorderSide(
            color: metric.accent != null
                ? metric.accent!.withValues(alpha: 0.35)
                : tokens.border.withValues(alpha: 0.5),
            width: 0.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: metric.onTap,
          child: Padding(
            padding: const EdgeInsets.all(WowDesignTokens.space16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                Text(
                  metric.value,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: metric.accent ?? tokens.text,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: WowDesignTokens.space4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        metric.label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ),
                    if (metric.onTap != null)
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: tokens.muted,
                      ),
                  ],
                ),
                if (metric.subtitle != null &&
                    metric.subtitle!.trim().isNotEmpty) ...[
                  const SizedBox(height: WowDesignTokens.space2),
                  Text(
                    metric.subtitle!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );

      if (single) {
        return Padding(
          padding: const EdgeInsets.only(bottom: WowDesignTokens.space16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < resolved.length; i++) ...[
                if (i > 0) const SizedBox(height: WowDesignTokens.space8),
                buildCard(resolved[i]),
              ],
            ],
          ),
        );
      }

      return Padding(
        padding: const EdgeInsets.only(bottom: WowDesignTokens.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < resolved.length; i += 2) ...[
              if (i > 0) const SizedBox(height: WowDesignTokens.space8),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: buildCard(resolved[i])),
                    const SizedBox(width: WowDesignTokens.space8),
                    Expanded(
                      child: i + 1 < resolved.length
                          ? buildCard(resolved[i + 1])
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class SettingsValueRow extends StatelessWidget {
  const SettingsValueRow(
    this.label,
    this.value, {
    this.onTap,
    this.leading,
    this.subtitle,
    this.valueColor,
    super.key,
  });
  final String label, value;
  final VoidCallback? onTap;
  final Widget? leading;
  final String? subtitle;
  final Color? valueColor;
  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(16) > 20;
    final tokens = WowDesignTokens.of(context);
    final valueStyle = Theme.of(context).textTheme.titleSmall?.copyWith(
      color: valueColor ?? tokens.text,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return ListTile(
      leading: leading,
      title: Text(label),
      subtitle: large
          ? Text(
              subtitle == null ? value : '$value · $subtitle',
              style: valueStyle,
            )
          : subtitle == null
          ? null
          : Text(subtitle!),
      trailing: large
          ? onTap == null
                ? null
                : Icon(Icons.chevron_right_rounded, color: tokens.muted)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(value, style: valueStyle),
                if (onTap != null) ...[
                  const SizedBox(width: WowDesignTokens.space4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: tokens.muted,
                  ),
                ],
              ],
            ),
      onTap: onTap,
    );
  }
}
