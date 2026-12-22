import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/group_tree.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../shared/widgets/wow_containers.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

/// Special selection sentinel representing items not assigned to any group.
const String kUncategorizedGroupSentinel = '';

Future<void> _runGroupAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error) {
    if (context.mounted) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  }
}

/// Prompt dialog for creating or renaming a group (with optional parent subtitle).
Future<String?> showGroupNameDialog(
  BuildContext context, {
  required String title,
  String? initialName,
  String? parentPath,
}) => showDialog<String>(
  context: context,
  builder: (_) => _GroupNameDialog(
    title: title,
    initialName: initialName,
    parentPath: parentPath,
  ),
);

class _GroupNameDialog extends StatefulWidget {
  const _GroupNameDialog({
    required this.title,
    this.initialName,
    this.parentPath,
  });

  final String title;
  final String? initialName;
  final String? parentPath;

  @override
  State<_GroupNameDialog> createState() => _GroupNameDialogState();
}

class _GroupNameDialogState extends State<_GroupNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.parentPath != null && widget.parentPath!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '所属分组：${widget.parentPath}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          TextField(
            controller: _controller,
            autofocus: true,
            maxLength: 64,
            decoration: InputDecoration(labelText: ht('hCategoryName201')),
            onSubmitted: (value) => Navigator.pop(context, value),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(ht('hCancel393')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(ht('hSave44')),
        ),
      ],
    );
  }
}

/// Compact interactive nested-group breadcrumb + child-group chips bar shared
/// by both the Work Library and the Creator Library.
///
/// - `activeGroupId == null` -> All items; displays root groups.
/// - `activeGroupId == ''` -> Uncategorized items.
/// - `activeGroupId == '<id>'` -> Items in `<id>` and all its nested sub-groups;
///   displays breadcrumb ancestors + direct sub-groups so users can drill down
///   or add a child sub-group at any depth.
class GroupBreadcrumbBar extends StatelessWidget {
  const GroupBreadcrumbBar({
    required this.tree,
    required this.activeGroupId,
    required this.onSelect,
    required this.onCreateGroup,
    this.onGroupLongPress,
    this.showStarred = true,
    this.showUncategorized = true,
    this.defaultGroupId,
    this.allLabel,
    this.starredLabel,
    this.uncategorizedLabel,
    this.activeCount,
    super.key,
  });

  final GroupTree tree;
  final String? activeGroupId;
  final ValueChanged<String?> onSelect;
  final Future<void> Function(String? parentId) onCreateGroup;
  final ValueChanged<String>? onGroupLongPress;
  final bool showStarred;
  final bool showUncategorized;
  final String? defaultGroupId;
  final String? allLabel;
  final String? starredLabel;
  final String? uncategorizedLabel;

  /// Optional count for the selected group only, including All and nested paths.
  final Widget? activeCount;

