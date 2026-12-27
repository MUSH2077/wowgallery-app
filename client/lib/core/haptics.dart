import 'package:flutter/services.dart';

enum HapticIntensity { light, medium, strong }

/// App-wide policy also used by callbacks outside the widget tree.
/// Only committed preferences may change it.
abstract final class WowHaptics {
  static bool _enabled = true;
  static HapticIntensity _intensity = HapticIntensity.medium;

  static void configure({
    required bool enabled,
    required HapticIntensity intensity,
  }) {
    _enabled = enabled;
    _intensity = intensity;
  }

  static Future<void> selectionClick() => _play(0);
  static Future<void> lightImpact() => _play(1);
  static Future<void> mediumImpact() => _play(2);
  static Future<void> heavyImpact() => _play(3);

  static Future<void> _play(int level) async {
    if (!_enabled) return;
    // A stronger setting must not promote ordinary taps to destructive feedback.
    final index = (level + _intensity.index - 1).clamp(0, level == 3 ? 3 : 2);
    await switch (index) {
      0 => HapticFeedback.selectionClick(),
      1 => HapticFeedback.lightImpact(),
      2 => HapticFeedback.mediumImpact(),
      _ => HapticFeedback.heavyImpact(),
    };
  }
}
