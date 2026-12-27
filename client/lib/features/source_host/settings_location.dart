import '../../core/design_tokens.dart';
import 'package:flutter/material.dart';

/// A search route locates an existing control; it never changes its value.
class SettingsLocation extends InheritedWidget {
  const SettingsLocation({
    required this.target,
    required super.child,
    super.key,
  });
  final String? target;
  static bool isSearch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsLocation>() != null;
  static String? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsLocation>()?.target;
  @override
  bool updateShouldNotify(SettingsLocation oldWidget) =>
      target != oldWidget.target;
}

class SettingAnchor extends StatefulWidget {
  const SettingAnchor(this.id, {required this.child, this.hint, super.key});
  final String id;
  final Widget child;
  final String? hint;
  @override
  State<SettingAnchor> createState() => _SettingAnchorState();
}

class _SettingAnchorState extends State<SettingAnchor> {
  bool _revealed = false;
  @override
  Widget build(BuildContext context) {
    final selected = SettingsLocation.of(context) == widget.id;
    if (selected && !_revealed) {
      _revealed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Scrollable.ensureVisible(
            context,
            alignment: .15,
            duration: WowDesignTokens.standardMotion,
          );
        }
      });
    }
    return Semantics(
      liveRegion: selected,
      child: DecoratedBox(
        key: ValueKey('settings-target:${widget.id}'),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: selected
              ? Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 2,
                )
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            widget.child,
            if (selected && widget.hint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  widget.hint!,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
