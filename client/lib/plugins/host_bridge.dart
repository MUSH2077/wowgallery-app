import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:xml/xml.dart';

import '../core/network/system_proxy.dart';
import 'plugin_runtime.dart';
import 'source_instance_directory.dart';
import 'source_store.dart';
import 'html_bridge.dart';
import 'source_script_cache.dart';
import 'source_read_queue.dart';
import 'session_cache.dart';
import 'video_playback_trace.dart';
import 'http_websocket_lease.dart';

typedef PlatformSourceCall =
    Future<Object?> Function(
      SourceInstance instance,
      String operation,
      Map<String, dynamic> arguments,
      CancelToken cancel,
    );

const _invalidXmlRecords = PluginExecutionException(
  'Invalid XML records',
  code: 'content',
);
const _httpBodyTooLarge = PluginExecutionException(
  '网页超过读取大小限制',
  code: 'content',
);

class _XmlDeflateOutput implements Sink<List<int>> {
  _XmlDeflateOutput(this.maxBytes);

  final int maxBytes;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > maxBytes) throw _httpBodyTooLarge;
    bytes.add(data);
  }

  @override
  void close() {}
}

List<int> _decodeXmlDeflate(List<int> bytes, int maxBytes) {
  // HTTP deflate normally has a zlib header. Bilibili also sends raw DEFLATE
  // under this encoding, which dart:io passes through without decompressing.
  final wrapped =
      bytes.length >= 2 &&
      (bytes[0] & 0x0f) == 8 &&
      (bytes[0] >> 4) <= 7 &&
      ((bytes[0] << 8) | bytes[1]) % 31 == 0;
  final output = _XmlDeflateOutput(maxBytes);
  final decoder = ZLibDecoder(raw: !wrapped).startChunkedConversion(output);
  try {
    decoder.addSlice(bytes, 0, bytes.length, true);
  } on FormatException {
    throw _invalidXmlRecords;
  }
  return output.bytes.takeBytes();
}

/// Flat XML records for source plugins. DTDs are rejected and nested content
/// is ignored rather than returning a recursive tree to interpreted code.
Map<String, dynamic> _xmlRecords(List<int> bytes) {
  try {
    final document = XmlDocument.parse(utf8.decode(bytes));
    if (document.children.whereType<XmlDoctype>().isNotEmpty) {
      throw _invalidXmlRecords;
    }
    final root = document.rootElement;
    final elements = <Map<String, dynamic>>[];
    for (final child in root.childElements) {
      if (child.childElements.isNotEmpty) continue;
      if (elements.length == 4000) throw _invalidXmlRecords;
      elements.add({
        'name': child.name.qualified,
        'attributes': {
          for (final attribute in child.attributes)
            attribute.name.qualified: attribute.value,
        },
        'text': child.innerText,
      });
    }
    return {'root': root.name.qualified, 'elements': elements};
  } on XmlException {
    throw _invalidXmlRecords;
  } on FormatException {
    throw _invalidXmlRecords;
  }
}

/// Host-owned proof that one exact failed read was subsequently delivered.
/// It is never exposed through the source SDK or included in HTTP headers.
class SourceHttpReadRecovery {
  SourceHttpReadRecovery._();
  static const extraKey = 'wowgallery.httpReadRecovery';
  RequestOptions? _failedRequest;
  Object? _cause;
  DioException? _failureEnvelope;
  bool _accepted = false;
  int? _status;

  bool isRecoveredFailure(RequestOptions request, Object error) =>
      _accepted &&
      identical(request, _failedRequest) &&
      (identical(error, _cause) || identical(error, _failureEnvelope));

  Map<String, Object?> get audit => {
    'recovered': _accepted,
    'sameRequestAndContext': _accepted,
    'retryBudget': 1,
    'responseStatus': _status,
  };

  void _begin(DioException error) {
    _failedRequest = error.requestOptions;
    _cause = error.error;
    _failureEnvelope = error;
  }

  void _accept(
    Response<Object?> response,
    CancelToken cancel, {
    required int finalStatus,
  }) {
    final failed = _failedRequest;
    final delivered = response.requestOptions;
    _accepted =
        failed != null &&
        finalStatus >= 200 &&
        finalStatus < 300 &&
        !cancel.isCancelled &&
        identical(failed.cancelToken, cancel) &&
        identical(delivered.cancelToken, cancel) &&
        identical(failed.extra[extraKey], this) &&
        identical(delivered.extra[extraKey], this) &&
        delivered.uri == failed.uri &&
        delivered.method == failed.method &&
        delivered.data == null;
    if (_accepted) _status = finalStatus;
  }
}

