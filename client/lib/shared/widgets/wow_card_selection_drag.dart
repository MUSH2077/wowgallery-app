import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/design_tokens.dart';

/// Selection is painted over the existing media. Keep the child in the same
/// layout and hit-test path, including while dragging across several rows.
class WowSelectionFrame extends StatelessWidget {
  const WowSelectionFrame({
    super.key,
    required this.child,
    required this.active,
    required this.selected,
    this.selectable = true,
    this.radius = WowDesignTokens.controlRadius,
  });
  final Widget child;
  final bool active, selected, selectable;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final available = selected || selectable;
    return Semantics(
      selected: active && available ? selected : null,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Opacity(opacity: active && !available ? .55 : 1, child: child),
          if (selected)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(radius),
                    border: Border.all(color: colors.primary, width: 2),
                  ),
                ),
              ),
            ),
          if (active && available)
            PositionedDirectional(
              top: 6,
              start: 6,
              child: IgnorePointer(child: WowSelectionMark(selected: selected)),
            ),
        ],
      ),
    );
  }
}

/// A non-interactive indicator. The enclosing row owns the selection action.
class WowSelectionMark extends StatelessWidget {
  const WowSelectionMark({super.key, required this.selected});
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected
              ? colors.primary
              : Colors.black.withValues(alpha: .36),
          border: Border.all(
            color: selected
                ? colors.onPrimary
                : Colors.white.withValues(alpha: .9),
            width: 1.5,
          ),
        ),
        child: selected
            ? Icon(Icons.check_rounded, size: 16, color: colors.onPrimary)
            : null,
      ),
    );
  }
}

/// A long-press sweep applies the anchor's value once to each crossed card.
class WowCardSelectionSweep {
  final _touched = <String>{};
  String? _anchor;
  bool selecting = true;
  bool get active => _anchor != null;
  bool get crossedCard => _touched.length > 1;

  void begin(String key, {required bool selecting}) {
    _anchor = key;
    this.selecting = selecting;
    _touched
      ..clear()
      ..add(key);
  }

  String? visit(Offset position, Iterable<(String, Rect?)> cards) {
    if (!active) return null;
    for (final (key, bounds) in cards) {
      if (bounds?.contains(position) == true) {
        return _touched.add(key) ? key : null;
      }
    }
    return null;
  }

  void end() {
    _anchor = null;
    _touched.clear();
  }
}

Rect? wowSelectionCardBounds(BuildContext context) {
  if (!context.mounted) return null;
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Routes the held pointer and edge scrolling for gallery and download cards.
class WowCardSelectionDragRegion extends StatefulWidget {
  const WowCardSelectionDragRegion({
    required this.active,
    required this.onMove,
    required this.onFinish,
    required this.child,
    this.onCancel,
    this.scrollController,
    super.key,
  });

  final bool Function() active;
  final ValueChanged<Offset> onMove;
  final VoidCallback onFinish;
  final VoidCallback? onCancel;
  final Widget child;
  final ScrollController? scrollController;

  @override
  State<WowCardSelectionDragRegion> createState() =>
      _WowCardSelectionDragRegionState();
}

class _WowCardSelectionDragRegionState extends State<WowCardSelectionDragRegion>
    with TickerProviderStateMixin {
  int? _pointer;
  Ticker? _ticker;
  Offset? _lastPosition;
  double _speed = 0;

  void _stop() {
    _ticker?.dispose();
    _ticker = null;
    _lastPosition = null;
    _speed = 0;
  }

  void _move(PointerMoveEvent event) {
    if (_pointer != event.pointer || !widget.active()) return;
    widget.onMove(event.position);
    final scroll = widget.scrollController;
    final box = context.findRenderObject();
    if (scroll == null ||
        scroll.positions.length != 1 ||
        box is! RenderBox ||
        !box.hasSize) {
      return;
    }
    final y = box.globalToLocal(event.position).dy;
    const edge = 84.0;
    const maxSpeed = 14.0;
    _speed = y < edge
        ? -maxSpeed * (1 - (y / edge).clamp(0.0, 1.0))
        : y > box.size.height - edge
        ? maxSpeed * (1 - ((box.size.height - y) / edge).clamp(0.0, 1.0))
        : 0;
    if (_speed == 0) {
      _stop();
      return;
    }
    _lastPosition = event.position;
    _ticker ??= createTicker((_) {
      if (!widget.active()) {
        _stop();
        return;
      }
      final controller = widget.scrollController;
      final global = _lastPosition;
      if (controller == null ||
          controller.positions.length != 1 ||
          global == null) {
        return;
      }
      final position = controller.position;
      final next = (position.pixels + _speed).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (next != position.pixels) {
        controller.jumpTo(next);
        widget.onMove(global);
      }
    })..start();
  }

  void _finish(PointerEvent event) {
    if (_pointer != event.pointer) return;
    _pointer = null;
    _stop();
    if (!widget.active()) return;
    final finish = event is PointerCancelEvent
        ? widget.onCancel ?? widget.onFinish
        : widget.onFinish;
    finish();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (event) => _pointer ??= event.pointer,
    onPointerMove: _move,
    onPointerUp: _finish,
    onPointerCancel: _finish,
    child: widget.child,
  );
}

/// Stable hit geometry for a lazily mounted card.
class WowCardSelectionTarget extends StatefulWidget {
  const WowCardSelectionTarget({
    required this.id,
    required this.cards,
    required this.child,
    super.key,
  });
  final String id;
  final Map<String, BuildContext> cards;
  final Widget child;

  @override
  State<WowCardSelectionTarget> createState() => _WowCardSelectionTargetState();
}

class _WowCardSelectionTargetState extends State<WowCardSelectionTarget> {
  void _unregister(WowCardSelectionTarget target) {
    if (identical(target.cards[target.id], context)) {
      target.cards.remove(target.id);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.cards[widget.id] = context;
  }

  @override
  void didUpdateWidget(covariant WowCardSelectionTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id == widget.id && identical(oldWidget.cards, widget.cards)) {
      return;
    }
    _unregister(oldWidget);
    widget.cards[widget.id] = context;
  }

  @override
  void dispose() {
    _unregister(widget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
