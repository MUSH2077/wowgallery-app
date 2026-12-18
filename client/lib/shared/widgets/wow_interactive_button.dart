import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Non-intrusive physical spring press scale that listens to pointer events
/// without competing in the gesture arena (safe with InkWell, long-press, etc.).
class WowPressScale extends StatefulWidget {
  const WowPressScale({
    required this.child,
    this.enabled = true,
    this.pressedScale = 0.93,
    super.key,
  });

  final Widget child;
  final bool enabled;
  final double pressedScale;

  @override
  State<WowPressScale> createState() => _WowPressScaleState();
}

class _WowPressScaleState extends State<WowPressScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 95),
    reverseDuration: const Duration(milliseconds: 240),
  );

  late final Animation<double> _curved = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInBack,
  );

  bool _pressed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _setPressed(bool value) {
    if (_pressed == value) return;
    _pressed = value;
    if (!widget.enabled || MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 0;
      return;
    }
    if (value) {
      unawaited(_controller.forward());
    } else {
      unawaited(_controller.reverse());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedBuilder(
        animation: _curved,
        child: widget.child,
        builder: (context, child) {
          final scale = lerpDouble(1.0, widget.pressedScale, _curved.value)!;
          return Transform.scale(scale: scale, child: child);
        },
      ),
    );
  }
}

/// Reusable 8-particle radial burst painter with a subtle expanding ring halo.
class WowParticleBurstPainter extends CustomPainter {
  const WowParticleBurstPainter({
    required this.progress,
    required this.color,
    this.ring = false,
  });

  final double progress;
  final Color color;
  final bool ring;

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.clamp(0.0, 1.0);
    if (t <= 0 || t >= 1) return;
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = math.min(size.width, size.height) * 0.56;
    final eased = Curves.easeOutCubic.transform(t);
    final alpha = (1.0 - t).clamp(0.0, 1.0);

