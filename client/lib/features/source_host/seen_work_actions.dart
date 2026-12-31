import '../../shared/widgets/wow_containers.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/error_message.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../shared/widgets/wow_interactive_button.dart';

Future<void> showSeenWorkDialog(
  BuildContext context,
  SourceRegistry registry,
  WorkRef ref, {
  required bool Function() current,
}) => showWowFormSheet<void>(
  context: context,
  builder: (_) => _SeenWorkDialog(registry, ref, current),
);

/// Reactive local "Seen" capsule button that mirrors committed local seen
/// state using L1+L3 HostActionTheme styling and subtle activation motion.
class SeenWorkActionButton extends StatefulWidget {
  const SeenWorkActionButton(
    this.registry,
    this.workRef, {
    this.compact = false,
    super.key,
  });

  final SourceRegistry registry;
  final WorkRef workRef;
  final bool compact;

  @override
  State<SeenWorkActionButton> createState() => _SeenWorkActionButtonState();
}

class _SeenWorkActionButtonState extends State<SeenWorkActionButton> {
  bool _seen = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    widget.registry.gallery.seen.addListener(_refresh);
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(SeenWorkActionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry) {
      oldWidget.registry.gallery.seen.removeListener(_refresh);
      widget.registry.gallery.seen.addListener(_refresh);
    }
    if (oldWidget.registry != widget.registry ||
        oldWidget.workRef != widget.workRef) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    widget.registry.gallery.seen.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    try {
      final states = await widget.registry.gallery.seen.states([
        widget.workRef,
      ]);
      if (!mounted || generation != _generation) return;
      final value =
          states[widget.registry.gallery.seen.key(widget.workRef)] == true;
      if (_seen != value) setState(() => _seen = value);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final hostAccent = hostActionAccentColor(HostTheme.of(context));
    final label = _seen ? ht('hSeen') : ht('hSeenMenu');
    Future<void> open() async {
      final session = widget.registry.browseSessionContext(
        widget.workRef.instanceId,
      );
      await showSeenWorkDialog(
        context,
        widget.registry,
        widget.workRef,
        current: () =>
            context.mounted &&
            session ==
                widget.registry.browseSessionContext(widget.workRef.instanceId),
      );
    }

    final icon = WowActivationBurst(
      active: _seen,
      color: hostAccent,
      particles: false,
      liftDy: -2.0,
      child: Icon(
        _seen ? Icons.visibility_rounded : Icons.visibility_outlined,
        size: widget.compact ? 22 : 19,
      ),
    );
    if (widget.compact) {
      return WowPressScale(
        child: Tooltip(
          message: label,
          child: Semantics(
            label: label,
            button: true,
            child: IconButton(
              onPressed: open,
              style: IconButton.styleFrom(
                minimumSize: const Size.square(48),
                iconSize: 22,
                foregroundColor: _seen
                    ? hostAccent
                    : Theme.of(context).colorScheme.onSurface,
              ),
              icon: icon,
            ),
          ),
        ),
      );
    }
    return WowPressScale(
      child: HostActionTheme(
        instanceId: widget.workRef.instanceId,
        mark: true,
        selected: _seen,
        child: Tooltip(
          message: ht('hSeenMenu'),
          child: TextButton.icon(
            onPressed: open,
            icon: icon,
            label: Text(label),
          ),
        ),
      ),
    );
  }
}

class _SeenWorkDialog extends StatefulWidget {
  const _SeenWorkDialog(this.registry, this.ref, this.current);
  final SourceRegistry registry;
  final WorkRef ref;
  final bool Function() current;
  @override
  State<_SeenWorkDialog> createState() => _SeenWorkDialogState();
}

class _SeenWorkDialogState extends State<_SeenWorkDialog> {
  late Future<Map<String, bool>> _state = _read();
  Future<Map<String, bool>> _read() =>
      widget.registry.gallery.seen.states([widget.ref]);
  Object? _error;
  bool _busy = false;
  bool get _current =>
      mounted && ModalRoute.of(context)?.isCurrent == true && widget.current();
  Future<void> _save(bool value) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_current) {
        throw StateError(ht('hAccountChangedOpenAgain639'));
      }
      await widget.registry.gallery.seen.mark(
        widget.ref,
        value,
        current: () => _current,
      );
      if (mounted && _current) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _state,
    builder: (context, snapshot) {
      final seen =
          snapshot.data?[widget.registry.gallery.seen.key(widget.ref)] == true;
      final error = _error ?? snapshot.error;
      return WowFormSheet.fields(
        title: ht('hSeenMenu'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!snapshot.hasData && !snapshot.hasError || _busy)
              const LinearProgressIndicator(),
            if (snapshot.hasData) Text(ht(seen ? 'hSeen' : 'hSeenUnknown')),
            if (error != null) ...[
              Text(renderError(error)),
              if (snapshot.hasError)
                TextButton(
                  onPressed: () => setState(() => _state = _read()),
                  child: Text(ht('hRetry659')),
                ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(ht('hCancel393')),
          ),
          FilledButton(
            onPressed: _busy || !snapshot.hasData ? null : () => _save(!seen),
            child: Text(ht(seen ? 'hSeenUndo' : 'hSeenMark')),
          ),
        ],
      );
    },
  );
}
