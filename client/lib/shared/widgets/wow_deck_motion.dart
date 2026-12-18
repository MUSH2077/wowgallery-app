import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';

const double kCapsuleCardSize = 38.0;

class CapsuleSlotGeometry {
  const CapsuleSlotGeometry({required this.offset, required this.angle});
  final Offset offset;
  final double angle;
}

/// Shared fanned slot geometry for both the selection capsule and the
/// layered dealing transition so every card launches from and lands back into
/// its exact sub-pixel slot.
///
/// [slot] `0` is the capsule bottom layer (preview top card) and
/// `count - 1` is the capsule top layer (preview deepest visible card).
CapsuleSlotGeometry capsuleSlotGeometry(int slot, int count) {
  if (count <= 1) {
    return const CapsuleSlotGeometry(offset: Offset.zero, angle: 0.0);
  }
  final clamped = slot.clamp(0, count - 1);
  if (count == 2) {
    const offsets = [Offset(-4.5, 1.5), Offset(4.5, -0.5)];
    const angles = [-0.11, 0.11];
    return CapsuleSlotGeometry(
      offset: offsets[clamped],
      angle: angles[clamped],
    );
  }
  const offsets = [Offset(-5.5, 2.0), Offset(0.0, 0.5), Offset(5.5, -1.0)];
  const angles = [-0.14, 0.0, 0.14];
  return CapsuleSlotGeometry(
    offset: offsets[clamped.clamp(0, 2)],
    angle: angles[clamped.clamp(0, 2)],
  );
}

class DeckDealPose {
  const DeckDealPose({
    required this.rawProgress,
    required this.curvedProgress,
    required this.rect,
    required this.scale,
    required this.angle,
    required this.borderRadius,
    required this.borderWidth,
    required this.borderAlpha,
    required this.shadowBlur,
    required this.shadowOffsetY,
    required this.shadowAlpha,
    required this.opacity,
    required this.zOrder,
  });

  final double rawProgress;
  final double curvedProgress;
  final Rect rect;
  final double scale;
  final double angle;
  final double borderRadius;
  final double borderWidth;
  final double borderAlpha;
  final double shadowBlur;
  final double shadowOffsetY;
  final double shadowAlpha;
  final double opacity;
  final double zOrder;
}

const Curve wowDeckDealEasing = Cubic(0.22, 0.82, 0.26, 1.0);