    if (ring && t < 0.72) {
      final ringT = Curves.easeOutCubic.transform((t / 0.72).clamp(0.0, 1.0));
      final ringPaint = Paint()
        ..color = color.withValues(alpha: (1.0 - ringT) * 0.42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = lerpDouble(2.4, 0.7, ringT)!;
      canvas.drawCircle(
        center,
        lerpDouble(maxRadius * 0.28, maxRadius * 0.92, ringT)!,
        ringPaint,
      );
    }

    final paint = Paint()..color = color.withValues(alpha: alpha * 0.9);
    const count = 8;
    for (var i = 0; i < count; i++) {
      final angle = (math.pi * 2 / count) * i - math.pi / 2;
      final distance = 10 + (maxRadius - 10) * eased;
      final dotRadius = (2.6 * (1.0 - eased * 0.55)).clamp(0.8, 2.6);
      canvas.drawCircle(
        center + Offset(math.cos(angle) * distance, math.sin(angle) * distance),
        dotRadius,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(WowParticleBurstPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.ring != ring;
}

/// Triggers a lively pop + optional radial particle burst, spin, or micro-lift
/// when [active] transitions from false to true.
class WowActivationBurst extends StatefulWidget {
  const WowActivationBurst({
    required this.active,
    required this.color,
    required this.child,
    this.particles = true,
    this.rotateRadians = 0,
    this.liftDy = 0,
    this.burstExtent = 44,
    super.key,
  });

  final bool active;
  final Color color;
  final Widget child;
  final bool particles;
  final double rotateRadians;
  final double liftDy;
  final double burstExtent;

  @override
  State<WowActivationBurst> createState() => _WowActivationBurstState();
}

class _WowActivationBurstState extends State<WowActivationBurst>
    with TickerProviderStateMixin {
  late final AnimationController _activateController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  late final AnimationController _deactivateController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );

  @override
  void didUpdateWidget(WowActivationBurst oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    if (widget.active) {
      unawaited(HapticFeedback.lightImpact());
      _deactivateController.value = 0;
      unawaited(_activateController.forward(from: 0));
    } else {
      unawaited(HapticFeedback.selectionClick());
      _activateController.value = 0;
      unawaited(_deactivateController.forward(from: 0));
    }
  }

  @override
  void dispose() {
    _activateController.dispose();
    _deactivateController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return AnimatedBuilder(
      animation: Listenable.merge([_activateController, _deactivateController]),
      child: widget.child,
      builder: (context, child) {
        var scale = 1.0;
        var angle = 0.0;
        var dy = 0.0;
        final at = _activateController.value;
        final dt = _deactivateController.value;
        if (at > 0 && at < 1) {
          scale = at < 0.38
              ? lerpDouble(1.0, 1.24, Curves.easeOutCubic.transform(at / 0.38))!
              : lerpDouble(
                  1.24,
                  1.0,
                  Curves.easeOutBack.transform((at - 0.38) / 0.62),
                )!;
          if (widget.rotateRadians != 0) {
            final spin = Curves.easeOutBack.transform(
              (at / 0.72).clamp(0.0, 1.0),
            );
            angle = widget.rotateRadians * (1.0 - spin);
          }
          if (widget.liftDy != 0) {
            final lift = math.sin(math.pi * (at / 0.65).clamp(0.0, 1.0));
            dy = widget.liftDy * lift;
          }
        } else if (dt > 0 && dt < 1) {
          scale = dt < 0.5
              ? lerpDouble(1.0, 0.88, dt / 0.5)!
              : lerpDouble(0.88, 1.0, (dt - 0.5) / 0.5)!;
        }

        Widget transformed = child!;
        if (dy != 0) {
          transformed = Transform.translate(
            offset: Offset(0, dy),
            child: transformed,
          );
        }
        if (angle != 0) {
          transformed = Transform.rotate(angle: angle, child: transformed);
        }
        if (scale != 1.0) {
          transformed = Transform.scale(scale: scale, child: transformed);
        }

        if (!widget.particles || at <= 0 || at >= 1) return transformed;
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            IgnorePointer(
              child: SizedBox.square(
                dimension: widget.burstExtent,
                child: CustomPaint(
                  painter: WowParticleBurstPainter(
                    progress: at,
                    color: widget.color,
                    ring: true,
                  ),
                ),
              ),
            ),
            transformed,
          ],
        );
      },
    );
  }
}

/// Icon button for copy actions that morphs into a brief confirmation checkmark.
class WowCopyActionButton extends StatefulWidget {
  const WowCopyActionButton({
    required this.tooltip,
    required this.onPressed,
    this.icon = Icons.copy_rounded,
    this.style,
    super.key,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final IconData icon;
  final ButtonStyle? style;

  @override
  State<WowCopyActionButton> createState() => _WowCopyActionButtonState();
}

class _WowCopyActionButtonState extends State<WowCopyActionButton> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _handleTap() {
    widget.onPressed?.call();
    if (widget.onPressed == null) return;
    unawaited(HapticFeedback.selectionClick());
    if (MediaQuery.disableAnimationsOf(context)) return;
    _resetTimer?.cancel();
    setState(() => _copied = true);
    _resetTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final scheme = Theme.of(context).colorScheme;
    final successColor = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF34D399)
        : const Color(0xFF059669);

    return WowPressScale(
      enabled: widget.onPressed != null,
      child: IconButton(
        tooltip: widget.tooltip,
        style: widget.style,
        onPressed: widget.onPressed == null ? null : _handleTap,
        icon: AnimatedSwitcher(
          duration: disableAnim
              ? Duration.zero
              : const Duration(milliseconds: 200),
          transitionBuilder: (child, anim) => ScaleTransition(
            scale: CurvedAnimation(parent: anim, curve: Curves.easeOutBack),
            child: FadeTransition(opacity: anim, child: child),
          ),
          child: _copied
              ? Icon(
                  Icons.check_rounded,
                  key: const ValueKey('copied'),
                  color: successColor,
                  size: 20,
                )
              : Icon(
                  widget.icon,
                  key: const ValueKey('copy'),
                  color: scheme.onSurfaceVariant,
                  size: 20,
                ),
        ),
      ),
    );
  }
}
