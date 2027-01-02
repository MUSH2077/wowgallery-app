import 'package:flutter/material.dart';

import '../../core/host_strings.dart';
import '../../shared/widgets/wow_hierarchy_rails.dart';

/// Descriptor for one local tab inside [SourceLocalScreen].
@immutable
class SourceLocalTabItem {
  const SourceLocalTabItem({required this.id, required this.labelKey});

  final String id;
  final String labelKey;

  String get label => ht(labelKey);
}

const List<SourceLocalTabItem> kSourceLocalTabs = [
  SourceLocalTabItem(id: 'library', labelKey: 'hLibrary491'),
  SourceLocalTabItem(id: 'creators', labelKey: 'hCreator124'),
  SourceLocalTabItem(id: 'downloads', labelKey: 'hDownload526'),
  SourceLocalTabItem(id: 'history', labelKey: 'hBrowsingHistory329'),
];

/// Scope carrying the resolved, user-customizable local tabs into
/// [SourceScaffold]'s `AppBar.bottom`.
class SourceLocalScope extends InheritedWidget {
  const SourceLocalScope({
    required this.instanceId,
    required this.index,
    required this.onSelected,
    this.tabsList = kSourceLocalTabs,
    this.hiddenCount = 0,
    this.onReorder,
    this.onRemove,
    this.onManage,
    required super.child,
    super.key,
  });

  final String instanceId;
  final int index;
  final ValueChanged<int> onSelected;
  final List<SourceLocalTabItem> tabsList;
  final int hiddenCount;
  final void Function(int oldIndex, int newIndex)? onReorder;
  final ValueChanged<String>? onRemove;
  final VoidCallback? onManage;

  static SourceLocalScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SourceLocalScope>();

  PreferredSizeWidget tabs() {
    final safeIndex = tabsList.isEmpty
        ? 0
        : index.clamp(0, tabsList.length - 1);
    final selectedId = tabsList.isEmpty ? null : tabsList[safeIndex].id;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final canRemove = onRemove != null && tabsList.length > 1;
    final legacyIndexById = <String, int>{
      for (var i = 0; i < kSourceLocalTabs.length; i++)
        kSourceLocalTabs[i].id: i,
    };
    return PreferredSize(
      preferredSize: const Size.fromHeight(54),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: WowEditorialTabStrip(
          key: const ValueKey('local-subtab-strip'),
          items: [
            for (final tab in tabsList)
              WowScopeItem(
                id: tab.id,
                label: tab.label,
                removable: canRemove,
                itemKey: ValueKey(
                  'local-subtab:${legacyIndexById[tab.id] ?? tab.id}',
                ),
              ),
          ],
          selectedId: selectedId,
          onSelected: (id) {
            final parsed = tabsList.indexWhere((t) => t.id == id);
            if (parsed >= 0 && parsed != index) onSelected(parsed);
          },
          onReorderItem: onReorder,
          onRemoveItem: onRemove,
          onAdd: onManage,
          addButtonKey: const ValueKey('local-subtabs-add'),
          addTooltip: isZh ? '管理本地分页' : 'Manage local tabs',
          addBadgeCount: hiddenCount,
          doneLabel: isZh ? '完成' : 'Done',
          doneButtonKey: const ValueKey('local-subtabs-done'),
          minVisibleItems: 1,
          enableStretch: false,
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
      ),
    );
  }

  @override
  bool updateShouldNotify(SourceLocalScope oldWidget) =>
      instanceId != oldWidget.instanceId ||
      index != oldWidget.index ||
      hiddenCount != oldWidget.hiddenCount ||
      !_sameTabs(tabsList, oldWidget.tabsList);

  bool _sameTabs(List<SourceLocalTabItem> a, List<SourceLocalTabItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }
}