  Widget _label(String text, bool selected) {
    if (!selected || activeCount == null) return Text(text);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [Text(text), const SizedBox(width: 6), activeCount!],
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final effectiveAll = allLabel ?? (isZh ? '全部' : 'All');
    final effectiveStarred =
        starredLabel ?? (isZh ? kStarredGroupName : 'Starred');
    final effectiveUncat = uncategorizedLabel ?? ht('hUncategorized514');
    final isStarredSelected =
        activeGroupId != null && isStarredGroupId(activeGroupId!);
    final isValidGroup =
        activeGroupId != null &&
        activeGroupId!.isNotEmpty &&
        !isStarredSelected &&
        tree.names.containsKey(activeGroupId);
    final ancestors = isValidGroup
        ? tree.ancestorsOf(activeGroupId!)
        : const <String>[];
    final childParent = isValidGroup ? activeGroupId : null;
    final rawChildren = tree.childrenOf(childParent);
    // Keep normal groups first and place the red Recycle Bin cleanly at the end.
    final children = [
      ...rawChildren.where((id) => !isRecycleBinGroupId(id)),
      ...rawChildren.where(isRecycleBinGroupId),
    ];
    final scheme = Theme.of(context).colorScheme;
    final tokens = WowDesignTokens.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (ancestors.isNotEmpty) ...[
              ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.home_outlined, size: 16),
                label: Text(effectiveAll),
                onPressed: () => onSelect(null),
              ),
              for (var i = 0; i < ancestors.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                _BreadcrumbAncestorChip(
                  label: tree.names[ancestors[i]] ?? ancestors[i],
                  selected: i == ancestors.length - 1,
                  count: i == ancestors.length - 1 ? activeCount : null,
                  isRecycleBin: tree.isInRecycleBinSubtree(ancestors[i]),
                  isDefaultGroup:
                      defaultGroupId != null && ancestors[i] == defaultGroupId,
                  onTap: () => onSelect(ancestors[i]),
                  onLongPress: onGroupLongPress == null
                      ? null
                      : () => onGroupLongPress!(ancestors[i]),
                ),
              ],
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: SizedBox(
                  height: 20,
                  child: VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: tokens.border,
                  ),
                ),
              ),
            ] else ...[
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: _label(effectiveAll, activeGroupId == null),
                selected: activeGroupId == null,
                onSelected: (_) => onSelect(null),
              ),
              if (showStarred) ...[
                const SizedBox(width: 6),
                _StarredGroupChip(
                  key: const Key('group_bar_starred_chip'),
                  label: effectiveStarred,
                  selected: isStarredSelected,
                  count: isStarredSelected ? activeCount : null,
                  onTap: () =>
                      onSelect(isStarredSelected ? null : kStarredGroupId),
                ),
              ],
              if (showUncategorized && tree.isNotEmpty) ...[
                const SizedBox(width: 6),
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  label: _label(
                    effectiveUncat,
                    activeGroupId == kUncategorizedGroupSentinel,
                  ),
                  selected: activeGroupId == kUncategorizedGroupSentinel,
                  onSelected: (_) => onSelect(
                    activeGroupId == kUncategorizedGroupSentinel
                        ? null
                        : kUncategorizedGroupSentinel,
                  ),
                ),
              ],
            ],
            for (var i = 0; i < children.length; i++) ...[
              if (ancestors.isEmpty || i > 0) const SizedBox(width: 6),
              _GroupChip(
                key: isRecycleBinGroupId(children[i])
                    ? const Key('group_bar_recycle_bin_chip')
                    : null,
                label: tree.names[children[i]] ?? children[i],
                // Do not mix inactive subgroup counts with the selected creator total.
                childCount: activeCount == null
                    ? tree.childrenOf(children[i]).length
                    : 0,
                selected: activeGroupId == children[i],
                isRecycleBin: tree.isInRecycleBinSubtree(children[i]),
                isDefaultGroup:
                    defaultGroupId != null && children[i] == defaultGroupId,
                dangerColor: tokens.danger,
                onTap: () => onSelect(children[i]),
                onLongPress: onGroupLongPress == null
                    ? null
                    : () => onGroupLongPress!(children[i]),
              ),
            ],
            if (!isStarredSelected) ...[
              if (ancestors.isEmpty || children.isNotEmpty)
                const SizedBox(width: 6),
              ActionChip(
                key: const Key('group_bar_add_button'),
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.create_new_folder_outlined, size: 16),
                label: Text(
                  isValidGroup
                      ? (isZh ? '子分组' : 'Subgroup')
                      : (isZh ? '新建分组' : 'New group'),
                ),
                onPressed: () => onCreateGroup(childParent),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BreadcrumbAncestorChip extends StatelessWidget {
  const _BreadcrumbAncestorChip({
    required this.count,
    required this.label,
    required this.selected,
    required this.isRecycleBin,
    required this.onTap,
    this.isDefaultGroup = false,
    this.onLongPress,
  });

  final String label;
  final Widget? count;
  final bool selected;
  final bool isRecycleBin;
  final bool isDefaultGroup;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final danger = WowDesignTokens.of(context).danger;
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onLongPress: onLongPress,
      child: ChoiceChip(
        visualDensity: VisualDensity.compact,
        selected: selected,
        showCheckmark: false,
        selectedColor: isRecycleBin ? danger.withValues(alpha: 0.18) : null,
        side: isRecycleBin
            ? BorderSide(
                color: danger.withValues(alpha: selected ? 0.85 : 0.45),
              )
            : null,
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isRecycleBin) ...[
              Icon(Icons.delete_outline_rounded, size: 15, color: danger),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: isRecycleBin
                  ? TextStyle(color: danger, fontWeight: FontWeight.w600)
                  : null,
            ),
            if (count != null) ...[const SizedBox(width: 6), count!],
            if (isDefaultGroup && !isRecycleBin) ...[
              const SizedBox(width: 4),
              Icon(Icons.push_pin_rounded, size: 12, color: scheme.primary),
            ],
          ],
        ),
        onSelected: (_) => onTap(),
      ),
    );
  }
}

