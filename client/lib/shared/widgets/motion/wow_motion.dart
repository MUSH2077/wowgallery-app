import '../../../core/haptics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../../core/design_tokens.dart';

/// Interruptible 2D spring press feedback wrapper.
/// Preserves velocity on quick tap/release and respects reduced motion.
class WowSpringPress extends StatefulWidget {
  const WowSpringPress({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.enabled = true,
    this.pressedScale = 0.96,
    this.spring = WowDesignTokens.fastSpring,
  });

  final Widget child;
  final VoidCallback? onTap, onLongPress;
  final bool enabled;
  final double pressedScale;
  final SpringDescription spring;

  @override
  State<WowSpringPress> createState() => _WowSpringPressState();
}

class _WowSpringPressState extends State<WowSpringPress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController.unbounded(
    vsync: this,
    value: 1.0,
  );

  int? _pointer;
  Offset? _origin;
  void _release(PointerEvent event) {
    if (_pointer != event.pointer) return;
    _pointer = null;
    _animateTo(1);
  }

  void _animateTo(double target) {
    if (!mounted) return;
    final sim = SpringSimulation(
      widget.spring,
      _controller.value,
      target,
      _controller.velocity,
    );
    _controller.animateWith(sim);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.enabled && !MediaQuery.disableAnimationsOf(context);
    // With no callbacks this is a visual layer only. Keep scroll, nested
    // buttons and long-press recognizers in the child's gesture arena.
    final child = widget.onTap == null && widget.onLongPress == null
        ? widget.child
        : InkWell(
            onTap: widget.enabled ? widget.onTap : null,
            onLongPress: !widget.enabled || widget.onLongPress == null
                ? null
                : () {
                    WowHaptics.selectionClick();
                    widget.onLongPress!();
                  },
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            enableFeedback: false,
            child: widget.child,
          );
    return Listener(
      onPointerDown: (event) {
        if (!active) return;
        if (_pointer != null) {
          _pointer = null;
          _animateTo(1);
          return;
        }
        _pointer = event.pointer;
        _origin = event.position;
        _animateTo(widget.pressedScale);
      },
      onPointerMove: (event) {
        if (event.pointer == _pointer &&
            (event.position - _origin!).distance > kTouchSlop) {
          _release(event);
        }
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) => Transform.scale(
          transformHitTests: false,
          scale: active ? _controller.value.clamp(0.85, 1.05) : 1,
          child: child,
        ),
        child: child,
      ),
    );
  }
}

enum FlipViewMode { list, grid, masonry }

/// With keyed items, keep only geometry across layout changes, never a copy
/// of the outgoing media tree. Slivers stay lazy and retain their scroll host.
class FlipLayoutSwitcher extends StatefulWidget {
  const FlipLayoutSwitcher({
    super.key,
    required this.mode,
    required this.child,
    this.duration = WowDesignTokens.layoutMotion,
    this.itemKeys,
  });
  final FlipViewMode mode;
  final Widget child;
  final Duration duration;
  final Iterable<Object>? itemKeys;
  @override
  State<FlipLayoutSwitcher> createState() => _FlipLayoutSwitcherState();
}

