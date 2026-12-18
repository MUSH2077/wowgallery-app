import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum ProxyMode { system, direct, manual }

class ProxyConfiguration {
  const ProxyConfiguration({this.mode = ProxyMode.system, this.manual});

  final ProxyMode mode;
  final SystemProxySettings? manual;
}

class SystemProxySettings {
  const SystemProxySettings({
    required this.host,
    required this.port,
    this.exclusionList = const [],
  });

  factory SystemProxySettings.fromMap(Map<Object?, Object?>? value) {
    final host = '${value?['host'] ?? ''}'.trim();
    final portValue = value?['port'];
    final port = portValue is int ? portValue : int.tryParse('$portValue') ?? 0;
    final rawExclusions = value?['exclusionList'];
    final exclusions = rawExclusions is List
        ? rawExclusions
              .map((item) => '$item'.trim().toLowerCase())
              .where((item) => item.isNotEmpty)
              .toList(growable: false)
        : const <String>[];
    return SystemProxySettings(
      host: host,
      port: port,
      exclusionList: exclusions,
    );
  }

  final String host;
  final int port;
  final List<String> exclusionList;

  bool get isValid => host.isNotEmpty && port > 0 && port <= 65535;

  String findProxy(Uri uri) {
    if (!isValid || _shouldBypass(uri.host)) return 'DIRECT';
    final proxyHost = host.contains(':') ? '[$host]' : host;
    return 'PROXY $proxyHost:$port';
  }

  bool _shouldBypass(String rawHost) {
    final host = rawHost.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
    if (host.isEmpty ||
        host == 'localhost' ||
        (!host.contains('.') && !host.contains(':')) ||
        host.endsWith('.local') ||
        _isPrivateAddress(host)) {
      return true;
    }
    return exclusionList.any((pattern) => _matches(pattern, host));
  }

  bool _matches(String rawPattern, String host) {
    final pattern = rawPattern.trim().toLowerCase();
    if (pattern.isEmpty) return false;
    if (pattern == '*') return true;
    if (pattern.startsWith('*.')) {
      final suffix = pattern.substring(1);
      return host.endsWith(suffix) || host == pattern.substring(2);
    }
    if (pattern.startsWith('.')) {
      return host.endsWith(pattern) || host == pattern.substring(1);
    }
    return host == pattern;
  }

  bool _isPrivateAddress(String host) {
    if (host == '::1' ||
        host.startsWith('fe8') ||
        host.startsWith('fe9') ||
        host.startsWith('fea') ||
        host.startsWith('feb') ||
        host.startsWith('fc') ||
        host.startsWith('fd')) {
      return true;
    }
    final parts = host.split('.').map(int.tryParse).toList(growable: false);
    if (parts.length != 4 || parts.any((part) => part == null)) return false;
    final first = parts[0]!;
    final second = parts[1]!;
    return first == 10 ||
        first == 127 ||
        (first == 169 && second == 254) ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168);
  }
}

class SystemProxyManager {
  SystemProxyManager._();

  static final instance = SystemProxyManager._();
  static const _channel = MethodChannel('io.wowgallery.wowgallery/network');

  SystemProxySettings? _settings;
  ProxyConfiguration _configuration = const ProxyConfiguration();
  Future<void>? _refreshing;
  bool _installed = false;
  final _changes = ValueNotifier<int>(0);

  Listenable get changes => _changes;

  String get contextKey {
    final settings = _configuration.mode == ProxyMode.manual
        ? _configuration.manual
        : _configuration.mode == ProxyMode.system
        ? _settings
        : null;
    return jsonEncode([
      _configuration.mode.name,
      settings?.host,
      settings?.port,
      settings?.exclusionList,
    ]);
  }

  /// Data-only engines have no WebView. A missing proxy channel must not
  /// silently switch a system-proxied request to a direct connection.
  Future<void> initializeWorker(ProxyConfiguration configuration) async {
    _setConfiguration(configuration);
    if (configuration.mode == ProxyMode.system) {
      final value = await _channel
          .invokeMapMethod<Object?, Object?>('getActiveHttpProxy')
          .timeout(const Duration(seconds: 2));
      final settings = SystemProxySettings.fromMap(value);
      if (value != null && !settings.isValid) {
        throw StateError('Proxy unavailable');
      }
      _settings = settings.isValid ? settings : null;
    }
    HttpOverrides.global = _SystemProxyHttpOverrides(this);
    _installed = true;
  }

  Future<void> initialize({
    ProxyConfiguration configuration = const ProxyConfiguration(),
  }) async {
    if (!Platform.isAndroid) return;
    _setConfiguration(configuration);
    if (!_installed) {
      HttpOverrides.global = _SystemProxyHttpOverrides(this);
      _installed = true;
    }
    await refresh();
    await _applyWebViewProxy();
  }

  Future<void> configure(ProxyConfiguration value) async {
    _setConfiguration(value);
    if (Platform.isAndroid) await _applyWebViewProxy();
  }

  void _setConfiguration(ProxyConfiguration value) {
    final previous = contextKey;
    _configuration = value;
    if (previous != contextKey) _changes.value++;
  }

  Future<void> refresh() {
    if (!Platform.isAndroid) return Future.value();
    final active = _refreshing;
    if (active != null) return active;
    final future = _load();
    _refreshing = future;
    return future.whenComplete(() => _refreshing = null);
  }

  String findProxy(Uri uri) => switch (_configuration.mode) {
    ProxyMode.direct => 'DIRECT',
    ProxyMode.manual => _configuration.manual?.findProxy(uri) ?? 'DIRECT',
    ProxyMode.system => _settings?.findProxy(uri) ?? 'DIRECT',
  };

  Future<void> _applyWebViewProxy() async {
    try {
      final manual = _configuration.manual;
      await _channel
          .invokeMethod<void>('setWebViewProxy', {
            'mode': _configuration.mode.name,
            if (manual != null) 'host': manual.host,
            if (manual != null) 'port': manual.port,
            if (manual != null) 'exclusionList': manual.exclusionList,
          })
          .timeout(const Duration(seconds: 2));
    } on MissingPluginException {
      // WebView falls back to Android's system behavior.
    } on PlatformException {
      // Unsupported WebView implementations keep their existing proxy.
    } on TimeoutException {
      // Do not block app startup on the WebView provider.
    }
  }

  Future<void> _load() async {
    final previous = contextKey;
    try {
      final value = await _channel
          .invokeMapMethod<Object?, Object?>('getActiveHttpProxy')
          .timeout(const Duration(seconds: 2));
      final settings = SystemProxySettings.fromMap(value);
      _settings = settings.isValid ? settings : null;
    } on MissingPluginException {
      _settings = null;
    } on PlatformException {
      _settings = null;
    } on TimeoutException {
      _settings = null;
    } finally {
      if (previous != contextKey) _changes.value++;
    }
  }
}

class _SystemProxyHttpOverrides extends HttpOverrides {
  _SystemProxyHttpOverrides(this.manager);

  final SystemProxyManager manager;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = manager.findProxy;
    return client;
  }
}