/// Computes the layered dealing pose for a card at [depth] (`0` = preview top,
/// `visibleCapsuleCount - 1` = preview bottom / capsule top).
///
/// On open (`masterT: 0 -> 1`):
/// - Capsule top (`depth = visibleCapsuleCount - 1`) deals FIRST onto preview bottom.
/// - Capsule bottom (`depth = 0`) deals LAST onto preview top.
///
/// On close (`masterT: 1 -> 0`):
/// - Preview top (`depth = 0`) folds FIRST into capsule bottom.
/// - Preview bottom (`depth = visibleCapsuleCount - 1`) folds LAST onto capsule top.
DeckDealPose computeDeckDealPose({
  required double masterT,
  required bool closing,
  required bool singleQuickMode,
  required int depth,
  required double pageDelta,
  required int visibleCapsuleCount,
  required Rect capsuleAnchorRect,
  required Rect settledPreviewRect,
  required double settledScale,
  required double settledAngle,
  required double settledOpacity,
}) {
  final t = masterT.clamp(0.0, 1.0);
  final safeCount = visibleCapsuleCount.clamp(1, 3);
  final maxSlot = safeCount - 1;

  if (singleQuickMode) {
    final start = closing ? 0.0 : ((depth - 1) * .12).clamp(0.0, .36);
    final raw = ((t - start) / (1 - start)).clamp(0.0, 1.0);
    final p = closing
        ? 1.0 - wowDeckDealEasing.transform(1.0 - raw)
        : wowDeckDealEasing.transform(raw);
    final rect = Rect.lerp(capsuleAnchorRect, settledPreviewRect, p)!;
    final lift = math.sin(p * math.pi);
    return DeckDealPose(
      rawProgress: t,
      curvedProgress: p,
      rect: rect,
      scale: lerpDouble(1.0, settledScale, p)!,
      angle: lerpDouble(0.0, settledAngle, p)!,
      borderRadius: lerpDouble(10.0, WowDesignTokens.dialogRadius, p)!,
      borderWidth: 1.0,
      borderAlpha: lerpDouble(0.35, 0.18, p)!,
      shadowBlur: lerpDouble(10.0, 26.0, p)! + lift * 8.0,
      shadowOffsetY: lerpDouble(4.0, 12.0, p)! + lift * 5.0,
      shadowAlpha: 0.34 * p * (1.0 - pageDelta.abs().clamp(0.0, 1.0) * 0.55),
      opacity: (settledOpacity * (depth > 0 ? p : 1)).clamp(0.0, 1.0),
      zOrder: 100.0 - pageDelta,
    );
  }

  // Steady-state deck interaction (horizontal swiping once settled at t == 1).
  if (!closing && t >= 0.999) {
    return DeckDealPose(
      rawProgress: 1.0,
      curvedProgress: 1.0,
      rect: settledPreviewRect,
      scale: settledScale,
      angle: settledAngle,
      borderRadius: WowDesignTokens.dialogRadius,
      borderWidth: 1.0,
      borderAlpha: 0.18,
      shadowBlur: 26.0,
      shadowOffsetY: 12.0,
      shadowAlpha: 0.34 * (1.0 - pageDelta.abs().clamp(0.0, 1.0) * 0.55),
      opacity: settledOpacity.clamp(0.0, 1.0),
      zOrder: 100.0 - pageDelta,
    );
  }

  final isCapsuleCard = depth >= 0 && depth < safeCount;
  final clampedDepth = depth.clamp(0, maxSlot);
  final dealOrder = maxSlot - clampedDepth;
  final step = maxSlot == 0 ? 0.0 : (maxSlot == 1 ? 0.20 : 0.16);
  final span = 1.0 - maxSlot * step;
  final startT = dealOrder * step;
  final rawP = ((t - startT) / span).clamp(0.0, 1.0);
  final p = closing
      ? 1.0 - wowDeckDealEasing.transform(1.0 - rawP)
      : wowDeckDealEasing.transform(rawP);

  final slot = capsuleSlotGeometry(clampedDepth, safeCount);
  final startCenter = capsuleAnchorRect.center + slot.offset;
  final endCenter = settledPreviewRect.center;
  final mid = Offset.lerp(startCenter, endCenter, 0.5)!;

  final double fanSwing;
  if (safeCount == 1) {
    fanSwing = 0.0;
  } else if (clampedDepth == maxSlot) {
    fanSwing = 1.0; // Capsule top sweeps gently right as it deals first.
  } else if (clampedDepth == 0) {
    fanSwing = -0.78; // Capsule bottom sweeps gently left to crown preview top.
  } else {
    fanSwing = 0.18;
  }
  final arcCtrl =
      mid + Offset(fanSwing * 40.0, -24.0 - (maxSlot - clampedDepth) * 14.0);
  final oneMinusP = 1.0 - p;
  final liveCenter = Offset(
    oneMinusP * oneMinusP * startCenter.dx +
        2.0 * oneMinusP * p * arcCtrl.dx +
        p * p * endCenter.dx,
    oneMinusP * oneMinusP * startCenter.dy +
        2.0 * oneMinusP * p * arcCtrl.dy +
        p * p * endCenter.dy,
  );
  final liveWidth = lerpDouble(kCapsuleCardSize, settledPreviewRect.width, p)!;
  final liveHeight = lerpDouble(
    kCapsuleCardSize,
    settledPreviewRect.height,
    p,
  )!;
  final liveRect = Rect.fromCenter(
    center: liveCenter,
    width: liveWidth,
    height: liveHeight,
  );

  final flightBell = math.sin(p * math.pi);
  final liveScale = lerpDouble(1.0, settledScale, p)! + flightBell * 0.032;
  final bankAngle = fanSwing * 0.065 * flightBell;
  final liveAngle = lerpDouble(slot.angle, settledAngle, p)! + bankAngle;

  final double liveOpacity;
  if (isCapsuleCard) {
    liveOpacity = lerpDouble(1.0, settledOpacity, p)!.clamp(0.0, 1.0);
  } else if (depth >= safeCount) {
    // Cards deeper than the 3 capsule slots emerge softly behind the bottom card.
    final emerge = ((p - 0.15) / 0.85).clamp(0.0, 1.0);
    liveOpacity = (settledOpacity * emerge).clamp(0.0, 1.0);
  } else {
    liveOpacity = (settledOpacity * p).clamp(0.0, 1.0);
  }

  // Dynamic Z-order flips only while cards are separated in screen space:
  // - On open: switch from capsule pile (-100+depth) to deck pile (100-depth)
  //   as soon as the card launches (earlier cards are already halfway up).
  // - On close: switch from deck pile (100-depth) to capsule pile (-100+depth)
  //   at mid-flight (rawP < 0.50) after clearing the deck so later cards always
  //   land cleanly on top of earlier cards in the capsule.
  final double zOrder;
  if (depth >= safeCount) {
    zOrder = 80.0 - depth;
  } else if (depth < 0) {
    zOrder = 100.0 - pageDelta;
  } else {
    final inCapsuleLayer = closing ? rawP < 0.50 : rawP <= 0.02;
    zOrder = inCapsuleLayer ? -100.0 + depth : 100.0 - depth;
  }

  return DeckDealPose(
    rawProgress: rawP,
    curvedProgress: p,
    rect: liveRect,
    scale: liveScale,
    angle: liveAngle,
    borderRadius: lerpDouble(8.0, WowDesignTokens.dialogRadius, p)!,
    borderWidth: lerpDouble(1.5, 1.0, p)!,
    borderAlpha: lerpDouble(0.90, 0.18, p)!,
    shadowBlur: lerpDouble(6.0, 26.0, p)! + flightBell * 10.0,
    shadowOffsetY: lerpDouble(2.0, 12.0, p)! + flightBell * 6.0,
    shadowAlpha: lerpDouble(
      0.24,
      0.34 * (1.0 - pageDelta.abs().clamp(0.0, 1.0) * 0.55),
      p,
    )!,
    opacity: liveOpacity,
    zOrder: zOrder,
  );
}

