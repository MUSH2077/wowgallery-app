import 'dart:convert';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'source_login_automation.dart';

const _invalidCapture = '网页登录会话数据无效，请重新打开登录页';
const _wrongOrigin = '登录网页已离开授权来源，请返回原站登录页';

/// Reads only the active, authorized sign-in page. No browser storage is changed.
Future<Map<String, dynamic>> captureSourceLoginSession({
  required PluginManifest manifest,
  required Map<String, dynamic> flow,
  required void Function(Uri) checkUri,
  required void Function() checkContext,
  required Future<String?> Function(Uri) readCookies,
  required Future<Object> Function(String) readJavaScript,
}) async {
  checkContext();
  if (!manifest.permissions.contains('auth')) {
    throw const FormatException('插件未声明网页登录权限');
  }
  final cookieUrl = Uri.tryParse('${flow['cookieDomain']}');
  if (cookieUrl == null ||
      cookieUrl.scheme != 'https' ||
      cookieUrl.host.isEmpty ||
      cookieUrl.userInfo.isNotEmpty ||
      cookieUrl.port != 443 ||
      (cookieUrl.path.isNotEmpty && cookieUrl.path != '/') ||
      cookieUrl.hasQuery ||
      cookieUrl.hasFragment) {
    throw const FormatException(_invalidCapture);
  }
  checkUri(cookieUrl);
  final storage = _storageDeclaration(manifest, flow, checkUri);
  final policy = SourceLoginPolicy(manifest, flow);
  final origin = storage?.origin;
  final keys = storage?.keys ?? const <String>[];
  final rawCookies = await readCookies(cookieUrl);
  checkContext();
  final cookies = <String, String>{};
  for (final pair in (rawCookies ?? '').split(';')) {
    final at = pair.indexOf('=');
    if (at > 0) {
      cookies[pair.substring(0, at).trim()] = pair.substring(at + 1).trim();
    }
  }
  if (origin == null) return {'cookies': cookies};

  // Origin check and reads are synchronous in one script; a navigation cannot
  // move the page to another origin between the check and the named-key reads.
  // Compare names only. CookieManager can see HttpOnly cookies, while
  // document.cookie also contains unrelated analytics and preferences.
  final visibleNames = policy.acceptsSessionCookies
      ? "document.cookie.split(';').map(v => v.split('=')[0].trim())"
      : 'undefined';
  final script =
      '''JSON.stringify((() => {
    if (location.origin !== ${jsonEncode(origin.origin)}) return {error:'origin'};
    const values = Object.create(null);
    try {
      for (const key of ${jsonEncode(keys)}) {
        const value = localStorage.getItem(key);
        if (value !== null) {
          if (value.length > 4096) return {error:'limit'};
          values[key] = value;
        }
      }
      return {origin:location.origin,values,visible:$visibleNames};
    } catch (_) { return {error:'unavailable'}; }
  })())''';
  Object raw;
  try {
    raw = await readJavaScript(script).timeout(const Duration(seconds: 8));
  } catch (_) {
    checkContext();
    throw const FormatException(_invalidCapture);
  }
  checkContext();
  dynamic result;
  try {
    if (raw is! String || utf8.encode(raw).length > 65536) {
      throw const FormatException(_invalidCapture);
    }
    result = jsonDecode(raw);
    // Android returns a JSON-quoted string; other WebViews return it directly.
    if (result is String) result = jsonDecode(result);
  } catch (_) {
    throw const FormatException(_invalidCapture);
  }
  if (result is Map && result['error'] == 'origin') {
    throw const FormatException(_wrongOrigin);
  }
  if (result is! Map ||
      result['error'] != null ||
      result['origin'] != origin.origin ||
      result['values'] is! Map) {
    throw const FormatException(_invalidCapture);
  }
  final values = result['values'] as Map;
  if (values.entries.any(
    (v) =>
        !keys.contains(v.key) ||
        v.value is! String ||
        utf8.encode(v.value as String).length > 4096,
  )) {
    throw const FormatException(_invalidCapture);
  }
  if (policy.acceptsSessionCookies) {
    final visible = result['visible'];
    if (visible is! List || visible.any((key) => key is! String)) {
      throw const FormatException(_invalidCapture);
    }
    return {
      'cookies': policy.sessionCookies(cookies, visible.cast<String>().toSet()),
      'localStorage': Map<String, String>.from(values),
    };
  }
  return {'cookies': cookies, 'localStorage': Map<String, String>.from(values)};
}

({Uri origin, List<String> keys})? _storageDeclaration(
  PluginManifest manifest,
  Map<String, dynamic> flow,
  void Function(Uri) checkUri,
) {
  final storage = flow['localStorage'];
  if (storage == null) return null;
  if (!manifest.permissions.contains('auth') ||
      !manifest.requiredHostCapabilities.contains('auth.webStorage') ||
      storage is! Map ||
      storage['origin'] is! String ||
      storage['keys'] is! List) {
    throw const FormatException(_invalidCapture);
  }
  final origin = Uri.tryParse(storage['origin'] as String);
  final names = storage['keys'] as List;
  if (origin == null ||
      origin.scheme != 'https' ||
      origin.host.isEmpty ||
      origin.userInfo.isNotEmpty ||
      origin.port != 443 ||
      (origin.path.isNotEmpty && origin.path != '/') ||
      origin.hasQuery ||
      origin.hasFragment ||
      names.isEmpty ||
      names.length > 16 ||
      names.toSet().length != names.length ||
      !names.every(
        (v) => v is String && RegExp(r'^[A-Za-z0-9_.-]{1,100}$').hasMatch(v),
      )) {
    throw const FormatException(_invalidCapture);
  }
  checkUri(origin);
  return (origin: origin, keys: names.cast<String>());
}

/// Cleanup is limited to the authorized origin and declared keys. Native
/// clearLocalStorage clears every origin on Android and must not be used here.
Future<void> clearSourceLoginStorage({
  required PluginManifest manifest,
  required Map<String, dynamic> flow,
  required void Function(Uri) checkUri,
  required void Function() checkContext,
  required Future<Object> Function(String) readJavaScript,
}) async {
  checkContext();
  final storage = _storageDeclaration(manifest, flow, checkUri);
  if (storage == null) return;
  await readJavaScript('''(() => {
    if (location.origin !== ${jsonEncode(storage.origin.origin)}) return false;
    for (const key of ${jsonEncode(storage.keys)}) localStorage.removeItem(key);
    return true;
  })()''').timeout(const Duration(seconds: 8));
  checkContext();
}
