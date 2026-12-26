import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import '../../core/design_tokens.dart';
import '../../core/haptics.dart';

/// Keeps the preview local while dragging and coasting. Only a completed
/// interaction seeks the underlying player. A new target cancels stale motion.
class InertialScrub extends StatefulWidget {
  const InertialScrub({
    super.key,
    required this.enabled,
    required this.target,
    required this.onPreview,
    required this.onCommit,
    required this.onCancel,
    required this.tick,
    required this.child,
    this.inset = 0,
    this.onStart,
  });
  final bool enabled;
  final Object target;
  final double inset;
  final VoidCallback? onStart;
  final ValueChanged<double> onPreview, onCommit;
  final VoidCallback onCancel;
  final int Function(double) tick;
  final Widget child;
  @override
  State<InertialScrub> createState() => _InertialScrubState();
}

class _InertialScrubState extends State<InertialScrub>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController.unbounded(vsync: this)
    ..addListener(_step);
  VelocityTracker? _tracker;
  int? _tick;
  double _width = 1, _overshoot = 0, _value = 0;
  bool _spring = false;
  bool get _reduced => MediaQuery.disableAnimationsOf(context);
  void _step() {
    if (_reduced) {
      _motion.stop();
      _finish();
      return;
    }
    final x = _motion.value;
    _show(x);
    if (!_spring && (x < 0 || x > 1)) {
      _bounce();
    }
  }

  void _show(double x) {
    _value = x.clamp(0.0, 1.0);
    final mark = widget.tick(_value);
    if (mark != _tick && _tick != null) unawaited(WowHaptics.selectionClick());
    _tick = mark;
    final overshoot = _reduced
        ? 0.0
        : ((x - _value) * _width * .4).clamp(-24.0, 24.0);
    if (overshoot != _overshoot) setState(() => _overshoot = overshoot);
    widget.onPreview(_value);
  }

  void _start(Offset local, Duration? stamp, PointerDeviceKind? kind) {
    _motion.stop();
    _tick = null;
    _tracker = VelocityTracker.withKind(kind ?? PointerDeviceKind.touch);
    widget.onStart?.call();
    _move(local, stamp);
  }

  void _move(Offset local, Duration? stamp) {
    if (_tracker == null) return;
    if (stamp != null) _tracker!.addPosition(stamp, local);
    _show((local.dx - widget.inset) / _width);
  }

  void _finish() {
    if (!mounted || !widget.enabled || _tick == null) return;
    _tick = null;
    _tracker = null;
    if (_overshoot != 0) setState(() => _overshoot = 0);
    widget.onCommit(_value);
  }

  void _bounce() {
    _spring = true;
    final from = _value + _overshoot / (_width * .4);
    _motion
        .animateWith(
          SpringSimulation(
            WowDesignTokens.standardSpring,
            from,
            _value,
            0,
            snapToEnd: true,
          ),
        )
        .then((_) => _finish());
  }

  void _release(DragEndDetails d) {
    if (_tracker == null) return;
    final tracked = _tracker!.getVelocity().pixelsPerSecond.dx;
    _tracker = null;
    final speed = (tracked == 0 ? d.primaryVelocity ?? 0 : tracked).clamp(
      -2400.0,
      2400.0,
    );
    if (_reduced) {
      _finish();
      return;
    }
    if (_overshoot != 0) {
      _bounce();
      return;
    }
    if (speed.abs() < 160) {
      _finish();
      return;
    }
    _spring = false;
    _motion
        .animateWith(
          FrictionSimulation(
            .0001,
            _value,
            speed / _width,
            tolerance: const Tolerance(velocity: .025),
          ),
        )
        .then((_) => _finish());
  }

  void _cancel() {
    _motion.stop();
    _tracker = null;
    if (_tick == null) return;
    _tick = null;
    setState(() => _overshoot = 0);
    widget.onCancel();
  }

  @override
  void didUpdateWidget(InertialScrub old) {
    super.didUpdateWidget(old);
    if (widget.target != old.target || !widget.enabled) {
      if (_tick != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _tick == null) widget.onCancel();
        });
      }
      _motion.stop();
      _tick = null;
      _tracker = null;
      _overshoot = 0;
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _width = (constraints.maxWidth - 2 * widget.inset).clamp(
        1.0,
        double.infinity,
      );
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onTapDown: !widget.enabled
            ? null
            : (d) => _start(d.localPosition, null, d.kind),
        onTapCancel: !widget.enabled ? null : _cancel,
        onTapUp: !widget.enabled
            ? null
            : (d) {
                _move(d.localPosition, null);
                _finish();
              },
        onHorizontalDragStart: !widget.enabled
            ? null
            : (d) => _start(d.localPosition, d.sourceTimeStamp, d.kind),
        onHorizontalDragUpdate: !widget.enabled
            ? null
            : (d) => _move(d.localPosition, d.sourceTimeStamp),
        onHorizontalDragEnd: !widget.enabled ? null : _release,
        onHorizontalDragCancel: !widget.enabled
            ? null
            : () {
                if (_tracker != null) _cancel();
              },
        child: Transform.translate(
          offset: Offset(_overshoot, 0),
          child: AbsorbPointer(child: widget.child),
        ),
      );
    },
  );
}
