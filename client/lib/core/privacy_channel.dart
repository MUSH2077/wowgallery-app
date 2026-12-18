import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

/// Host-only native privacy controls (Android FLAG_SECURE, biometric/device
/// credential lock). Safely degrades on desktop/test environments.
class PrivacyChannel {
  PrivacyChannel._();

  static const MethodChannel channel = MethodChannel(
    'io.wowgallery.wowgallery/privacy',
  );

  static bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> setSecureScreen(bool enabled) async {
    if (!isSupportedPlatform) return;
    try {
      await channel.invokeMethod<void>('setSecureScreen', enabled);
    } on MissingPluginException {
      // Ignored in tests and unsupported platforms.
    } on PlatformException {
      // Keep UI responsive if window flag cannot be updated.
    }
  }

  static Future<bool> canAuthenticate() async {
    if (!isSupportedPlatform) return false;
    try {
      return await channel.invokeMethod<bool>('canAuthenticate') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<bool> authenticate({
    required String title,
    required String subtitle,
  }) async {
    if (!isSupportedPlatform) return false;
    try {
      return await channel.invokeMethod<bool>('authenticate', {
            'title': title,
            'subtitle': subtitle,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