/// Interpolates a page from the paper edge of a multi-page work's cover.
DeckDealPose computeMultiPageDrillPose({
  required double progress,
  required int depth,
  required Rect coverRect,
  required DeckDealPose settled,
  bool fromPaperEdge = true,
}) {
  final stagger = ((depth - 1) * .10).clamp(0.0, .30);
  final t = ((progress - stagger) / (1 - stagger)).clamp(0.0, 1.0);
  final p = wowDeckDealEasing.transform(t);
  final edge = fromPaperEdge ? 5.0 * depth.clamp(0, 2) : 0.0;
  return DeckDealPose(
    rawProgress: settled.rawProgress,
    curvedProgress: settled.curvedProgress,
    rect: Rect.lerp(coverRect.shift(Offset(edge, -edge)), settled.rect, p)!,
    scale: lerpDouble(1 - edge * .007, settled.scale, p)!,
    angle: lerpDouble(edge * .0052, settled.angle, p)!,
    borderRadius: settled.borderRadius,
    borderWidth: settled.borderWidth,
    borderAlpha: settled.borderAlpha,
    shadowBlur: settled.shadowBlur,
    shadowOffsetY: settled.shadowOffsetY,
    shadowAlpha: settled.shadowAlpha * p,
    opacity: settled.opacity * p,
    zOrder: settled.zOrder,
  );
}
