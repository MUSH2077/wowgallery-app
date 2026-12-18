import 'package:flutter/services.dart';

/// Only the current Activity window is changed; no system settings permission.
class VideoWindow {
  static const _channel = MethodChannel('io.wowgallery.wowgallery/video');
  static Future<double> brightness() async {
    try {
      return await _channel.invokeMethod<double>('brightness') ?? .5;
    } on MissingPluginException {
      return .5;
    }
  }

  static Future<void> setBrightness(double value) async {
    try {
      await _channel.invokeMethod<void>('setBrightness', value.clamp(.01, 1));
    } on MissingPluginException {
      // Non-Android hosts have no window-brightness override.
    }
  }

  static Future<void> resetBrightness() async {
    try {
      await _channel.invokeMethod<void>('resetBrightness');
    } on MissingPluginException {
      // No override was applied on this host.
    }
  }
}
