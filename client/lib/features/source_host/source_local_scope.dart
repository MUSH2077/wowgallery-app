import 'package:flutter/material.dart';
import '../../core/host_strings.dart';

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
    preferredSize: const Size.fromHeight(52),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (i, label) in [
            ht('hLibrary491'),
            ht('hCreator124'),
            ht('hDownload526'),
            ht('hBrowsingHistory329'),
          ].indexed)
            TextButton(
              onPressed: () => onSelected(i),
              style: TextButton.styleFrom(minimumSize: const Size(80, 48)),
              child: Text(
                label,
                style: i == index
                    ? const TextStyle(fontWeight: FontWeight.bold)
                    : null,
              ),
            ),
        ],
      ),
    ),
  );
  @override
  bool updateShouldNotify(SourceLocalScope oldWidget) =>
      instanceId != oldWidget.instanceId || index != oldWidget.index;
}
