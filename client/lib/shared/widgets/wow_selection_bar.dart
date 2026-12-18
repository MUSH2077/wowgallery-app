import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'wow_deck_motion.dart';

/// Visible selection bars request that the floating primary navigation yield.
final workSelectionBarDepth = ValueNotifier<int>(0);

/// Requests the primary navigation to yield for the life of the mounted bar.
class WowSelectionNavigation extends StatefulWidget {
  const WowSelectionNavigation({required this.child, super.key});

  final Widget child;

  @override
  State<WowSelectionNavigation> createState() => _WowSelectionNavigationState();
}

class _WowSelectionNavigationState extends State<WowSelectionNavigation> {
  void _report(int delta) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      workSelectionBarDepth.value = math.max(
        0,
        workSelectionBarDepth.value + delta,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    _report(1);
  }

  @override
  void dispose() {
    _report(-1);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class WowSelectionAction {
  const WowSelectionAction({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.destructive = false,
    this.busy = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool destructive;
  final bool busy;
}

/// The floating batch controls shared by record selection hosts. Hosts own
/// their selection scope, permission checks, preview, and async actions.
class WowSelectionBar extends StatelessWidget {
  const WowSelectionBar({
    required this.previewKey,
    required this.closeKey,
    required this.capsuleKey,
    required this.capsule,
    required this.actions,
    required this.onOpenPreview,
    required this.onClear,
    this.capsulePulse = const AlwaysStoppedAnimation<double>(0),
    this.previewLabel,
    this.selectAllTooltip,
    this.onSelectAll,
    this.primaryAction,
    super.key,
  });

  final Key previewKey, closeKey;
  final GlobalKey capsuleKey;
  final Widget capsule;
  final Widget? primaryAction;
  final List<WowSelectionAction> actions;
  final VoidCallback? onOpenPreview, onClear, onSelectAll;
  final Animation<double> capsulePulse;
  final String? previewLabel, selectAllTooltip;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: WowDesignTokens.glassBlur,
              sigmaY: WowDesignTokens.glassBlur,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.glassFill,
                borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
                border: Border.all(color: tokens.glassBorder),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.22),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: SizedBox(
                height: 64,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WowDesignTokens.space12,
                    vertical: WowDesignTokens.space4,
                  ),
                  child: Row(
                    children: [
                      Semantics(
                        button: true,
                        label: previewLabel ?? ht('hSelectionPreviewStack'),
                        child: GestureDetector(
                          key: previewKey,
                          onTap: onOpenPreview,
                          onVerticalDragEnd: onOpenPreview == null
                              ? null
                              : (details) {
                                  if ((details.primaryVelocity ?? 0) < -180) {
                                    onOpenPreview!();
                                  }
                                },
                          child: AnimatedBuilder(
                            animation: capsulePulse,
                            builder: (context, child) => Transform.scale(
                              scale:
                                  1 +
                                  .12 * math.sin(capsulePulse.value * math.pi),
                              child: child,
                            ),
                            child: KeyedSubtree(
                              key: capsuleKey,
                              child: capsule,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: WowDesignTokens.space8),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (primaryAction != null) primaryAction!,
                              for (final action in actions)
                                TextButton.icon(
                                  onPressed: action.onPressed,
                                  icon: action.busy
                                      ? const SizedBox.square(
                                          dimension: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : Icon(action.icon, size: 18),
                                  label: Text(action.label),
                                  style: TextButton.styleFrom(
                                    foregroundColor: action.destructive
                                        ? scheme.error
                                        : null,
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (onSelectAll != null || selectAllTooltip != null)
                        IconButton(
                          tooltip:
                              selectAllTooltip ?? ht('hLibrarySelectLoaded'),
                          visualDensity: VisualDensity.compact,
                          onPressed: onSelectAll,
                          icon: const Icon(Icons.select_all_rounded),
                        ),
                      IconButton(
                        key: closeKey,
                        tooltip: ht('hClose222'),
                        visualDensity: VisualDensity.compact,
                        onPressed: onClear,
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WowSelectionCards extends StatelessWidget {
  const WowSelectionCards({
    required this.count,
    required this.thumbnailBuilder,
    this.anchorIndex = 0,
    this.hideThumbnails = false,
    super.key,
  });

  final int count;
  final IndexedWidgetBuilder thumbnailBuilder;
  final int anchorIndex;
  final bool hideThumbnails;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final start = count == 0 ? 0 : anchorIndex.clamp(0, count - 1);
    final visible = math.min(3, count - start);
    // Ordered so preview[0] (preview top) sits at capsule bottom and
    // preview.last (preview deepest visible card) sits at capsule top.

    return SizedBox(
      width: 66,
      height: 48,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Visibility(
            visible: !hideThumbnails,
            maintainState: true,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                for (var i = 0; i < visible; i++)
                  () {
                    final slot = capsuleSlotGeometry(i, visible);
                    return Transform.translate(
                      key: ValueKey(start + i),
                      offset: slot.offset,
                      child: Transform.rotate(
                        angle: slot.angle,
                        child: Container(
                          width: kCapsuleCardSize,
                          height: kCapsuleCardSize,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.9),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.25),
                                blurRadius: 6,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: thumbnailBuilder(context, start + i),
                        ),
                      ),
                    );
                  }(),
              ],
            ),
          ),
          if (hideThumbnails || count == 0)
            // Subtle cradle visible while cards are actively flying in/out.
            Container(
              width: kCapsuleCardSize,
              height: kCapsuleCardSize,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.45),
                  width: 1.2,
                ),
              ),
            ),
          Positioned(
            right: 0,
            top: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
                border: Border.all(color: scheme.surface, width: 1.5),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: scheme.onPrimary,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Paints one already measured flight in the overlay's coordinate space.
class WowSelectionCardFlight extends StatelessWidget {
  const WowSelectionCardFlight({
    required this.cardRect,
    required this.capsuleCenter,
    required this.capsuleAngle,
    required this.selected,
    required this.controller,
    required this.thumbnail,
    super.key,
  });

  final Rect cardRect;
  final Offset capsuleCenter;
  final double capsuleAngle;
  final bool selected;
  final Animation<double> controller;
  final Widget thumbnail;

  @override
  Widget build(BuildContext context) {
    final cardSize = Size(
      math.max(kCapsuleCardSize, cardRect.width),
      math.max(kCapsuleCardSize, cardRect.height),
    );
    // Direction and lateral arc follow the card's original position relative
    // to the capsule so cards sweep naturally in from / out to their slot.
    final delta = cardRect.center - capsuleCenter;
    final startCenter = selected ? cardRect.center : capsuleCenter;
    final endCenter = selected ? capsuleCenter : cardRect.center;
    final mid = Offset.lerp(startCenter, endCenter, 0.5)!;
    final arcCtrl =
        mid +
        Offset(
          delta.dx.clamp(-140.0, 140.0) * 0.22,
          -math.max(38.0, delta.dy.abs() * 0.14),
        );

    return AnimatedBuilder(
      animation: controller,
      child: RepaintBoundary(child: thumbnail),
      builder: (context, child) {
        final raw = controller.value.clamp(0.0, 1.0);
        final p = wowDeckDealEasing.transform(raw);
        final oneMinusP = 1.0 - p;
        final liveCenter = Offset(
          oneMinusP * oneMinusP * startCenter.dx +
              2.0 * oneMinusP * p * arcCtrl.dx +
              p * p * endCenter.dx,
          oneMinusP * oneMinusP * startCenter.dy +
              2.0 * oneMinusP * p * arcCtrl.dy +
              p * p * endCenter.dy,
        );
        final targetW = selected
            ? lerpDouble(cardSize.width, kCapsuleCardSize, p)!
            : lerpDouble(kCapsuleCardSize, cardSize.width, p)!;
        final targetH = selected
            ? lerpDouble(cardSize.height, kCapsuleCardSize, p)!
            : lerpDouble(kCapsuleCardSize, cardSize.height, p)!;
        final gpuScale = math
            .max(targetW / cardSize.width, targetH / cardSize.height)
            .clamp(0.01, 4.0);
        final clipW = (targetW / gpuScale).clamp(1.0, cardSize.width);
        final clipH = (targetH / gpuScale).clamp(1.0, cardSize.height);
        final radius =
            (selected ? lerpDouble(12.0, 8.0, p)! : lerpDouble(8.0, 12.0, p)!) /
            gpuScale;
        final borderAlpha = selected ? 0.9 * p : 0.9 * (1.0 - p);
        final borderStroke = 1.5 / gpuScale;
        final angle = selected ? capsuleAngle * p : capsuleAngle * (1.0 - p);
        final fade = (1.0 - math.max(0.0, (raw - 0.84) / 0.16)).clamp(0.0, 1.0);
        final tx = liveCenter.dx - cardSize.width / 2;
        final ty = liveCenter.dy - cardSize.height / 2;

        return Positioned(
          left: 0,
          top: 0,
          width: cardSize.width,
          height: cardSize.height,
          child: Transform.translate(
            offset: Offset(tx, ty),
            child: Transform.rotate(
              angle: angle,
              child: Transform.scale(
                scale: gpuScale,
                child: Opacity(
                  opacity: fade,
                  child: CustomPaint(
                    foregroundPainter: WowDeckCardBorderPainter(
                      width: clipW,
                      height: clipH,
                      radius: radius,
                      strokeWidth: borderStroke,
                      alpha: borderAlpha,
                    ),
                    child: ClipRRect(
                      clipper: WowDeckCardMorphClipper(
                        width: clipW,
                        height: clipH,
                        radius: radius,
                      ),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class WowDeckCardMorphClipper extends CustomClipper<RRect> {
  const WowDeckCardMorphClipper({
    required this.width,
    required this.height,
    required this.radius,
  });

  final double width;
  final double height;
  final double radius;

  @override
  RRect getClip(Size size) {
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: width,
      height: height,
    );
    return RRect.fromRectAndRadius(rect, Radius.circular(radius));
  }

  @override
  bool shouldReclip(WowDeckCardMorphClipper oldClipper) =>
      oldClipper.width != width ||
      oldClipper.height != height ||
      oldClipper.radius != radius;
}

class WowDeckCardBorderPainter extends CustomPainter {
  const WowDeckCardBorderPainter({
    required this.width,
    required this.height,
    required this.radius,
    required this.strokeWidth,
    required this.alpha,
  });

  final double width;
  final double height;
  final double radius;
  final double strokeWidth;
  final double alpha;

  @override
  void paint(Canvas canvas, Size size) {
    if (alpha <= 0.01 || strokeWidth <= 0) return;
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: width,
      height: height,
    );
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = Colors.white.withValues(alpha: alpha.clamp(0.0, 1.0));
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(WowDeckCardBorderPainter oldDelegate) =>
      oldDelegate.width != width ||
      oldDelegate.height != height ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.alpha != alpha;
}
