import 'dart:io';
import 'package:flutter/services.dart';

const MethodChannel viewerPlatformChannel = MethodChannel(
  'io.wowgallery.wowgallery/viewer',
);

/// Android 16 ignores Flutter's legacy system UI flags; use window insets.
Future<void> setGalleryFullscreen(bool enabled) async {
  if (Platform.isAndroid) {
    try {
      await viewerPlatformChannel.invokeMethod<void>('fullscreen', enabled);
      return;
    } on MissingPluginException {
      // Widget tests and older hosts can still exercise the viewer.
    }
  }
  await SystemChrome.setEnabledSystemUIMode(
    enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
  );
}

Future<void> setViewerKeepScreenOn(bool enabled) async {
  if (!Platform.isAndroid) return;
  try {
    await viewerPlatformChannel.invokeMethod<void>('keepScreenOn', enabled);
  } on MissingPluginException {
    // Widget tests and non-Android hosts have no Android window flags.
  } on PlatformException {
    // Ignore transient window detach failures.
  }
}

Future<void> setViewerVolumeKeyPaging(bool enabled) async {
  if (!Platform.isAndroid) return;
  try {
    await viewerPlatformChannel.invokeMethod<void>('volumeKeyPaging', enabled);
  } on MissingPluginException {
    // Widget tests and non-Android hosts do not intercept hardware keys.
  } on PlatformException {
    // Ignore transient window detach failures.
  }
}

/// The application has no orientation lock outside the video presentation.
Future<void> setVideoFullscreen(
  bool enabled, {
  double aspectRatio = 16 / 9,
}) async {
  await SystemChrome.setPreferredOrientations(
    enabled
        ? aspectRatio < 1
              ? [DeviceOrientation.portraitUp]
              : [
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ]
        : [],
  );
  await setGalleryFullscreen(enabled);
}
