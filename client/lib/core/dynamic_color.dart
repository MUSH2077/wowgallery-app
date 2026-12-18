import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _channel = MethodChannel('io.wowgallery.wowgallery/theme');

final dynamicAccentProvider = FutureProvider<Color?>((ref) async {
  try {
    final value = await _channel.invokeMethod<int>('getDynamicAccent');
    return value == null ? null : Color(value);
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
});
