import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Device GPU rendering quality tier for 2D shaders & motion (T-11).
enum VisualQualityTier {
  /// Zero fragment shader sampling; uses crisp gradients & translucent fills.
  tier0Lite,

  /// Lightweight 2D shaders (dual-tap edge blur, static ambient backdrop).
  tier1Balanced,

  /// Full 2D optical shaders (glass refraction, multi-tap progressive blur,
  /// gentle ambient mesh glow, 2D halftone reveal transitions).
  tier2High,
}

enum VisualQualityOverride { auto, tier0Lite, tier1Balanced, tier2High }

/// Resolves the effective [VisualQualityTier] given user override and
/// accessibility preferences (e.g. reduced motion / disableAnimations).
VisualQualityTier resolveVisualQualityTier({
  required VisualQualityOverride override,
  required bool disableAnimations,
  bool isLowEndDevice = false,
}) {
  if (disableAnimations && override == VisualQualityOverride.auto) {
    return VisualQualityTier.tier0Lite;
  }
  return switch (override) {
    VisualQualityOverride.tier0Lite => VisualQualityTier.tier0Lite,
    VisualQualityOverride.tier1Balanced => VisualQualityTier.tier1Balanced,
    VisualQualityOverride.tier2High => VisualQualityTier.tier2High,
    VisualQualityOverride.auto =>
      isLowEndDevice
          ? VisualQualityTier.tier1Balanced
          : VisualQualityTier.tier2High,
  };
}

class VisualQualityOverrideNotifier extends Notifier<VisualQualityOverride> {
  @override
  VisualQualityOverride build() => VisualQualityOverride.auto;

  void setOverride(VisualQualityOverride value) => state = value;
}

final visualQualityOverrideProvider =
    NotifierProvider<VisualQualityOverrideNotifier, VisualQualityOverride>(
      VisualQualityOverrideNotifier.new,
    );

/// Helper to query the effective rendering tier from widget [BuildContext].
VisualQualityTier effectiveVisualQualityTier(
  BuildContext context,
  WidgetRef ref, {
  bool isLowEndDevice = false,
}) {
  final override = ref.watch(visualQualityOverrideProvider);
  final disableAnimations = MediaQuery.disableAnimationsOf(context);
  return resolveVisualQualityTier(
    override: override,
    disableAnimations: disableAnimations,
    isLowEndDevice: isLowEndDevice,
  );
}