class SourceHostBridge {
  // All bridges in this isolate use the same two Android compute slots.
  static final _computations = SourceReadQueue<Object?>(
    limit: 2,
    perInstance: 2,
    maxWaiting: 32,
  );
  final Map<String, DateTime> _requestSlots = {};
  SourceHostBridge(
    this.store, {
    required this.platformCall,
    Dio? http,
    SourceSessionCache? sessionCache,
    this.webSocketConnector = connectSourceWebSocket,
  }) : sessionCache = sessionCache ?? SourceSessionCache(),
       http =
           http ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 8),
               receiveTimeout: const Duration(seconds: 20),
               followRedirects: false,
               validateStatus: (status) => status != null && status < 600,
             ),
           ) {
    this.http.interceptors.add(SourceScriptCache());
    if (http == null) {
      (this.http.httpClientAdapter as IOHttpClientAdapter).createHttpClient =
          () {
            final client = HttpClient()
              ..findProxy = SystemProxyManager.instance.findProxy;
            if (VideoPlaybackTrace.enabled) {
              VideoPlaybackTrace('http_client').mark('created');
              return _PlaybackTimingHttpClient(client);
            }
            return client;
          };
    }
  }
  final SourceStore store;
  final Dio http;
  final PlatformSourceCall platformCall;
  final SourceSessionCache sessionCache;
  final SourceWebSocketConnector webSocketConnector;
  final _manifestFingerprints = Expando<String>();

  /// Optional host callback wired by [SourceRegistry] to enforce per-instance
  /// read-only HTTP write blocking at the bridge layer.
  bool Function(String instanceId)? isReadOnlyInstance;

  Future<SourceWebSocketLease> openWebSocketLease(
    PluginManifest manifest,
    SourceInstance instance,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    void Function() checkCurrent,
  ) {
    SourceInstanceDirectory.requireBinding(manifest, instance);
    _permission(manifest, 'http');
    _permission(manifest, 'auth');
    if (!manifest.requiredHostCapabilities.contains('http.websocketLease')) {
      throw const PluginExecutionException('插件没有此能力的授权', code: 'permission');
    }
    return SourceWebSocketLease.open(
      arguments,
      authorize: (uri) =>
          checkUri(manifest, instance, uri, allowUserSlots: false),
      checkCurrent: checkCurrent,
      cancel: cancel,
      connector: webSocketConnector,
    );
  }

  static const credentialFields = [
    'accessToken',
    'refreshToken',
    'expiresAt',
    'userId',
    'accountName',
    'accountTier',
    'username',
    'apiKey',
    'folderId',
    'bearerToken',
    'costAcknowledged',
    'password',
    'authToken',
    'csrfToken',
    'codeVerifier',
    'clientId',
    'clientSecret',
  ];

  /// Only the host may grant [allowReadOnlyHttpWrite] for account lifecycle
  /// requests. Plugin arguments never grant this permission.
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String operation,
    Map<String, dynamic> arguments,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) async {
    SourceInstanceDirectory.requireBinding(manifest, instance);
    switch (operation) {
      case 'sessionCache':
        _permission(manifest, 'auth');
        if (!instance.enabled) {
          throw const PluginExecutionException('此来源已禁用', code: 'disabled');
        }
        final scope = sha256
            .convert(
              utf8.encode(
                jsonEncode([
                  _manifestFingerprints[manifest] ??= sha256
                      .convert(utf8.encode(jsonEncode(manifest.toJson())))
                      .toString(),
                  instance.config,
                  store.secrets.revision(instance.id),
                  SystemProxyManager.instance.contextKey,
                  arguments['_hostContext'],
                ]),
              ),
            )
            .toString();
        return sessionCache.call(instance.id, scope, arguments);
      case 'html':
        _permission(manifest, 'http');
        final collections = jsonMaps(arguments['groups']).any(
          (group) =>
              group['requireComplete'] == true ||
              jsonMaps(group['fields']).any(
                (field) =>
                    field['all'] == true || field['previousLabel'] == true,
              ),
        );
        if (collections &&
            !manifest.requiredHostCapabilities.contains('html.collections')) {
          throw const PluginExecutionException(
            'HTML collections require a declared capability',
            code: 'permission',
          );
        }
        return extractHtml(arguments);
      case 'http':
        _permission(manifest, 'http');
        final httpArgs = arguments.containsKey('_hostAllowReadOnlyHttpWrite')
            ? ({...arguments}..remove('_hostAllowReadOnlyHttpWrite'))
            : arguments;
        if (!allowReadOnlyHttpWrite &&
            isReadOnlyInstance?.call(instance.id) == true) {
          final method = '${httpArgs['method'] ?? 'GET'}'.toUpperCase();
          if (!const {'GET', 'HEAD', 'OPTIONS'}.contains(method)) {
            throw const PluginExecutionException(
              '只读模式已拦截远端写入请求',
              code: 'capability_disabled',
            );
          }
        }
        if (httpArgs['readErrorAsResult'] == true) {
          if (!manifest.requiredHostCapabilities.contains(
            'http.readErrorResult',
          )) {
            throw const PluginExecutionException(
              '插件没有此能力的授权',
              code: 'permission',
            );
          }
          final method = '${httpArgs['method'] ?? 'GET'}'.toUpperCase();
          if (!const {'GET', 'HEAD'}.contains(method) ||
              httpArgs['data'] != null) {
            throw const PluginExecutionException(
              '仅无请求体的读取支持此错误回执',
              code: 'query',
            );
          }
          try {
            return await request(manifest, instance, httpArgs, cancel);
          } on PluginExecutionException catch (error) {
            if (!const {
              'network',
              'auth',
              'permission',
              'rate_limit',
              'content',
              'verification_required',
              'plugin',
              'query',
            }.contains(error.code)) {
              rethrow;
            }
            return {
              'status': 0,
              'readError': {'code': error.code},
            };
          }
        }
        return request(manifest, instance, httpArgs, cancel);
      case 'compute':
        _permission(manifest, 'compute');
        _permission(manifest, 'http');
        if (arguments['kind'] != 'wasm' ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch('${arguments['sha256']}') ||
            arguments['adapter'] is! String ||
            utf8.encode(arguments['adapter'] as String).length > 64 * 1024 ||
            utf8
                    .encode(
                      jsonEncode([
                        arguments['environment'],
                        arguments['input'],
                      ]),
                    )
                    .length >
                64 * 1024) {
          throw const PluginExecutionException('计算参数无效', code: 'query');
        }
        final module = await request(manifest, instance, {
          'url': arguments['url'],
          'responseType': 'wasm',
          'maxBytes': 256 * 1024,
          'redirectPolicy': 'reject',
        }, cancel);
        if (module['status'] != 200 || module['data'] is! List<int>) {
          throw const PluginExecutionException('计算模块不可用', code: 'content');
        }
        final bytes = module['data'] as List<int>;
        if (sha256.convert(bytes).toString() != arguments['sha256']) {
          throw const PluginExecutionException('计算模块摘要不匹配', code: 'content');
        }
        if (cancel.isCancelled) {
          throw const PluginExecutionException('请求已取消', code: 'cancelled');
        }
        // A compute_busy response precedes execution. Only replay this
        // pure computation, never the plugin operation or an HTTP write.
        return _computations.run(instance.id, Object(), cancel, (token) async {
          for (var attempt = 0; ; attempt++) {
            _checkHttpCancellation(token);
            try {
              return await platformCall(instance, 'compute', {
                'moduleBase64': base64Encode(bytes),
                'adapter': arguments['adapter'],
                'environment': arguments['environment'],
                'input': arguments['input'],
              }, token);
            } on PluginExecutionException catch (error) {
              if (error.code != 'compute_busy' || attempt >= 2) rethrow;
              await _waitForHttpDelay(
                Duration(milliseconds: 80 * (attempt + 1)),
                token,
              );
            }
          }
        });
      case 'credentials':
        _permission(manifest, 'secrets');
        final values = <String, String>{};
        for (final field in credentialFields) {
          final value = await store.secrets.read(instance.id, field);
          if (value != null) {
            values[field] = value;
          }
        }
        return values;
      case 'secretWrite':
      case 'secretDelete':
        final field = arguments['field'] as String;
        checkSecretAccess(manifest, field);
        if (operation == 'secretWrite') {
          await store.secrets.write(
            instance.id,
            field,
            '${arguments['value']}',
          );
        } else {
          await store.secrets.delete(instance.id, field);
        }
        sessionCache.clearInstance(instance.id);
        return {'ok': true};
      case 'crypto':
        _permission(manifest, 'auth');
        return _crypto(arguments);
      case 'text':
        _permission(manifest, 'auth');
        if (arguments['kind'] != 'twitterWeighted' ||
            arguments['text'] is! String ||
            (arguments['text'] as String).length > 10000) {
          throw const PluginExecutionException('文本验证参数无效', code: 'query');
        }
        return platformCall(instance, operation, arguments, cancel);
      case 'steamWorkshop':
        _permission(manifest, 'steamWorkshop');
        _permission(manifest, 'auth');
        _permission(manifest, 'secrets');
        if (!manifest.requiredHostCapabilities.contains(
          'steam.workshopClient',
        )) {
          throw const PluginExecutionException(
            '插件没有此能力的授权',
            code: 'permission',
          );
        }
        return platformCall(instance, 'steamWorkshop', arguments, cancel);
      case 'media':
      case 'documents':
      case 'webdav':
      case 'smb':
        _permission(manifest, operation);
        return platformCall(instance, operation, arguments, cancel);
      default:
        throw const PluginExecutionException('插件申请了未知宿主能力', code: 'permission');
    }
  }

  void _permission(PluginManifest manifest, String permission) {
    if (!manifest.permissions.contains(permission)) {
      throw const PluginExecutionException('插件没有此能力的授权', code: 'permission');
    }
  }

  void checkSecretAccess(PluginManifest manifest, String field) {
    _permission(manifest, 'secrets');
    if (!credentialFields.contains(field)) {
      throw const PluginExecutionException(
        '凭据字段不在 SDK 范围内',
        code: 'permission',
      );
    }
  }

  static void stripCredentialHeaders(Map<String, String> headers) {
    headers.removeWhere(
      (key, _) => const {
        'authorization',
        'proxy-authorization',
        'cookie',
        'x-csrf-token',
      }.contains(key.toLowerCase()),
    );
  }

  SourceDomainAuthorization checkUri(
    PluginManifest manifest,
    SourceInstance instance,
    Uri uri, {
    bool allowUserSlots = true,
    bool requireCredentials = false,
  }) {
    if (!{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const PluginExecutionException('来源请求地址无效', code: 'permission');
    }
    final configured = Uri.tryParse('${instance.config['baseUrl'] ?? ''}');
    final allowed = manifest.domains.any((domain) {
      if (domain == '@configured') {
        return configured != null &&
            configured.hasScheme &&
            configured.host.isNotEmpty &&
            configured.origin == uri.origin;
      }
      if (uri.scheme != 'https' || uri.port != 443) {
        return false;
      }
      if (domain.startsWith('*.')) {
        return uri.host.endsWith(domain.substring(1));
      }
      return domain == uri.host;
    });
    if (allowed) {
      return SourceDomainAuthorization.signedManifest;
    }
    if (allowUserSlots &&
        uri.scheme == 'https' &&
        uri.port == 443 &&
        manifest.domainSlots.isNotEmpty &&
        instance.userGrantedDomains.isNotEmpty) {
      final slotById = {for (final slot in manifest.domainSlots) slot.id: slot};
      for (final grant in instance.userGrantedDomains) {
        final slot = slotById[grant.slotId];
        if (slot == null || !slot.isActiveForConfig(instance.config)) continue;
        if (grant.host.startsWith('*.') && !slot.allowsWildcard) continue;
        if (!SourceDomainHostValidator.matchesHost(grant.host, uri.host)) {
          continue;
        }
        final effectiveCredentials =
            slot.allowCredentials &&
            grant.allowCredentials &&
            (!slot.requiresExplicitConfirm || grant.confirmedCredentials);
        if (slot.allowCredentials &&
            grant.allowCredentials &&
            slot.requiresExplicitConfirm &&
            !grant.confirmedCredentials) {
          throw const PluginExecutionException(
            '请求域名超出插件授权范围',
            code: 'permission',
          );
        }
        if (requireCredentials && !effectiveCredentials) {
          continue;
        }
        return SourceDomainAuthorization(
          kind: SourceDomainAuthorizationKind.userGrantedSlot,
          allowCredentials: effectiveCredentials,
          allowRedirects: false,
          slotId: slot.id,
        );
      }
    }
    throw const PluginExecutionException('请求域名超出插件授权范围', code: 'permission');
  }

  void _checkHttpCancellation(CancelToken cancel) {
    if (cancel.isCancelled) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
  }

  Future<void> _waitForHttpDelay(Duration delay, CancelToken cancel) async {
    _checkHttpCancellation(cancel);
    final completed = Completer<void>();
    final timer = Timer(delay, () => completed.complete());
    try {
      await Future.any([completed.future, cancel.whenCancel]);
    } finally {
      timer.cancel();
    }
    _checkHttpCancellation(cancel);
  }

  Future<void> _waitForRequestSlot(
    Uri uri,
    int interval,
    CancelToken cancel,
  ) async {
    _checkHttpCancellation(cancel);
    if (interval > 0) {
      final now = DateTime.now();
      final next = _requestSlots[uri.origin] ?? now;
      final start = next.isAfter(now) ? next : now;
      _requestSlots[uri.origin] = start.add(Duration(milliseconds: interval));
      final wait = start.difference(now);
      if (wait > Duration.zero) {
        await _waitForHttpDelay(wait, cancel);
      }
      _checkHttpCancellation(cancel);
    }
  }

  Future<Map<String, dynamic>> request(
    PluginManifest manifest,
    SourceInstance instance,
    Map<String, dynamic> arguments,
    CancelToken cancel,
  ) async {
    SourceInstanceDirectory.requireBinding(manifest, instance);
    var uri = Uri.parse(arguments['url'] as String);
    final initialAuth = checkUri(manifest, instance, uri);
    final cookieNames = arguments['responseCookieNames'];
    if (cookieNames != null) {
      _permission(manifest, 'auth');
      if (!initialAuth.allowCredentials) {
        throw const PluginExecutionException('此域名不允许读取凭据', code: 'permission');
      }
      if (uri.scheme != 'https' ||
          arguments['redirectPolicy'] != 'reject' ||
          cookieNames is! List ||
          cookieNames.length > 16 ||
          cookieNames.any(
            (v) =>
                v is! String || !RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(v),
          )) {
        throw const PluginExecutionException('Cookie 读取参数无效', code: 'query');
      }
    }
    final interval = (arguments['minimumIntervalMs'] as num? ?? 0)
        .toInt()
        .clamp(0, 60000);
    final profile =
        VideoPlaybackTrace.enabled && arguments['_hostHttpTiming'] == true;
    final slotClock = profile ? (Stopwatch()..start()) : null;
    final httpClock = profile ? Stopwatch() : null;
    await _waitForRequestSlot(uri, interval, cancel);
    slotClock?.stop();
    final query = jsonMap(arguments['query']);
    final headers = jsonMap(
      arguments['headers'],
    ).map((key, value) => MapEntry(key, '$value'));
    // Legacy Danbooru parsers pass query credentials; keep them off URLs/logs.
    if (query.containsKey('login') && query.containsKey('api_key')) {
      if (!initialAuth.allowCredentials) {
        throw const PluginExecutionException('此域名不允许携带凭据', code: 'permission');
      }
      headers['Authorization'] =
          'Basic ${base64Encode(utf8.encode('${query.remove('login')}:${query.remove('api_key')}'))}';
    }
    if (!initialAuth.allowCredentials) {
      stripCredentialHeaders(headers);
    }
    if (query.isNotEmpty) {
      uri = uri.replace(
        queryParameters: {
          ...uri.queryParameters,
          ...query.map(
            (key, value) => MapEntry(
              key,
              value is List ? value.map((item) => '$item').toList() : '$value',
            ),
          ),
        },
      );
    }
    var method = '${arguments['method'] ?? 'GET'}'.toUpperCase();
    var data = arguments['data'];
    final readOnly = (method == 'GET' || method == 'HEAD') && data == null;
    final recovery = SourceHttpReadRecovery._();
    var tlsReadRetried = false;
    Response<Object?>? recoveredResponse;
    final textResponse = arguments['responseType'] == 'text';
    final boundedJson = data is FormData && arguments['responseType'] == 'json';
    final wasmResponse = arguments['responseType'] == 'wasm';
    final xmlResponse = arguments['responseType'] == 'xmlRecords';
    if (xmlResponse &&
        (!readOnly ||
            method != 'GET' ||
            !manifest.requiredHostCapabilities.contains('http.xmlRecords'))) {
      throw const PluginExecutionException(
        'XML records are not authorized',
        code: 'permission',
      );
    }
    final maxBytes = (arguments['maxBytes'] as num? ?? 1024 * 1024)
        .toInt()
        .clamp(1, 1024 * 1024);
    try {
      for (var redirects = 0; redirects <= 4; redirects++) {
        _checkHttpCancellation(cancel);
        final stepAuth = checkUri(manifest, instance, uri);
        if (!stepAuth.allowCredentials) {
          stripCredentialHeaders(headers);
        }
        Future<Response<Object?>> send() => http.requestUri<Object?>(
          uri,
          data: data,
          options: Options(
            method: method,
            responseType:
                textResponse || wasmResponse || xmlResponse || boundedJson
                ? ResponseType.stream
                : ResponseType.json,
            headers: headers,
            extra: {
              'wowgallery.tlsReadRetry': tlsReadRetried,
              SourceHttpReadRecovery.extraKey: recovery,
              SourceScriptCache.scopeKey: jsonEncode([
                manifest.toJson(),
                {...instance.toJson()}..remove('navigation'),
              ]),
            },
            followRedirects: false,
            validateStatus: (status) => status != null && status < 600,
            contentType: arguments['contentType'] as String?,
          ),
          cancelToken: cancel,
        );
        Response<Object?> response;
        try {
          httpClock?.start();
          response = await send();
        } on DioException catch (error) {
          httpClock?.stop();
          final cause = error.error;
          if (!readOnly ||
              uri.scheme != 'https' ||
              tlsReadRetried ||
              cancel.isCancelled ||
              error.requestOptions.uri != uri ||
              !{'GET', 'HEAD'}.contains(error.requestOptions.method) ||
              error.requestOptions.data != null ||
              !identical(error.requestOptions.cancelToken, cancel) ||
              error.type != DioExceptionType.unknown ||
              cause is! HandshakeException ||
              cause.message != 'Connection terminated during handshake' ||
              cause.osError != null) {
            rethrow;
          }
          // A handshake ended before HTTP began. One new attempt shares the
          // original cancellation context and the origin's normal rate limit.
          // The single budget also spans redirects; TLS verification is intact.
          tlsReadRetried = true;
          recovery._begin(error);
          await _waitForHttpDelay(const Duration(milliseconds: 250), cancel);
          _checkHttpCancellation(cancel);
          _permission(manifest, 'http');
          checkUri(manifest, instance, uri);
          slotClock?.start();
          await _waitForRequestSlot(uri, interval, cancel);
          slotClock?.stop();
          checkUri(manifest, instance, uri);
          httpClock?.start();
          response = await send();
          _checkHttpCancellation(cancel);
          _permission(manifest, 'http');
          checkUri(manifest, instance, uri);
          recoveredResponse = response;
        }
        httpClock?.stop();
        final status = response.statusCode ?? 500;
        if (status >= 300 &&
            status < 400 &&
            response.headers.value('location') != null) {
          if (arguments['redirectPolicy'] == 'reject' ||
              !stepAuth.allowRedirects) {
            if (response.data is ResponseBody) {
              await (response.data as ResponseBody).stream
                  .listen((_) {})
                  .cancel();
            }
            throw const PluginExecutionException(
              '此请求不允许重定向，请核对来源协议',
              code: 'redirect',
            );
          }
          if ((textResponse || wasmResponse) && response.data is ResponseBody) {
            await (response.data as ResponseBody).stream
                .listen((_) {})
                .cancel();
          }
          final next = uri.resolve(response.headers.value('location')!);
          checkUri(manifest, instance, next);
          if (next.origin != uri.origin) {
            if (data != null &&
                status != 303 &&
                !((status == 301 || status == 302) && method == 'POST')) {
              throw const PluginExecutionException(
                '包含请求体的跨域重定向被拒绝',
                code: 'permission',
              );
            }
            headers.removeWhere(
              (key, _) => {
                'authorization',
                'cookie',
                'x-csrf-token',
              }.contains(key.toLowerCase()),
            );
          }
          if (status == 303 ||
              ((status == 301 || status == 302) && method == 'POST')) {
            method = 'GET';
            data = null;
          }
          uri = next;
          continue;
        }
        if (status == 401 && arguments['clearOn401'] == true) {
          await store.secrets.delete(
            instance.id,
            '${arguments['authField'] ?? 'accessToken'}',
          );
        }
        Object? responseData = response.data;
        if (textResponse || wasmResponse || xmlResponse || boundedJson) {
          final body = responseData as ResponseBody;
          final type =
              response.headers.value('content-type')?.toLowerCase() ?? '';
          final declared =
              int.tryParse(response.headers.value('content-length') ?? '') ?? 0;
          final xmlMime = type.split(';').first.trim();
          if (!(xmlResponse
                  ? xmlMime == 'text/xml' || xmlMime == 'application/xml'
                  : boundedJson
                  ? xmlMime == 'application/json'
                  : wasmResponse
                  ? type.startsWith('application/wasm') ||
                        type.startsWith('application/octet-stream')
                  : type.startsWith('text/html') ||
                        type.startsWith('text/plain') ||
                        type.startsWith('text/javascript') ||
                        type.startsWith('application/javascript') ||
                        type.startsWith('application/xhtml+xml')) ||
              declared > maxBytes) {
            await body.stream.listen((_) {}).cancel();
            throw const PluginExecutionException(
              '网页类型或大小超出读取范围',
              code: 'content',
            );
          }
          final bytes = <int>[];
          await for (final chunk in body.stream) {
            if (cancel.isCancelled) {
              throw const PluginExecutionException('请求已取消', code: 'cancelled');
            }
            if (bytes.length + chunk.length > maxBytes) throw _httpBodyTooLarge;
            bytes.addAll(chunk);
          }
          final xmlDeflate =
              xmlResponse &&
              response.headers
                      .value(HttpHeaders.contentEncodingHeader)
                      ?.trim()
                      .toLowerCase() ==
                  'deflate';
          if (xmlDeflate) _checkHttpCancellation(cancel);
          responseData = boundedJson
              ? jsonDecode(utf8.decode(bytes))
              : wasmResponse
              ? bytes
              : xmlResponse
              ? _xmlRecords(
                  xmlDeflate ? _decodeXmlDeflate(bytes, maxBytes) : bytes,
                )
              : utf8.decode(bytes, allowMalformed: true);
        }
        final result = {
          'status': status,
          'data': responseData,
          'headers': {'retry-after': response.headers.value('retry-after')},
          // Only the isolated playback trace requests these numeric timings.
          if (profile)
            '_timing': {
              'slotMs': slotClock!.elapsedMilliseconds,
              'httpMs': httpClock!.elapsedMilliseconds,
              'tlsRetries': tlsReadRetried ? 1 : 0,
            },
          if (cookieNames != null)
            'cookies': _responseCookies(
              uri,
              response.headers,
              cookieNames as List,
            ),
        };
        if (recoveredResponse != null && status >= 200 && status < 300) {
          // Streamed text/WASM is not delivered at headers. Accept only after
          // its bounded body (and any permitted redirect chain) completed.
          _checkHttpCancellation(cancel);
          _permission(manifest, 'http');
          checkUri(manifest, instance, recoveredResponse.requestOptions.uri);
          checkUri(manifest, instance, uri);
          recovery._accept(recoveredResponse, cancel, finalStatus: status);
        }
        return result;
      }
      throw const PluginExecutionException('重定向次数过多', code: 'network');
    } on DioException catch (error) {
      throw PluginExecutionException(
        CancelToken.isCancel(error) ? '请求已取消' : '网络请求失败，请检查连接和代理',
        code: CancelToken.isCancel(error) ? 'cancelled' : 'network',
      );
    }
  }

  Map<String, String> _responseCookies(Uri uri, Headers headers, List names) {
    final values = <String, String>{};
    for (final raw in headers['set-cookie'] ?? const <String>[]) {
      if (raw.length > 8192) continue;
      try {
        final cookie = Cookie.fromSetCookieValue(raw);
        final domain = cookie.domain?.toLowerCase().replaceFirst(
          RegExp(r'^\.'),
          '',
        );
        if (!names.contains(cookie.name) ||
            (domain != null &&
                domain != uri.host &&
                !(domain.contains('.') && uri.host.endsWith('.$domain'))) ||
            cookie.value.length > 4096 ||
            !RegExp(
              r'^[\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]*$',
            ).hasMatch(cookie.value)) {
          continue;
        }
        values[cookie.name] = cookie.value;
      } on FormatException {
        // Ignore malformed upstream cookies without exposing their contents.
      }
    }
    return values;
  }

  Map<String, dynamic> _crypto(Map<String, dynamic> arguments) {
    switch (arguments['kind']) {
      case 'pkce':
        final random = Random.secure();
        final verifier = base64UrlEncode(
          List.generate(48, (_) => random.nextInt(256)),
        ).replaceAll('=', '');
        return {
          'verifier': verifier,
          'challenge': base64UrlEncode(
            sha256.convert(ascii.encode(verifier)).bytes,
          ).replaceAll('=', ''),
        };
      case 'clientTime':
        return {
          'time':
              '${DateTime.now().toUtc().toIso8601String().split('.').first}+00:00',
        };
      case 'md5':
        return {
          'value': md5.convert(utf8.encode('${arguments['text']}')).toString(),
        };
      case 'md5Batch':
        final rawTexts = arguments['texts'];
        if (rawTexts is! List || rawTexts.length > 1000) {
          throw const PluginExecutionException('批量摘要输入超过数量限制');
        }
        final values = <String>[];
        for (final entry in rawTexts) {
          if (entry is! String) {
            throw const PluginExecutionException('批量摘要输入必须是字符串');
          }
          final encoded = utf8.encode(entry);
          if (encoded.length > 4096) {
            throw const PluginExecutionException('批量摘要单项超过大小限制');
          }
          values.add(md5.convert(encoded).toString());
        }
        return {'values': values};
      case 'sha256':
        final text = '${arguments['text'] ?? ''}';
        if (utf8.encode(text).length > 16384) {
          throw const PluginExecutionException('摘要输入超过大小限制');
        }
        return {'value': sha256.convert(utf8.encode(text)).toString()};
      case 'hmacSha256':
        final rawKey = arguments['key'];
        final rawMessage = arguments['message'];
        if (rawKey is! String || rawMessage is! String) {
          throw const PluginExecutionException('HMAC 参数类型无效');
        }
        final keyBytes = utf8.encode(rawKey);
        final msgBytes = utf8.encode(rawMessage);
        if (keyBytes.isEmpty || keyBytes.length > 4096) {
          throw const PluginExecutionException('HMAC 密钥长度超出限制');
        }
        if (msgBytes.length > 16384) {
          throw const PluginExecutionException('HMAC 消息长度超出限制');
        }
        return {'value': Hmac(sha256, keyBytes).convert(msgBytes).toString()};
      case 'randomHex':
        final rawBytes = arguments['bytes'];
        final count = rawBytes is int ? rawBytes : 16;
        if (count < 8 || count > 64) {
          throw const PluginExecutionException('随机字节数超出范围');
        }
        final random = Random.secure();
        final buf = StringBuffer();
        for (var i = 0; i < count; i++) {
          buf.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
        }
        return {'value': buf.toString()};
      default:
        throw const PluginExecutionException('未知加密辅助操作');
    }
  }
}

