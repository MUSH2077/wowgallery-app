import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'source_registry.dart';
import 'plugin_runtime.dart';
import 'source_login_automation.dart';
import '../core/preference_store.dart';

class SourceAuthentication {
  SourceAuthentication(this.registry);
  final SourceRegistry registry;
  final Set<String> _handling = {};

  // Opt-in auth.callbackState. One active browser transaction, never restored
  // after process death. Only nonsensitive routing metadata goes to prefs.
  ({String metadata, String state, String context, int revision})? _browser;

  int _beginSequence = 0;

  static const pendingKey = 'wowgallery_pending_source_auth_v1';

  /// The host reads its WebView jar only after checking the plugin grant.
  Future<Map<String, dynamic>> captureCookies(
    String instanceId,
    Map<String, dynamic> flow, {
    PluginCancellation? cancellation,
  }) async {
    final context = registry.browseSessionContext(instanceId);
    final revision = registry.store.secrets.revision(instanceId);
    void check() {
      cancellation?.check();
      if (context != registry.browseSessionContext(instanceId) ||
          revision != registry.store.secrets.revision(instanceId)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
    }

    check();
    final instance = registry.store.find(instanceId);
    if (!instance.enabled) {
      throw const PluginExecutionException('此来源已禁用', code: 'disabled');
    }
    final source = await registry.package(instance.pluginId);
    check();
    if (!source.manifest.permissions.contains('auth') ||
        flow['captureCookies'] != true) {
      throw const FormatException('插件未声明网页登录权限');
    }
    final uri = Uri.tryParse('${flow['cookieDomain']}');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const PluginExecutionException('来源请求地址无效', code: 'permission');
    }
    registry.bridge.checkUri(
      source.manifest,
      instance,
      uri,
      requireCredentials: true,
    );
    final read = const MethodChannel(
      'io.wowgallery.wowgallery/source_platform',
    ).invokeMethod<String>('readLoginCookies', {'url': uri.toString()});
    final raw = await (cancellation?.wait(read) ?? read);
    check();
    final values = <String, String>{};
    for (final pair in (raw ?? '').split(';')) {
      final at = pair.indexOf('=');
      if (at > 0) {
        values[pair.substring(0, at).trim()] = pair.substring(at + 1).trim();
      }
    }
    // The registry captures this context synchronously and guards credential writes.
    return registry.call(instanceId, 'completeAuth', {
      'cookies': values,
    }, cancellation: cancellation);
  }