class _FlipLayoutSwitcherState extends State<FlipLayoutSwitcher>
    with SingleTickerProviderStateMixin {
  final _boxes = <_FlipBox>{};
  final _starts = <Object, (Rect, double, int)>{};
  late final _ticker = AnimationController(
    vsync: this,
    value: 1,
    duration: widget.duration,
  )..addListener(_tick);
  void _tick() {
    for (final box in _boxes) {
      if (_starts.containsKey(box.id)) box.markNeedsPaint();
    }
    if (_ticker.isCompleted) _starts.clear();
  }

  @override
  void didUpdateWidget(FlipLayoutSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode == widget.mode || widget.itemKeys == null) return;
    _starts.clear();
    if (MediaQuery.disableAnimationsOf(context) ||
        widget.duration == Duration.zero) {
      return;
    }
    final viewport = Offset.zero & MediaQuery.sizeOf(context);
    final visible = <Object, (Rect, double)>{};
    for (final box in _boxes) {
      if (!box.attached || !box.hasSize || box.size.isEmpty) continue;
      final rect = box.painted ?? (box.localToGlobal(Offset.zero) & box.size);
      if (rect.overlaps(viewport)) {
        visible[box.id] = (rect, box.paintedRadius ?? box.radius);
      }
    }
    for (final id in widget.itemKeys!) {
      final last = visible.remove(id);
      if (last != null) {
        _starts[id] = (last.$1, last.$2, _starts.length.clamp(0, 9));
      }
      if (visible.isEmpty) break;
    }
    if (_starts.isNotEmpty) {
      _ticker.duration = widget.duration;
      _ticker.forward(from: 0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) && _starts.isNotEmpty) {
      _ticker.value = 1;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemKeys != null) return _FlipScope(this, child: widget.child);
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return AnimatedSwitcher(
      duration: widget.duration,
      reverseDuration: WowDesignTokens.standardReverseMotion,
      switchInCurve: WowDesignTokens.outQuintEnter,
      switchOutCurve: WowDesignTokens.outQuadExit,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween(begin: .98, end: 1.0).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(widget.mode), child: widget.child),
    );
  }
}

class _FlipScope extends InheritedWidget {
  const _FlipScope(this.owner, {required super.child});
  final _FlipLayoutSwitcherState owner;
  @override
  bool updateShouldNotify(_FlipScope oldWidget) => oldWidget.owner != owner;
}

class WowFlipItem extends SingleChildRenderObjectWidget {
  WowFlipItem({
    required this.id,
    required super.child,
    this.radius = WowDesignTokens.cardRadius,
  }) : super(key: ValueKey<Object>(id));
  final Object id;
  final double radius;
  @override
  RenderProxyBox createRenderObject(BuildContext context) => _FlipBox(
    context.dependOnInheritedWidgetOfExactType<_FlipScope>()!.owner,
    id,
    radius,
  );
  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderProxyBox renderObject,
  ) {
    (renderObject as _FlipBox).bind(
      context.dependOnInheritedWidgetOfExactType<_FlipScope>()!.owner,
      radius,
    );
  }
}

/// Invert before the first paint, including sliver offset corrections. Clip
/// the uniformly scaled final child instead of stretching its pixels.
class _FlipBox extends RenderProxyBox {
  _FlipBox(this._group, this.id, this.radius);
  _FlipLayoutSwitcherState _group;
  final Object id;
  double radius;
  Rect? painted;
  double? paintedRadius;
  void bind(_FlipLayoutSwitcherState group, double nextRadius) {
    if (attached) _group._boxes.remove(this);
    _group = group;
    if (attached) _group._boxes.add(this);
    radius = nextRadius;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _group._boxes.add(this);
  }

  @override
  void detach() {
    _group._boxes.remove(this);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final first = _group._starts[id];
    if (first == null || size.isEmpty) {
      painted = null;
      paintedRadius = null;
      super.paint(context, offset);
      return;
    }
    final delay =
        (first.$3 *
                WowDesignTokens.layoutStagger.inMicroseconds /
                _group._ticker.duration!.inMicroseconds)
            .clamp(0.0, .8);
    final progress = WowDesignTokens.outQuintEnter.transform(
      ((_group._ticker.value - delay) / (1 - delay)).clamp(0.0, 1.0),
    );
    final end = localToGlobal(Offset.zero) & size;
    final rect = painted = Rect.lerp(first.$1, end, progress)!;
    final r = paintedRadius = first.$2 + (radius - first.$2) * progress;
    final local = rect.shift(-end.topLeft);
    final scale = applyBoxFit(BoxFit.cover, size, local.size).source;
    final zoom = local.width / scale.width;
    final delta = local.center - size.center(Offset.zero) * zoom;
    final clip = RRect.fromRectAndRadius(local, Radius.circular(r));
    context.pushClipRRect(needsCompositing, offset, local, clip, (
      context,
      offset,
    ) {
      // XY translation and uniform XY scale only. The Z axis is untouched.
      final planar = Matrix4.diagonal3Values(zoom, zoom, 1)
        ..setTranslationRaw(delta.dx, delta.dy, 0);
      context.pushTransform(needsCompositing, offset, planar, super.paint);
    });
  }
}
