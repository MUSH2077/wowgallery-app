import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';

/// Bidirectional 2D route transition enforcing symmetric enter & return motion.
/// Respects reduced-motion accessibility settings and avoids jarring reverse pops.
PageRouteBuilder<T> wowBidirectionalRoute<T>({
  required WidgetBuilder builder,
  bool reducedMotion = false,
  Duration enterDuration = WowDesignTokens.standardMotion,
  Duration exitDuration = WowDesignTokens.standardReverseMotion,
  bool useScale = true,
}) {
  return PageRouteBuilder<T>(
    transitionDuration: reducedMotion ? Duration.zero : enterDuration,
    reverseTransitionDuration: reducedMotion ? Duration.zero : exitDuration,
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder: (context, animation, _, child) {
      if (reducedMotion || MediaQuery.disableAnimationsOf(context)) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: WowDesignTokens.symmetricEnterCurve,
        reverseCurve: WowDesignTokens.symmetricExitCurve,
      );
      if (!useScale) {
        return FadeTransition(opacity: curved, child: child);
      }
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Launcher-style direct-manipulation wrapper:
/// When [editing] is true, gently wobbles the child in 2D and displays a crisp
/// top-right circular red `×` delete button (zero modal menus required).
class WowJiggleDeleteBadge extends StatelessWidget {
  const WowJiggleDeleteBadge({
    super.key,
    required this.child,
    required this.editing,
    required this.jiggleAnimation,
    this.phase = 0.0,
    this.onDelete,
    this.deleteKey,
    this.badgeOffset = const Offset(4, -4),
  });

  final Widget child;
  final bool editing;
  final Animation<double> jiggleAnimation;
  final double phase;
  final VoidCallback? onDelete;
  final Key? deleteKey;
  final Offset badgeOffset;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final Widget body = editing && !reduced
        ? AnimatedBuilder(
            animation: jiggleAnimation,
            child: child,
            builder: (_, c) {
              final angle =
                  math.sin(jiggleAnimation.value * math.pi * 2 + phase) * 0.042;
              return Transform.rotate(angle: angle, child: c);
            },
          )
        : child;

    final padTop = math.max(0.0, -badgeOffset.dy);
    final padRight = math.max(0.0, badgeOffset.dx);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(
          padding: EdgeInsets.only(top: padTop, right: padRight),
          child: body,
        ),
        if (editing && onDelete != null)
          Positioned(
            right: 0,
            top: 0,
            child: GestureDetector(
              key: deleteKey,
              behavior: HitTestBehavior.opaque,
              onTap: onDelete,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: WowDesignTokens.of(context).danger,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.36),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.close_rounded,
                  size: 13,
                  color: Colors.white,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 2D particle disintegration / shatter burst played when a user confirms
/// deleting a circular orb or a declarative card UI element.
class WowShatterBurst extends StatefulWidget {
  const WowShatterBurst({
    super.key,
    required this.color,
    this.size = 64,
    this.onCompleted,
  });

  final Color color;
  final double size;
  final VoidCallback? onCompleted;

  @override
  State<WowShatterBurst> createState() => _WowShatterBurstState();
}

class _WowShatterBurstState extends State<WowShatterBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );
  late final List<_ShatterShard> _shards = _buildShards();

  List<_ShatterShard> _buildShards() {
    final rng = math.Random(widget.color.toARGB32() ^ 0x5A17);
    return List.generate(18, (i) {
      final angle = (i / 18.0) * math.pi * 2 + (rng.nextDouble() - 0.5) * 0.35;
      final speed = 26.0 + rng.nextDouble() * 44.0;
      final radius = 2.5 + rng.nextDouble() * 4.0;
      final spin = (rng.nextDouble() - 0.5) * 8.0;
      final square = rng.nextBool();
      return _ShatterShard(
        vx: math.cos(angle) * speed,
        vy: math.sin(angle) * speed - 12.0,
        radius: radius,
        spin: spin,
        square: square,
        shade: 0.72 + rng.nextDouble() * 0.28,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    _ctrl.forward().whenComplete(() {
      if (mounted) widget.onCompleted?.call();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (_, _) => CustomPaint(
            painter: _ShatterPainter(
              progress: Curves.easeOutCubic.transform(_ctrl.value),
              color: widget.color,
              shards: _shards,
            ),
          ),
        ),
      ),
    );
  }
}

class _ShatterShard {
  const _ShatterShard({
    required this.vx,
    required this.vy,
    required this.radius,
    required this.spin,
    required this.square,
    required this.shade,
  });

  final double vx;
  final double vy;
  final double radius;
  final double spin;
  final bool square;
  final double shade;
}

class _ShatterPainter extends CustomPainter {
  const _ShatterPainter({
    required this.progress,
    required this.color,
    required this.shards,
  });

  final double progress;
  final Color color;
  final List<_ShatterShard> shards;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final alpha = (1.0 - progress).clamp(0.0, 1.0);
    final paint = Paint()..style = PaintingStyle.fill;

    for (final s in shards) {
      final x = cx + s.vx * progress;
      final y = cy + s.vy * progress + 36.0 * progress * progress;
      final r = s.radius * (1.0 - progress * 0.55);
      if (r <= 0.2) continue;
      paint.color = color.withValues(alpha: alpha * s.shade);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(s.spin * progress);
      if (s.square) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset.zero, width: r * 2, height: r * 2),
            const Radius.circular(1.5),
          ),
          paint,
        );
      } else {
        canvas.drawCircle(Offset.zero, r, paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ShatterPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
