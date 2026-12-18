import 'package:flutter/services.dart';

class HostNativeProcessIdentityException implements Exception {
  const HostNativeProcessIdentityException(this.code);
  final String code;
  @override
  String toString() => 'HostNativeProcessIdentityException($code)';
}

/// Host-only process comparison evidence, never a native-exit or retry grant.
class HostNativeProcessIdentity {
  const HostNativeProcessIdentity._(this.stamp);
  final String stamp;
  static const _channel = MethodChannel(
    'io.wowgallery.wowgallery/local_storage',
  );

  /// Read native state each time; Dart/engine restarts must not mint identities.
  static Future<HostNativeProcessIdentity> read() async {
    Object? raw;
    try {
      raw = await _channel.invokeMethod<Object?>('getHostProcessIdentity');
    } on MissingPluginException {
      throw const HostNativeProcessIdentityException('unsupported');
    } on PlatformException {
      throw const HostNativeProcessIdentityException('unavailable');
    }
    if (raw is! Map ||
        raw.length != 2 ||
        raw['schema'] is! int ||
        raw['schema'] != 1 ||
        raw['stamp'] is! String) {
      throw const HostNativeProcessIdentityException('protocol');
    }
    final stamp = raw['stamp'] as String;
    if (stamp.length != 64 || !RegExp(r'^[0-9a-f]{64}$').hasMatch(stamp)) {
      throw const HostNativeProcessIdentityException('protocol');
    }
    return HostNativeProcessIdentity._(stamp);
  }
}