class _StarredGroupChip extends StatelessWidget {
  const _StarredGroupChip({
    required this.count,
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final Widget? count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final warning = WowDesignTokens.of(context).warning;
    return ChoiceChip(
      visualDensity: VisualDensity.compact,
      selected: selected,
      showCheckmark: false,
      selectedColor: warning.withValues(alpha: 0.18),
      side: BorderSide(
        color: selected
            ? warning.withValues(alpha: 0.75)
            : Theme.of(context).colorScheme.outlineVariant,
      ),
      onSelected: (_) => onTap(),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            selected ? Icons.star_rounded : Icons.star_outline_rounded,
            size: 15,
            color: warning,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: selected
                ? TextStyle(color: warning, fontWeight: FontWeight.w600)
                : null,
          ),
          if (count != null) ...[const SizedBox(width: 6), count!],
        ],
      ),
    );
  }
}

class _GroupChip extends StatelessWidget {
  const _GroupChip({
    required this.label,
    required this.childCount,
    required this.selected,
    required this.onTap,
    required this.dangerColor,
    this.onLongPress,
    this.isRecycleBin = false,
    this.isDefaultGroup = false,
    super.key,
  });

  final String label;
  final int childCount;
  final bool selected;
  final bool isRecycleBin;
  final bool isDefaultGroup;
  final Color dangerColor;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = isRecycleBin ? dangerColor : scheme.primary;
    return GestureDetector(
      onLongPress: onLongPress,
      child: ChoiceChip(
        visualDensity: VisualDensity.compact,
        selected: selected,
        showCheckmark: !isRecycleBin,
        backgroundColor: isRecycleBin
            ? dangerColor.withValues(alpha: 0.08)
            : null,
        selectedColor: isRecycleBin
            ? dangerColor.withValues(alpha: 0.20)
            : null,
        side: isRecycleBin
            ? BorderSide(
                color: dangerColor.withValues(alpha: selected ? 0.85 : 0.45),
              )
            : null,
        onSelected: (_) => onTap(),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isRecycleBin
                  ? Icons.delete_outline_rounded
                  : childCount > 0
                  ? Icons.folder_outlined
                  : Icons.label_outline,
              size: 15,
              color: isRecycleBin ? dangerColor : null,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: isRecycleBin
                  ? TextStyle(
                      color: dangerColor,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    )
                  : null,
            ),
            if (isDefaultGroup && !isRecycleBin) ...[
              const SizedBox(width: 4),
              Icon(Icons.push_pin_rounded, size: 12, color: scheme.primary),
            ],
            if (childCount > 0) ...[
              const SizedBox(width: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.pillRadius,
                  ),
                ),
                child: Text(
                  '$childCount',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String recycleBinRetentionLabel(int days, {required bool isZh}) => days <= 0
    ? (isZh ? '不自动清理' : 'Auto-purge off')
    : (isZh ? '$days 天后自动清理' : 'Auto-purge after ${days}d');

Future<int?> showRecycleBinRetentionPicker(
  BuildContext context, {
  required int currentDays,
}) {
  final isZh = HostStrings.locale.languageCode == 'zh';
  return showWowActionSheet<int>(
    context: context,
    builder: (sheet) => WowActionSheet(
      title: isZh ? '回收站自动清理周期' : 'Recycle Bin auto-purge',
      sections: [
        WowActionSection(
          children: [
            for (final days in kRecycleBinRetentionOptions)
              ListTile(
                leading: Icon(
                  days == currentDays
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 20,
                ),
                title: Text(
                  days == 0
                      ? (isZh ? '关闭自动清理' : 'Never auto-purge')
                      : (isZh
                            ? '$days 天后自动清理${days == kDefaultRecycleBinRetentionDays ? '（默认）' : ''}'
                            : 'After $days days${days == kDefaultRecycleBinRetentionDays ? ' (default)' : ''}'),
                ),
                onTap: () => Navigator.pop(sheet, days),
              ),
          ],
        ),
      ],
    ),
  );
}

/// Contextual long-press action sheet for a single group chip so users can
/// rename, move, delete, add a subgroup, or set/unset the default group
/// directly without a separate top-level "Manage groups" toolbar button.
Future<void> showGroupChipContextMenu({
  required BuildContext context,
  required GroupTree tree,
  required String groupId,
  required String? defaultGroupId,
  required Future<void> Function(String name, String? parentId) onCreate,
  required Future<void> Function(String id, String name) onRename,
  required Future<void> Function(String id, String? parentId) onMove,
  required Future<void> Function(String id) onDelete,
  required Future<void> Function(String? groupId) onSetDefaultGroup,
  int? retentionDays,
  Future<void> Function(int days)? onSetRetentionDays,
  VoidCallback? onEmptyRecycleBin,
}) async {
  if (!tree.names.containsKey(groupId)) return;
  final isZh = HostStrings.locale.languageCode == 'zh';
  final name = tree.names[groupId] ?? groupId;
  final isRecycleBin = isRecycleBinGroupId(groupId);
  final inRecycleTree = tree.isInRecycleBinSubtree(groupId);
  final isDefault = defaultGroupId != null && groupId == defaultGroupId;
  final hasChildren = tree.childrenOf(groupId).isNotEmpty;
  final tokens = WowDesignTokens.of(context);

  final choice = await showWowActionSheet<String>(
    context: context,
    builder: (sheet) => WowActionSheet(
      title: name,
      sections: [
        WowActionSection(
          children: [
            if (!inRecycleTree)
              ListTile(
                leading: Icon(
                  isDefault ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                ),
                title: Text(
                  isDefault
                      ? (isZh ? '取消默认分组' : 'Unset default group')
                      : (isZh ? '设为默认分组' : 'Set as default group'),
                ),
                onTap: () => Navigator.pop(sheet, 'default'),
              ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: Text(isZh ? '新建子分组' : 'New subgroup'),
              onTap: () => Navigator.pop(sheet, 'subgroup'),
            ),
            if (isRecycleBin && onSetRetentionDays != null)
              ListTile(
                leading: const Icon(Icons.auto_delete_outlined),
                title: Text(isZh ? '自动清理周期' : 'Auto-purge schedule'),
                subtitle: retentionDays == null
                    ? null
                    : Text(recycleBinRetentionLabel(retentionDays, isZh: isZh)),
                onTap: () => Navigator.pop(sheet, 'retention'),
              ),
            if (!isRecycleBin) ...[
              ListTile(
                leading: const Icon(Icons.drive_file_move_outlined),
                title: Text(isZh ? '移动分组' : 'Move group'),
                onTap: () => Navigator.pop(sheet, 'move'),
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(ht('hRename657')),
                onTap: () => Navigator.pop(sheet, 'rename'),
              ),
            ],
          ],
        ),
        if (!isRecycleBin || onEmptyRecycleBin != null)
          WowActionSection(
            destructive: true,
            children: [
              if (isRecycleBin && onEmptyRecycleBin != null)
                ListTile(
                  leading: Icon(
                    Icons.delete_forever_outlined,
                    color: tokens.danger,
                  ),
                  title: Text(
                    isZh ? '清空回收站' : 'Empty Recycle Bin',
                    style: TextStyle(color: tokens.danger),
                  ),
                  onTap: () => Navigator.pop(sheet, 'empty'),
                ),
              if (!isRecycleBin)
                ListTile(
                  leading: Icon(Icons.delete_outline, color: tokens.danger),
                  title: Text(
                    ht('hDeleteCategory422'),
                    style: TextStyle(color: tokens.danger),
                  ),
                  onTap: () => Navigator.pop(sheet, 'delete'),
                ),
            ],
          ),
      ],
    ),
  );
  if (!context.mounted || choice == null) return;
  switch (choice) {
    case 'default':
      await _runGroupAction(
        context,
        () => onSetDefaultGroup(isDefault ? null : groupId),
      );
    case 'subgroup':
      final nextName = await showGroupNameDialog(
        context,
        title: isZh ? '新建子分组' : 'New subgroup',
        parentPath: tree.pathOf(groupId),
      );
      if (nextName != null && context.mounted) {
        await _runGroupAction(context, () => onCreate(nextName, groupId));
      }
    case 'retention':
      if (onSetRetentionDays == null) return;
      final picked = await showRecycleBinRetentionPicker(
        context,
        currentDays: retentionDays ?? kDefaultRecycleBinRetentionDays,
      );
      if (picked != null && context.mounted) {
        await _runGroupAction(context, () => onSetRetentionDays(picked));
      }
    case 'move':
      final target = await _pickMoveParent(context, tree, groupId);
      if (target != null && context.mounted) {
        await _runGroupAction(
          context,
          () => onMove(groupId, target.isEmpty ? null : target),
        );
      }
    case 'rename':
      final nextName = await showGroupNameDialog(
        context,
        title: ht('hRenameCategory658'),
        initialName: name,
      );
      if (nextName != null && context.mounted) {
        await _runGroupAction(context, () => onRename(groupId, nextName));
      }
    case 'delete':
      final confirm = await showWowConfirmDialog(
        context: context,
        title: ht('hDelete421', [name]),
        message: hasChildren
            ? (isZh
                  ? '将保留内容并将其子分组上移一级，仅删除当前分组。'
                  : 'Items are kept and subgroups move up one level.')
            : ht('hKeepLibraryContentAndRemoveOnlyThis54'),
        confirmLabel: ht('hDelete420'),
        destructive: true,
      );
      if (confirm == true && context.mounted) {
        await _runGroupAction(context, () => onDelete(groupId));
      }
    case 'empty':
      onEmptyRecycleBin?.call();
  }
}

/// Red-accented banner shown when browsing inside the Recycle Bin group,
/// showing the auto-purge schedule (default 30 days) and Empty Bin action.
class RecycleBinBanner extends StatelessWidget {
  const RecycleBinBanner({
    required this.itemCount,
    required this.onEmpty,
    this.retentionDays = kDefaultRecycleBinRetentionDays,
    this.onPickRetention,
    super.key,
  });

  final int itemCount;
  final int retentionDays;
  final VoidCallback? onEmpty;
  final VoidCallback? onPickRetention;

  @override
  Widget build(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Material(
        color: tokens.danger.withValues(alpha: 0.10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
          side: BorderSide(color: tokens.danger.withValues(alpha: 0.36)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(
                Icons.delete_outline_rounded,
                color: tokens.danger,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      recycleBinRetentionLabel(retentionDays, isZh: isZh),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: tokens.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (onPickRetention != null)
                      InkWell(
                        key: const Key('recycle_bin_retention_button'),
                        onTap: onPickRetention,
                        borderRadius: BorderRadius.circular(
                          WowDesignTokens.pillRadius,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: Text(
                            isZh ? '调整周期' : 'Change',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.danger,
                              decoration: TextDecoration.underline,
                              decorationColor: tokens.danger,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (itemCount > 0 && onEmpty != null) ...[
                const SizedBox(width: 8),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: tokens.danger,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: onEmpty,
                  child: Text(isZh ? '清空回收站' : 'Empty bin'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Full hierarchical group-tree manager sheet: create root groups, create
/// nested sub-groups at any depth, rename, move to another parent, or delete.
Future<void> showGroupTreeManagerSheet({
  required BuildContext context,
  required Listenable listenable,
  required GroupTree Function() readTree,
  required String title,
  required Future<void> Function(String name, String? parentId) onCreate,
  required Future<void> Function(String id, String name) onRename,
  required Future<void> Function(String id, String? parentId) onMove,
  required Future<void> Function(String id) onDelete,
  String? Function()? readDefaultGroup,
  Future<void> Function(String? groupId)? onSetDefaultGroup,
  bool showStarredEntry = true,
}) async {
  final isZh = HostStrings.locale.languageCode == 'zh';
  await showWowFormSheet<void>(
    context: context,
    builder: (sheetCtx) => ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final tokens = WowDesignTokens.of(context);
        final scheme = Theme.of(context).colorScheme;
        final tree = readTree();
        final rawNodes = tree.flatten();
        // Sort normal groups first and place Recycle Bin subtree at the end.
        final nodes = [
          ...rawNodes.where((n) => !tree.isInRecycleBinSubtree(n.id)),
          ...rawNodes.where((n) => tree.isInRecycleBinSubtree(n.id)),
        ];
        final defaultGroupId = readDefaultGroup?.call();
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.72,
          child: Column(
            children: [
              ListTile(title: Text(title)),
              ListTile(
                leading: const HostActionIcon(
                  null,
                  Icons.create_new_folder_outlined,
                ),
                title: Text(isZh ? '新建顶级分组' : 'New top-level group'),
                onTap: () async {
                  final name = await showGroupNameDialog(
                    context,
                    title: isZh ? '新建分组' : 'New group',
                  );
                  if (name != null && context.mounted) {
                    await _runGroupAction(context, () => onCreate(name, null));
                  }
                },
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  children: [
                    if (showStarredEntry)
                      ListTile(
                        leading: Icon(
                          Icons.star_rounded,
                          size: 20,
                          color: tokens.warning,
                        ),
                        title: Text(isZh ? kStarredGroupName : 'Starred'),
                        subtitle: Text(
                          isZh
                              ? '内置分组 · 自动同步星标'
                              : 'Built-in · synced with stars',
                        ),
                      ),
                    if (nodes.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          isZh
                              ? '暂无分组，点击上方创建（支持在分组内继续新建子分组）'
                              : 'No groups yet. Create one above to organize in nested levels.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    for (final node in nodes)
                      Builder(
                        builder: (context) {
                          final hasChildren = tree
                              .childrenOf(node.id)
                              .isNotEmpty;
                          final isRecycleBin = isRecycleBinGroupId(node.id);
                          final inRecycleTree = tree.isInRecycleBinSubtree(
                            node.id,
                          );
                          final isDefault =
                              defaultGroupId != null &&
                              node.id == defaultGroupId;
                          return ListTile(
                            contentPadding: EdgeInsets.only(
                              left: 16.0 + node.depth * 20.0,
                              right: 8,
                            ),
                            leading: Icon(
                              isRecycleBin
                                  ? Icons.delete_outline_rounded
                                  : node.depth == 0
                                  ? (hasChildren
                                        ? Icons.folder_outlined
                                        : Icons.label_outline)
                                  : Icons.subdirectory_arrow_right_rounded,
                              size: 20,
                              color: inRecycleTree
                                  ? tokens.danger
                                  : isDefault
                                  ? scheme.primary
                                  : null,
                            ),
                            title: Text(
                              node.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: inRecycleTree
                                  ? TextStyle(
                                      color: tokens.danger,
                                      fontWeight: FontWeight.w600,
                                    )
                                  : null,
                            ),
                            subtitle: isRecycleBin
                                ? Text(
                                    isZh
                                        ? '系统分组 · 暂存已移除记录'
                                        : 'System · holds removed items',
                                    style: TextStyle(color: tokens.danger),
                                  )
                                : isDefault
                                ? Text(
                                    isZh
                                        ? '默认分组 · 新入库自动归入'
                                        : 'Default group · auto-assigned on save',
                                    style: TextStyle(color: scheme.primary),
                                  )
                                : null,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (onSetDefaultGroup != null && !inRecycleTree)
                                  IconButton(
                                    tooltip: isDefault
                                        ? (isZh
                                              ? '取消默认分组'
                                              : 'Unset default group')
                                        : (isZh
                                              ? '设为默认分组'
                                              : 'Set as default group'),
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      isDefault
                                          ? Icons.push_pin_rounded
                                          : Icons.push_pin_outlined,
                                      size: 18,
                                      color: isDefault ? scheme.primary : null,
                                    ),
                                    onPressed: () => _runGroupAction(
                                      context,
                                      () => onSetDefaultGroup(
                                        isDefault ? null : node.id,
                                      ),
                                    ),
                                  ),
                                IconButton(
                                  tooltip: isZh ? '新建子分组' : 'Add subgroup',
                                  visualDensity: VisualDensity.compact,
                                  icon: const HostActionIcon(
                                    null,
                                    Icons.create_new_folder_outlined,
                                  ),
                                  onPressed: () async {
                                    final name = await showGroupNameDialog(
                                      context,
                                      title: isZh ? '新建子分组' : 'New subgroup',
                                      parentPath: tree.pathOf(node.id),
                                    );
                                    if (name != null && context.mounted) {
                                      await _runGroupAction(
                                        context,
                                        () => onCreate(name, node.id),
                                      );
                                    }
                                  },
                                ),
                                if (!isRecycleBin) ...[
                                  IconButton(
                                    tooltip: isZh ? '移动分组' : 'Move group',
                                    visualDensity: VisualDensity.compact,
                                    icon: const HostActionIcon(
                                      null,
                                      Icons.drive_file_move_outlined,
                                    ),
                                    onPressed: () async {
                                      final target = await _pickMoveParent(
                                        context,
                                        tree,
                                        node.id,
                                      );
                                      if (target != null && context.mounted) {
                                        await _runGroupAction(
                                          context,
                                          () => onMove(
                                            node.id,
                                            target.isEmpty ? null : target,
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                  IconButton(
                                    tooltip: ht('hRename657'),
                                    visualDensity: VisualDensity.compact,
                                    icon: const HostActionIcon(
                                      null,
                                      Icons.edit_outlined,
                                    ),
                                    onPressed: () async {
                                      final name = await showGroupNameDialog(
                                        context,
                                        title: ht('hRenameCategory658'),
                                        initialName: node.name,
                                      );
                                      if (name != null && context.mounted) {
                                        await _runGroupAction(
                                          context,
                                          () => onRename(node.id, name),
                                        );
                                      }
                                    },
                                  ),
                                  IconButton(
                                    tooltip: ht('hDeleteCategory422'),
                                    visualDensity: VisualDensity.compact,
                                    icon: const HostActionIcon(
                                      null,
                                      Icons.delete_outline,
                                    ),
                                    onPressed: () async {
                                      final confirm = await showWowConfirmDialog(
                                        context: context,
                                        title: ht('hDelete421', [node.name]),
                                        message: hasChildren
                                            ? (isZh
                                                  ? '将保留内容并将其子分组上移一级，仅删除当前分组。'
                                                  : 'Items are kept and subgroups move up one level.')
                                            : ht(
                                                'hKeepLibraryContentAndRemoveOnlyThis54',
                                              ),
                                        confirmLabel: ht('hDelete420'),
                                        destructive: true,
                                      );
                                      if (confirm == true && context.mounted) {
                                        await _runGroupAction(
                                          context,
                                          () => onDelete(node.id),
                                        );
                                      }
                                    },
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Future<String?> _pickMoveParent(
  BuildContext context,
  GroupTree tree,
  String nodeId,
) {
  final isZh = HostStrings.locale.languageCode == 'zh';
  final candidates = tree
      .flatten()
      .where((n) => tree.canReparent(nodeId, n.id))
      .toList();
  return showDialog<String>(
    context: context,
    builder: (dialogCtx) => SimpleDialog(
      title: Text(isZh ? '移动到分组下' : 'Move under group'),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(dialogCtx, ''),
          child: Text(isZh ? '顶级（无父分组）' : 'Top level (root)'),
        ),
        for (final candidate in candidates)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogCtx, candidate.id),
            child: Padding(
              padding: EdgeInsets.only(left: candidate.depth * 16.0),
              child: Text(
                candidate.depth == 0 ? candidate.name : '↳ ${candidate.name}',
              ),
            ),
          ),
      ],
    ),
  );
}

/// Indented single-group picker dialog (used for batch Add/Remove group).
Future<String?> showGroupPickerDialog(
  BuildContext context, {
  required String title,
  required GroupTree tree,
  bool includeRecycleBin = false,
}) {
  final nodes = tree
      .flatten()
      .where((n) => includeRecycleBin || !tree.isInRecycleBinSubtree(n.id))
      .toList();
  final isZh = HostStrings.locale.languageCode == 'zh';
  final danger = WowDesignTokens.of(context).danger;
  return showDialog<String>(
    context: context,
    builder: (dialogCtx) => SimpleDialog(
      title: Text(title),
      children: [
        if (nodes.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Text(
              isZh ? '暂无可选分组，请先新建分组' : 'No groups available. Create one first.',
            ),
          ),
        for (final node in nodes)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogCtx, node.id),
            child: Padding(
              padding: EdgeInsets.only(left: node.depth * 16.0),
              child: Text(
                node.depth == 0 ? node.name : '↳ ${node.name}',
                style: tree.isInRecycleBinSubtree(node.id)
                    ? TextStyle(color: danger, fontWeight: FontWeight.w600)
                    : null,
              ),
            ),
          ),
      ],
    ),
  );
}

/// Indented multi-select group assignment sheet (for assigning an item/creator
/// to one or more groups/sub-groups, with inline quick group creation).
Future<void> showGroupMultiSelectSheet({
  required BuildContext context,
  required Listenable listenable,
  required GroupTree Function() readTree,
  required Set<String> Function() readSelected,
  required String title,
  required Future<void> Function(String groupId, bool selected) onToggle,
  required Future<void> Function(String name, String? parentId) onCreate,
  bool includeRecycleBin = false,
}) async {
  final isZh = HostStrings.locale.languageCode == 'zh';
  await showWowFormSheet<void>(
    context: context,
    builder: (sheetCtx) => ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final tree = readTree();
        final nodes = tree
            .flatten()
            .where(
              (n) => includeRecycleBin || !tree.isInRecycleBinSubtree(n.id),
            )
            .toList();
        final selected = readSelected();
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.65,
          child: Column(
            children: [
              ListTile(
                title: Text(title),
                subtitle: Text(
                  ht(
                    'hSelectMultipleCategoriesNoSelectionUsesUncategorized296',
                  ),
                ),
                trailing: IconButton(
                  tooltip: isZh ? '新建分组' : 'New group',
                  icon: const Icon(Icons.create_new_folder_outlined),
                  onPressed: () async {
                    final name = await showGroupNameDialog(
                      context,
                      title: isZh ? '新建分组' : 'New group',
                    );
                    if (name != null && context.mounted) {
                      await _runGroupAction(
                        context,
                        () => onCreate(name, null),
                      );
                    }
                  },
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: nodes.isEmpty
                    ? Center(
                        child: TextButton.icon(
                          onPressed: () async {
                            final name = await showGroupNameDialog(
                              context,
                              title: isZh ? '新建分组' : 'New group',
                            );
                            if (name != null && context.mounted) {
                              await _runGroupAction(
                                context,
                                () => onCreate(name, null),
                              );
                            }
                          },
                          icon: const Icon(Icons.create_new_folder_outlined),
                          label: Text(isZh ? '新建分组' : 'New group'),
                        ),
                      )
                    : ListView.builder(
                        itemCount: nodes.length,
                        itemBuilder: (context, index) {
                          final node = nodes[index];
                          return CheckboxListTile(
                            contentPadding: EdgeInsets.only(
                              left: 16.0 + node.depth * 20.0,
                              right: 16,
                            ),
                            value: selected.contains(node.id),
                            title: Text(
                              node.depth == 0 ? node.name : '↳ ${node.name}',
                            ),
                            onChanged: (value) => _runGroupAction(
                              context,
                              () => onToggle(node.id, value == true),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Bring the active count into view when a nested breadcrumb replaces the row.
class ActiveGroupCount extends StatefulWidget {
  const ActiveGroupCount({
    required this.text,
    required this.textKey,
    this.semanticLabel,
    super.key,
  });
  final String text;
  final Key textKey;
  final String? semanticLabel;
  @override
  State<ActiveGroupCount> createState() => _ActiveGroupCountState();
}

class _ActiveGroupCountState extends State<ActiveGroupCount> {
  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(ActiveGroupCount oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _reveal(onlyIfClipped: true);
  }

  void _reveal({bool onlyIfClipped = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final scrollable = Scrollable.maybeOf(context, axis: Axis.horizontal);
      final target = context.findRenderObject();
      if (scrollable != null && target != null) {
        // Only follow changes if the previous label was still on screen.
        if (onlyIfClipped && target is RenderBox) {
          final parent = scrollable.context.findRenderObject();
          if (parent is RenderBox) {
            final left = target.localToGlobal(Offset.zero, ancestor: parent).dx;
            if (left < 0 ||
                left >= parent.size.width ||
                left + target.size.width <= parent.size.width ||
                scrollable.position.isScrollingNotifier.value) {
              return;
            }
          }
        }
        scrollable.position.ensureVisible(target, alignment: 1);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Text(
    widget.text,
    key: widget.textKey,
    semanticsLabel: widget.semanticLabel,
    style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
  );
}
