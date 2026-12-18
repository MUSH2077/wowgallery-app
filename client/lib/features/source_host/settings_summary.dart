import 'package:flutter/material.dart';
import '../../core/host_strings.dart';

class SettingsHelpAction extends StatelessWidget {
  const SettingsHelpAction(this.paragraphs, {super.key});
  final List<String> paragraphs;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: ht('hSettingsHelp'),
    icon: const Icon(Icons.help_outline),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(ht('hSettingsHelp')),
        content: Text(paragraphs.join('\n\n')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(ht('hClose222')),
          ),
        ],
      ),
    ),
  );
}

typedef SettingsMetric = ({String label, String value, VoidCallback? onTap});

/// Wrap instead of a fixed-height grid so large text never clips a metric.
class SettingsMetrics extends StatelessWidget {
  const SettingsMetrics(this.values, {super.key});
  final List<SettingsMetric> values;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final single =
          constraints.maxWidth < 360 &&
          MediaQuery.textScalerOf(context).scale(16) > 20;
      final width = single
          ? constraints.maxWidth
          : (constraints.maxWidth - 8) / 2;
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final metric in values)
              SizedBox(
                width: width,
                child: Material(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: metric.onTap,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            metric.value,
                            style: theme.textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(child: Text(metric.label)),
                              if (metric.onTap != null)
                                const Icon(Icons.chevron_right, size: 20),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class SettingsValueRow extends StatelessWidget {
  const SettingsValueRow(this.label, this.value, {this.onTap, super.key});
  final String label, value;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(16) > 20;
    return ListTile(
      title: Text(label),
      subtitle: large ? Text(value) : null,
      trailing: large
          ? onTap == null
                ? null
                : const Icon(Icons.chevron_right)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(value, style: Theme.of(context).textTheme.titleMedium),
                if (onTap != null) const Icon(Icons.chevron_right),
              ],
            ),
      onTap: onTap,
    );
  }
}
