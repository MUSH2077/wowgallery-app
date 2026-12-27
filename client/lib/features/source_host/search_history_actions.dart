import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/host_search_store.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_toast.dart';
import 'source_widgets.dart';

Future<void> confirmClearSearchHistory(
  BuildContext context,
  HostSearchStore store,
) async {
  final terms = store.history.toSet();
  if (terms.isEmpty) return;
  final confirmed = await showWowConfirmDialog(
    context: context,
    title: ht('hClearSearchHistory384'),
    confirmLabel: ht('hClearSearchHistory384'),
    destructive: true,
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await store.deleteConfirmed(terms);
    if (context.mounted) {
      showWowToast(context, ht('hCompleted589'), tone: WowToastTone.success);
    }
  } catch (error) {
    if (context.mounted) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  }
}

class ClearSearchHistoryTile extends StatelessWidget {
  const ClearSearchHistoryTile({
    required this.store,
    required this.title,
    super.key,
  });
  final HostSearchStore store;
  final String title;
  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final count = store.history.length;
    final color = count == 0 ? tokens.muted : tokens.danger;
    return ListTile(
      leading: Icon(Icons.delete_sweep_outlined, color: color),
      title: Text(title, style: TextStyle(color: color)),
      trailing: count == 0
          ? null
          : WowStatusBadge(label: '$count', color: tokens.muted),
      enabled: count != 0,
      onTap: count == 0
          ? null
          : () => confirmClearSearchHistory(context, store),
    );
  }
}
