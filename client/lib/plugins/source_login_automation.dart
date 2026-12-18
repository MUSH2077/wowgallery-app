import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// A WebView login owns the shared browser jar only while its lease is current.
class SourceLoginLease {
  SourceLoginLease({void Function()? onReplaced}) : _id = ++_next {
    final replaced = _onReplaced;
    _active = _id;
    _onReplaced = onReplaced;
    replaced?.call();
  }
  static int _next = 0, _active = 0;
  static void Function()? _onReplaced;
  static Future<void> _pending = Future<void>.value();
  final int _id;
  bool get isCurrent => _active == _id;
  void check() {
    if (!isCurrent) throw StateError('login lease changed');
  }

  void release() {
    if (isCurrent) {
      _active = 0;
      _onReplaced = null;
    }
  }

  Future<T> withJar<T>(Future<T> Function() action) {
    final operation = _pending.then((_) async {
      check();
      final result = await action();
      check();
      return result;
    });
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return operation;
  }
}

class SourceLoginPolicy {
  SourceLoginPolicy(PluginManifest manifest, Map<String, dynamic> flow) {
    final skip = flow['skipNavigationOrigins'];
    if (skip != null) {
      if (!manifest.permissions.contains('auth') ||
          !manifest.requiredHostCapabilities.contains(
            'auth.navigationPolicy',
          ) ||
          skip is! List ||
          skip.length > 8) {
        throw const FormatException('网页登录会话数据无效，请重新打开登录页');
      }
      for (final value in skip) {
        final uri = value is String ? Uri.tryParse(value) : null;
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            uri.port != 443 ||
            (uri.path.isNotEmpty && uri.path != '/') ||
            uri.hasQuery ||
            uri.hasFragment) {
          throw const FormatException('网页登录会话数据无效，请重新打开登录页');
        }
        _skippedOrigins.add(uri.origin);
      }
    }
    automatic = flow['autoComplete'] == true;
    if (!automatic) return;
    if (!manifest.permissions.contains('auth') ||
        !manifest.requiredHostCapabilities.contains(
          'auth.webviewAutoComplete',
        ) ||
        !manifest.requiredHostCapabilities.contains('auth.atomicSession')) {
      throw const FormatException('插件未声明网页登录权限');
    }
    cookies = _names(flow['requiredCookies']);
    storage = _names(flow['requiredLocalStorage']);
    final fallback = flow['sessionCookieFallback'];
    if (fallback != null) {
      if (fallback is! Map ||
          !manifest.requiredHostCapabilities.contains(
            'auth.webviewSessionCookies',
          ) ||
          !manifest.requiredHostCapabilities.contains('auth.webviewCookies') ||
          flow['captureCookies'] != true ||
          flow['cookieDomain'] != jsonMap(flow['localStorage'])['origin'] ||
          cookies.isNotEmpty ||
          storage.length != 1) {
        throw const FormatException('网页登录会话数据无效，请重新打开登录页');
      }
      excludedCookies = _names(fallback['exclude']);
      visibleCookies = _names(fallback['includeVisible']);
      acceptsSessionCookies = true;
    }
    final storageKeys = jsonMap(flow['localStorage'])['keys'];
    if ((cookies.isEmpty && storage.isEmpty) ||
        (storage.isNotEmpty &&
            (!manifest.requiredHostCapabilities.contains('auth.webStorage') ||
                storageKeys is! List ||
                !storage.every(storageKeys.contains)))) {
      throw const FormatException('网页登录会话数据无效，请重新打开登录页');
    }
  }
  final _skippedOrigins = <String>{};
  late final bool automatic;
  List<String> cookies = const [], storage = const [];
  bool acceptsSessionCookies = false;
  List<String> excludedCookies = const [], visibleCookies = const [];
  static List<String> _names(Object? input) {
    if (input == null) return const [];
    if (input is! List ||
        input.length > 16 ||
        input.toSet().length != input.length ||
        !input.every(
          (v) => v is String && RegExp(r'^[A-Za-z0-9_.-]{1,100}$').hasMatch(v),
        )) {
      throw const FormatException('网页登录会话数据无效，请重新打开登录页');
    }
    return input.cast<String>();
  }

  /// These origins stay blocked. This never authorizes HTTP or cookie access.
  bool skips(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      uri.port == 443 &&
      _skippedOrigins.contains(uri.origin);

  /// Filter native values using script-visible cookie names at the approved
  /// origin. Oversized sets fail closed. Identity verification is still required.
  Map<String, String> sessionCookies(
    Map<String, String> values,
    Set<String> visible,
  ) {
    if (!acceptsSessionCookies) throw const FormatException('插件未声明网页登录权限');
    final selected = <String, String>{};
    for (final entry in values.entries) {
      final name = entry.key;
      if (excludedCookies.contains(name) ||
          visible.contains(name) && !visibleCookies.contains(name)) {
        continue;
      }
      if (!RegExp(r'^[A-Za-z0-9_.-]{1,100}$').hasMatch(name) ||
          !RegExp(r'^[\x21-\x7e]{1,4096}$').hasMatch(entry.value) ||
          entry.value.contains(';')) {
        continue;
      }
      selected[name] = entry.value;
    }
    if (selected.length > 16 || jsonEncode(selected).length > 8192) {
      throw const FormatException('网页登录会话数据无效，请重新打开登录页');
    }
    return selected;
  }

  String? candidateFingerprint(Map<String, dynamic> capture) {
    if (!automatic) return null;
    final selected = <String, String>{};
    if (acceptsSessionCookies &&
        jsonMap(capture['localStorage'])[storage.single] == null) {
      final values = jsonMap(capture['cookies']);
      for (final key in values.keys.toList()..sort()) {
        if (excludedCookies.contains(key)) continue;
        final value = values[key];
        if (value is! String || value.trim().isEmpty || value.length > 4096) {
          return null;
        }
        selected['cookies:$key'] = value;
      }
      if (selected.isEmpty) return null;
      return sha256.convert(utf8.encode(jsonEncode(selected))).toString();
    }
    for (final group in {'cookies': cookies, 'localStorage': storage}.entries) {
      final values = jsonMap(capture[group.key]);
      for (final name in group.value) {
        final value = values[name];
        if (value is! String || value.trim().isEmpty || value.length > 4096) {
          return null;
        }
        selected['${group.key}:$name'] = value;
      }
    }
    return sha256.convert(utf8.encode(jsonEncode(selected))).toString();
  }
}

/// A candidate is verified once. A changed candidate or explicit retry may retry.
class SourceLoginAutoComplete {
  SourceLoginAutoComplete(this.policy);
  final SourceLoginPolicy policy;
  bool _busy = false, _closed = false, _complete = false;
  String? _lastCandidate;
  void dispose() => _closed = true;
  void retry() => _lastCandidate = null;
  Future<bool> attempt({
    required Future<Map<String, dynamic>> Function() capture,
    required Future<void> Function(Map<String, dynamic>) verifyAndSave,
    required void Function() checkContext,
  }) async {
    if (_busy || _closed || _complete || !policy.automatic) return false;
    _busy = true;
    try {
      checkContext();
      final value = await capture();
      if (_closed) return false;
      checkContext();
      final fingerprint = policy.candidateFingerprint(value);
      if (fingerprint == null || fingerprint == _lastCandidate) return false;
      _lastCandidate = fingerprint;
      await verifyAndSave(value);
      // Saving legitimately changes this login's credential revision.
      if (_closed) return false;
      _complete = true;
      return true;
    } finally {
      _busy = false;
    }
  }
}