  Future<Map<String, dynamic>> begin(
    String instanceId, {
    String? method,
    PluginCancellation? cancellation,
  }) async {
    final sequence = ++_beginSequence;
    var context = registry.browseSessionContext(instanceId);
    int? revision;
    void check() {
      cancellation?.check();
      if (context != registry.browseSessionContext(instanceId) ||
          (revision != null &&
              revision != registry.store.secrets.revision(instanceId))) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
    }

    final result = await registry.call(instanceId, 'beginAuth', {
      if (method != null) 'method': method,
    }, cancellation: cancellation);
    final completedCredentialRevision = registry.store.secrets.revision(
      instanceId,
    );
    revision = completedCredentialRevision;
    check();
    final completedContext = result['kind'] == 'completed'
        ? registry.captureCompletedAuthentication(instanceId)
        : null;
    final instance = registry.store.find(instanceId);
    final source = await registry.package(instance.pluginId);
    check();
    completedContext?.checkCurrent();
    if (method != null &&
        (!source.manifest.permissions.contains('auth') ||
            !source.manifest.requiredHostCapabilities.contains(
              'auth.methods',
            ))) {
      throw const PluginExecutionException('插件未声明登录方式权限', code: 'permission');
    }
    if (result['url'] != null) {
      if (result['kind'] != 'qr') SourceLoginPolicy(source.manifest, result);
      if (!source.manifest.permissions.contains('auth')) {
        throw const FormatException('插件未声明网页登录权限');
      }
      registry.bridge.checkUri(
        source.manifest,
        instance,
        Uri.parse('${result['url']}'),
        requireCredentials: true,
      );
    }
    String? browserUrl;
    if (result['callbackScheme'] != null) {
      if (sequence != _beginSequence) {
        throw const PluginExecutionException('登录已被替换', code: 'auth_changed');
      }
      completedContext?.checkCurrent();
      final caps = source.manifest.requiredHostCapabilities;
      final bound = caps.contains('auth.callbackState');
      String? state;
      if (bound) {
        final url = Uri.tryParse('${result['url']}');
        final parameter = result['codeParameter'] ?? 'code';
        if (!caps.contains('auth.atomicSession') ||
            result['kind'] != 'webview' ||
            url == null ||
            url.scheme != 'https' ||
            url.hasPort ||
            url.queryParametersAll['code_challenge_method']?.length != 1 ||
            url.queryParameters['code_challenge_method'] != 'S256' ||
            url.queryParametersAll['code_challenge']?.length != 1 ||
            !RegExp(
              r'^[A-Za-z0-9_-]{43}$',
            ).hasMatch(url.queryParameters['code_challenge'] ?? '') ||
            url.hasFragment ||
            url.userInfo.isNotEmpty ||
            url.queryParameters.containsKey('state') ||
            parameter is! String ||
            !RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$').hasMatch(parameter) ||
            !RegExp(
              r'^[a-z][a-z0-9+.-]*$',
            ).hasMatch('${result['callbackScheme']}') ||
            const {
              'http',
              'file',
              'javascript',
              'data',
              'content',
              'intent',
            }.contains(result['callbackScheme']) ||
            parameter == 'state' ||
            parameter == 'error' ||
            result['callbackHost'] is! String ||
            (result['callbackHost'] as String).isEmpty) {
          throw const FormatException('Invalid browser login declaration');
        }
        final random = Random.secure();
        state = base64UrlEncode(
          List.generate(32, (_) => random.nextInt(256)),
        ).replaceAll('=', '');
        final query = url.query.isEmpty ? '' : '${url.query}&';
        browserUrl = url.replace(query: '${query}state=$state').toString();
      }
      final metadata = jsonEncode({
        if (bound) 'requiresState': true,
        'instanceId': instanceId,
        'scheme': result['callbackScheme'],
        'host': result['callbackHost'],
        'codeParameter': result['codeParameter'] ?? 'code',
        'startedAt': DateTime.now().toUtc().toIso8601String(),
      });
      _browser = null;
      if (!await registry.store.preferences.setString(pendingKey, metadata)) {
        throw StateError('登录状态保存失败');
      }
      check();
      if (state != null) {
        if (sequence != _beginSequence ||
            registry.store.preferences.getString(pendingKey) != metadata) {
          throw const PluginExecutionException('登录已被替换', code: 'auth_changed');
        }
        _browser = (
          metadata: metadata,
          state: state,
          context: context,
          revision: completedCredentialRevision,
        );
      }
    }
    check();
    if (result['kind'] == 'completed') {
      completedContext!.checkCurrent();
      final completion = await registry.acceptCompletedAuthentication(
        instanceId,
        expectedContext: context,
        expectedCredentialRevision: completedCredentialRevision,
        cancellation: cancellation,
      );
      completion.checkCurrent();
      context = completion.context;
      check();
    }
    return {
      ...result,
      if (browserUrl != null) 'url': browserUrl,
      '_hostLoginContext': context,
      '_hostCredentialRevision': registry.store.secrets.revision(instanceId),
    };
  }

