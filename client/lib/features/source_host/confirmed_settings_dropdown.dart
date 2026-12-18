import 'package:flutter/material.dart';

/// Form fields own optimistic selection state; restore the confirmed value when
/// an asynchronous save completes, including failures and overlapping edits.
class ConfirmedSettingsDropdown<T> extends StatefulWidget {
  const ConfirmedSettingsDropdown({
    required this.value,
    required this.decoration,
    required this.items,
    required this.onChanged,
    super.key,
  });
  final T value;
  final InputDecoration decoration;
  final List<DropdownMenuItem<T>> items;
  final Future<void> Function(T) onChanged;
  @override
  State<ConfirmedSettingsDropdown<T>> createState() =>
      _ConfirmedSettingsDropdownState<T>();
}

class _ConfirmedSettingsDropdownState<T>
    extends State<ConfirmedSettingsDropdown<T>> {
  final _field = GlobalKey<FormFieldState<T>>();
  bool _synchronizing = false;

  void _confirm() {
    // DropdownButtonFormField.didChange also invokes onChanged. Updating the
    // displayed confirmed value must not submit another preference write.
    _synchronizing = true;
    try {
      _field.currentState?.didChange(widget.value);
    } finally {
      _synchronizing = false;
    }
  }

  @override
  void didUpdateWidget(covariant ConfirmedSettingsDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _confirm();
    }
  }

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<T>(
    key: _field,
    isExpanded: true,
    initialValue: widget.value,
    decoration: widget.decoration,
    items: widget.items,
    onChanged: (value) async {
      if (value == null || _synchronizing) return;
      try {
        await widget.onChanged(value);
      } finally {
        if (mounted) _confirm();
      }
    },
  );
}
