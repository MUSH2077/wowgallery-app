import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../../core/design_tokens.dart';

/// Interruptible 2D spring press feedback wrapper (T-13).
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
            onLongPress: widget.enabled ? widget.onLongPress : null,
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

/// Same-container 2D FLIP-style layout switcher for List <-> Grid <-> Masonry
/// transitions without offscreen `toImage()` snapshots or 3D transforms (T-13).
class FlipLayoutSwitcher extends StatelessWidget {
  const FlipLayoutSwitcher({
    super.key,
    required this.mode,
    required this.child,
    this.duration = WowDesignTokens.standardMotion,
  });

  final FlipViewMode mode;
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced) return child;
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: WowDesignTokens.emphasizedDecelerate,
      switchOutCurve: WowDesignTokens.standardEasing,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topCenter,
        children: [...previousChildren, if (currentChild != null) currentChild],
      ),
      transitionBuilder: (widget, animation) {
        final scale = Tween<double>(begin: 0.97, end: 1.0).animate(animation);
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: scale, child: widget),
        );
      },
      child: KeyedSubtree(key: ValueKey(mode), child: child),
    );
  }
}
