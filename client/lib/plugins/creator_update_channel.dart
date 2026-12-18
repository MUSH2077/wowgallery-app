import 'dart:io';
import 'package:flutter/services.dart';

/// A fixed set of host messages. No route, URL or plugin arguments cross this bridge.
abstract final class CreatorUpdateChannel {
  static const bridge = MethodChannel(
    'io.wowgallery.wowgallery/creator_updates',
  );

  static Future<void> join() async {
    if (Platform.isAndroid) await bridge.invokeMethod<void>('join');
  }

  static Future<bool> flag(String method) async =>
      Platform.isAndroid && await bridge.invokeMethod<bool>(method) == true;

  static Future<void> schedule(int hours) async {
    if (Platform.isAndroid) {
      await bridge.invokeMethod<void>('schedule', {'hours': hours});
    }
  }

  static Future<void> clear() async {
    if (Platform.isAndroid) await bridge.invokeMethod<void>('clear');
  }
}