  /// A form or poll must still belong to the account that opened the flow.
  Future<Map<String, dynamic>> complete(
    String instanceId,
    Map<String, dynamic> flow,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    cancellation?.check();
    // Browser callbacks must pass the state check, even when the caller
    // also knows the context and revision used by form logins.
    if (flow['callbackScheme'] != null ||
        flow['_hostLoginContext'] !=
            registry.browseSessionContext(instanceId) ||
        flow['_hostCredentialRevision'] !=
            registry.store.secrets.revision(instanceId)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    return registry.call(
      instanceId,
      'completeAuth',
      parameters,
      cancellation: cancellation,
    );
  }

  Future<String?> callback(Uri uri) async {
    final prefs = registry.store.preferences;
    final raw = prefs.getString(pendingKey) ?? '{}';
    Map<String, dynamic> pending;
    try {
      pending = jsonMap(jsonDecode(raw));
    } on FormatException {
      return null;
    }
    if (pending.isEmpty ||
        uri.scheme != pending['scheme'] ||
        uri.host != pending['host']) {
      return null;
    }
    // The installed package also decides the requirement. Stale v1 pending
    // metadata must never route an upgraded client through the legacy branch.
    final expectedId = pending['instanceId'];
    if (expectedId is! String) return null;
    if (pending['requiresState'] != true) {
      if (_browser != null) {
        return null;
      }
      final instance = registry.store.find(expectedId);
      final manifest = (await registry.package(instance.pluginId)).manifest;
      if (prefs.getString(pendingKey) != raw ||
          manifest.requiredHostCapabilities.contains('auth.callbackState')) {
        return null;
      }
    }
    if (pending['requiresState'] == true) {
      final browser = _browser;
      final params = uri.queryParametersAll;
      final states = params['state'];
      final codes = params[pending['codeParameter']];
      if (browser == null ||
          browser.metadata != raw ||
          uri.authority != pending['host'] ||
          uri.hasPort ||
          uri.path.isNotEmpty ||
          uri.hasFragment ||
          states == null ||
          states.length != 1 ||
          states.single != browser.state) {
        return null;
      }
      final instance = pending['instanceId'] as String;
      final start = DateTime.tryParse('${pending['startedAt']}');
      final now = DateTime.now().toUtc();
      if (start == null ||
          start.isAfter(now) ||
          now.difference(start) >= const Duration(minutes: 15) ||
          browser.context != registry.browseSessionContext(instance) ||
          browser.revision != registry.store.secrets.revision(instance)) {
        _browser = null;
        throw const PluginExecutionException('登录已失效', code: 'auth_changed');
      }
      if (params.containsKey('error')) {
        _browser = null;
        await prefs.remove(pendingKey);
        return null;
      }
      if (codes == null ||
          codes.length != 1 ||
          codes.single.isEmpty ||
          codes.single.length > 4096 ||
          RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(codes.single)) {
        return null;
      }
      // Claim before awaiting the issuer. SourceRegistry rechecks account and
      // credential revisions and the plugin deletes its verifier atomically.
      _browser = null;
      try {
        await registry.call(instance, 'completeAuth', {'code': codes.single});
        return instance;
      } finally {
        if (prefs.getString(pendingKey) == raw) await prefs.remove(pendingKey);
      }
    }
    final started = DateTime.tryParse('${pending['startedAt']}');
    if (started == null ||
        DateTime.now().difference(started) > const Duration(minutes: 15)) {
      await registry.store.preferences.remove(pendingKey);
      throw StateError('登录已超时，请重新发起');
    }
    final code = uri.queryParameters['${pending['codeParameter']}'];
    if (code == null || code.isEmpty || !_handling.add(code)) {
      return null;
    }
    try {
      final instanceId = pending['instanceId'] as String;
      await registry.call(instanceId, 'completeAuth', {'code': code});
      if (prefs.getString(pendingKey) == raw) {
        await prefs.remove(pendingKey);
        await registry.store.secrets.delete(instanceId, 'codeVerifier');
      }
      return instanceId;
    } finally {
      _handling.remove(code);
    }
  }
}

final sourceAuthenticationProvider = FutureProvider<SourceAuthentication>(
  (ref) async =>
      SourceAuthentication(await ref.watch(sourceRegistryProvider.future)),
);

class SourceAuthLinks extends ConsumerStatefulWidget {
  const SourceAuthLinks({required this.child, required this.router, super.key});
  final Widget child;
  final GoRouter router;
  @override
  ConsumerState<SourceAuthLinks> createState() => _SourceAuthLinksState();
}

class _SourceAuthLinksState extends ConsumerState<SourceAuthLinks> {
  StreamSubscription<Uri>? _links;
  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final links = AppLinks();
      _links = links.uriLinkStream.listen(_handle);
      final initial = await links.getInitialLink();
      if (initial != null) {
        await _handle(initial);
      }
    } on MissingPluginException {
      /* No Android app links in widget tests. */
    }
  }

  Future<void> _handle(Uri uri) async {
    final raw = ref
        .read(sharedPreferencesProvider)
        .getString(SourceAuthentication.pendingKey);
    if (raw == null) {
      return;
    }
    Map<String, dynamic> pending;
    try {
      pending = jsonMap(jsonDecode(raw));
    } on FormatException {
      return;
    }
    if (uri.scheme != pending['scheme'] || uri.host != pending['host']) {
      return;
    }
    try {
      final auth = await ref.read(sourceAuthenticationProvider.future);
      final id = await auth.callback(uri);
      if (id != null && mounted) {
        widget.router.go('/sources/${Uri.encodeComponent(id)}/settings');
      }
    } catch (_) {
      if (mounted) {
        widget.router.go('/sources?notice=auth-failed');
      }
    }
  }

  @override
  void dispose() {
    _links?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
