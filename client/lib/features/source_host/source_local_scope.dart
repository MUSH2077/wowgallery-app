import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_hierarchy_rails.dart';

/// A fixed scope, independent of optional user-selected filters in local lists.
class SourceLocalScope extends InheritedWidget {
  const SourceLocalScope({
    required this.instanceId,
    required this.index,
    required this.onSelected,
    required super.child,
    super.key,
  });
  final String instanceId;
  final int index;
  final ValueChanged<int> onSelected;
  static SourceLocalScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SourceLocalScope>();
  PreferredSizeWidget tabs() => PreferredSize(
    preferredSize: const Size.fromHeight(50),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: WowEditorialTabStrip(
        items: [
          for (final (i, label) in [
            ht('hLibrary491'),
            ht('hCreator124'),
            ht('hDownload526'),
            ht('hBrowsingHistory329'),
          ].indexed)
            WowScopeItem(
              id: '$i',
              label: label,
              itemKey: ValueKey('local-subtab:$i'),
            ),
        ],
        selectedId: '$index',
        onSelected: (id) {
          final parsed = int.tryParse(id);
          if (parsed != null && parsed != index) onSelected(parsed);
        },
        enableStretch: false,
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
    ),
  );
  @override
  bool updateShouldNotify(SourceLocalScope oldWidget) =>
      instanceId != oldWidget.instanceId || index != oldWidget.index;
}