// The pinned Dio IO adapter only needs openUrl, the connection timeout and
// close from this supplied client. The underlying client still owns proxy
// routing, TLS, pooling and the actual request/response streams.
class _PlaybackTimingHttpClient implements HttpClient {
  _PlaybackTimingHttpClient(this._client);

  final HttpClient _client;
  final _connections = <(String, int, int)>{};

  @override
  Duration? get connectionTimeout => _client.connectionTimeout;

  @override
  set connectionTimeout(Duration? value) => _client.connectionTimeout = value;

  @override
  void close({bool force = false}) => _client.close(force: force);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final requestTiming = VideoPlaybackTrace.currentCdn;
    if (requestTiming == null) return _client.openUrl(method, url);
    final (:trace, :request, :upstream) = requestTiming;
    trace.mark('adapter_open_begin', request: request, count: upstream);
    final opened = await _client.openUrl(method, url);
    var kind = 'unknown';
    final connection = opened.connectionInfo;
    if (connection != null) {
      if (_connections.length >= 128) _connections.clear();
      final first = _connections.add((
        connection.remoteAddress.address,
        connection.remotePort,
        connection.localPort,
      ));
      kind = first ? 'first_seen' : 'seen';
    }
    trace.mark(
      'adapter_open_ready',
      request: request,
      count: upstream,
      kind: kind,
    );
    return opened;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
