import 'dart:convert';
import 'dart:typed_data';

import 'package:html/parser.dart' as html_parser;

import '../plugin_runtime.dart';
import 'memory_lru_cache.dart';
import 'sm3_and_crypto.dart';

typedef JsHostHttpTransport =
    Future<JsHostHttpReply> Function(JsHostHttpSpec request);

class JsHostHttpSpec {
  const JsHostHttpSpec({
    required this.url,
    required this.method,
    required this.headers,
    this.bodyBytes,
    this.followRedirects = true,
  });

  final Uri url;
  final String method;
  final Map<String, String> headers;
  final Uint8List? bodyBytes;
  final bool followRedirects;
}

class JsHostHttpReply {
  const JsHostHttpReply({
    required this.status,
    required this.headers,
    required this.bodyBytes,
    this.finalUrl,
  });

  final int status;
  final Map<String, String> headers;
  final Uint8List bodyBytes;
  final String? finalUrl;
}

/// Seven-group `host.*` capability dispatcher for `js-0.1` plugins (T-06).
class JsHostBridge {
  JsHostBridge({
    required this.allowedOrigins,
    required this.httpTransport,
    this.userConfiguredOrigins = const {},
    this.unrestricted = false,
    this.hostVersion = '0.4.0',
    this.platform = 'android',
    this.locale = 'zh-CN',
    this.brightness = 'dark',
    MemoryLruByteCache? cache,
    HostCryptoSuite? cryptoSuite,
    this.maxStorageKeys = 128,
    this.maxStorageBytes = 256 * 1024,
  }) : cache = cache ?? MemoryLruByteCache(),
       cryptoSuite = cryptoSuite ?? const HostCryptoSuite();

  final Set<String> allowedOrigins;
  final Set<String> userConfiguredOrigins;
  final bool unrestricted;
  final String hostVersion;
  final String platform;
  final String locale;
  final String brightness;
  final JsHostHttpTransport httpTransport;
  final MemoryLruByteCache cache;
  final HostCryptoSuite cryptoSuite;
  final int maxStorageKeys;
  final int maxStorageBytes;

  final Map<String, String> _storage = <String, String>{};
  final Map<String, String> _cookies = <String, String>{};

  bool isOriginAllowed(Uri uri) {
    if (unrestricted) return uri.scheme == 'http' || uri.scheme == 'https';
    if (uri.scheme != 'https') return false;
    final hostPort = uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
    final exact = 'https://$hostPort';
    final allPatterns = {...allowedOrigins, ...userConfiguredOrigins};
    for (final pattern in allPatterns) {
      if (pattern == exact) return true;
      if (pattern.startsWith('https://*.')) {
        final suffix = pattern.substring('https://*'.length);
        if (uri.host.endsWith(suffix) && uri.host.length > suffix.length) {
          return true;
        }
      }
    }
    return false;
  }

  /// Dispatches a `host.*` operation invoked from `JsPluginEngine`.
  Future<Object?> call(String operation, Map<String, dynamic> args) async {
    return switch (operation) {
      'runtime.info' => {
        'hostVersion': hostVersion,
        'apiVersion': '0.1',
        'platform': platform,
        'unrestricted': unrestricted,
        'locale': locale,
        'brightness': brightness,
      },
      'http.request' => _handleHttp(args),
      'cache.get' => _handleCacheGet(args),
      'cache.set' => _handleCacheSet(args),
      'cache.concat' => _handleCacheConcat(args),
      'cache.has' => cache.has(args['key'] as String),
      'cache.size' => cache.size(args['key'] as String),
      'cache.remove' => cache.remove(args['key'] as String),
      'cache.keys' => cache.keys(),
      'cache.clear' => (() {
        cache.clear();
        return null;
      })(),
      'storage.get' => _storage[args['key'] as String],
      'storage.set' => _handleStorageSet(args),
      'storage.remove' => (() {
        _storage.remove(args['key'] as String);
        return null;
      })(),
      'storage.keys' => _storage.keys.toList(growable: false),
      'storage.clear' => (() {
        _storage.clear();
        return null;
      })(),
      'cookies.get' => _cookies[Uri.parse(args['url'] as String).host] ?? '',
      'cookies.set' => (() {
        final host = Uri.parse(args['url'] as String).host;
        _cookies[host] = args['header']?.toString() ?? '';
        return null;
      })(),
      'cookies.clear' => (() {
        final url = args['url'] as String?;
        if (url == null) {
          _cookies.clear();
        } else {
          _cookies.remove(Uri.parse(url).host);
        }
        return null;
      })(),
      'html.select' => _handleHtmlSelect(args),
      'html.first' => (() {
        final list = _handleHtmlSelect(args);
        return list.isEmpty ? null : list.first;
      })(),
      'charset.encodeComponent' => Uri.encodeComponent(
        args['text']?.toString() ?? '',
      ),
      'charset.encodeForm' => Uri(
        queryParameters: Map<String, String>.from(
          (args['params'] as Map? ?? const {}).map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          ),
        ),
      ).query,
      'crypto.md5' => cryptoSuite.md5(_resolveCryptoInput(args['input'])),
      'crypto.sha1' => cryptoSuite.sha1(_resolveCryptoInput(args['input'])),
      'crypto.sha256' => cryptoSuite.sha256(_resolveCryptoInput(args['input'])),
      'crypto.sha512' => cryptoSuite.sha512(_resolveCryptoInput(args['input'])),
      'crypto.sm3' => cryptoSuite.sm3(_resolveCryptoInput(args['input'])),
      'crypto.hmacSha256' => cryptoSuite.hmacSha256(
        args['key'] as String,
        args['text'] as String,
        encoding: args['encoding'] as String? ?? 'hex',
      ),
      'crypto.aesCtrDecryptBatch' => _handleAesCtrBatch(args),
      _ => throw PluginExecutionException(
        '未知宿主能力调用：$operation',
        code: 'unsupported_host_operation',
      ),
    };
  }

  Future<Map<String, dynamic>> _handleHttp(Map<String, dynamic> args) async {
    final uri = Uri.parse(args['url'] as String);
    final method = (args['method'] as String? ?? 'GET').toUpperCase();
    if (!unrestricted && method != 'GET' && method != 'POST') {
      throw PluginExecutionException(
        'HTTP 方法 $method 需要开启宽松网络模式',
        code: 'permission',
      );
    }
    if (!isOriginAllowed(uri)) {
      throw PluginExecutionException(
        '拒绝访问未在权限清单声明的域名：${uri.origin}',
        code: 'permission',
      );
    }
    final headers = <String, String>{
      for (final entry in (args['headers'] as Map? ?? const {}).entries)
        entry.key.toString(): entry.value.toString(),
    };
    Uint8List? bodyBytes;
    if (args['body'] != null) {
      final rawBody = args['body'].toString();
      bodyBytes = args['bodyEncoding'] == 'base64'
          ? base64Decode(rawBody)
          : Uint8List.fromList(utf8.encode(rawBody));
    }
    final reply = await httpTransport(
      JsHostHttpSpec(
        url: uri,
        method: method,
        headers: headers,
        bodyBytes: bodyBytes,
        followRedirects: args['followRedirects'] != false,
      ),
    );
    final cacheKey = args['responseCacheKey'] as String?;
    if (cacheKey != null && cacheKey.isNotEmpty) {
      cache.setBytes(
        cacheKey,
        reply.bodyBytes,
        ttlMs: (args['responseCacheTtlMs'] as num?)?.toInt(),
      );
      return {
        'status': reply.status,
        'url': reply.finalUrl ?? uri.toString(),
        'headers': reply.headers,
        'body': '',
        'bodyCacheKey': cacheKey,
        'byteLength': reply.bodyBytes.length,
      };
    }
    final bodyStr = args['responseEncoding'] == 'base64'
        ? base64Encode(reply.bodyBytes)
        : utf8.decode(reply.bodyBytes, allowMalformed: true);
    return {
      'status': reply.status,
      'url': reply.finalUrl ?? uri.toString(),
      'headers': reply.headers,
      'body': bodyStr,
      'byteLength': reply.bodyBytes.length,
    };
  }

  String? _handleCacheGet(Map<String, dynamic> args) {
    final key = args['key'] as String;
    final offset = (args['offset'] as num?)?.toInt() ?? 0;
    final length = (args['length'] as num?)?.toInt();
    final bytes = cache.readSlice(key, offset, length);
    if (bytes == null) return null;
    final encoding = args['encoding'] as String? ?? 'utf8';
    return switch (encoding) {
      'base64' => base64Encode(bytes),
      'hex' => bytesToHex(bytes),
      _ => utf8.decode(bytes, allowMalformed: true),
    };
  }

  int _handleCacheSet(Map<String, dynamic> args) {
    final key = args['key'] as String;
    final value = args['value'] as String;
    final encoding = args['encoding'] as String? ?? 'utf8';
    final bytes = switch (encoding) {
      'base64' => base64Decode(value),
      'hex' => hexToBytes(value),
      _ => Uint8List.fromList(utf8.encode(value)),
    };
    return cache.setBytes(
      key,
      bytes,
      ttlMs: (args['ttlMs'] as num?)?.toInt(),
    );
  }

  int _handleCacheConcat(Map<String, dynamic> args) {
    final destKey = args['destKey'] as String;
    final parts = (args['parts'] as List? ?? const []);
    final chunks = <Uint8List>[];
    for (final part in parts) {
      final map = Map<String, dynamic>.from(part as Map);
      if (map.containsKey('cacheKey')) {
        final slice = cache.readSlice(
          map['cacheKey'] as String,
          (map['offset'] as num?)?.toInt() ?? 0,
          (map['length'] as num?)?.toInt(),
        );
        if (slice == null) {
          throw PluginExecutionException(
            '缓存键不存在：${map['cacheKey']}',
            code: 'cache_miss',
          );
        }
        chunks.add(slice);
      } else {
        final data = map['data'] as String;
        final enc = map['encoding'] as String? ?? 'utf8';
        chunks.add(
          enc == 'base64'
              ? base64Decode(data)
              : enc == 'hex'
              ? hexToBytes(data)
              : Uint8List.fromList(utf8.encode(data)),
        );
      }
    }
    return cache.concat(
      destKey,
      chunks,
      ttlMs: (args['ttlMs'] as num?)?.toInt(),
    );
  }

  Object? _handleStorageSet(Map<String, dynamic> args) {
    final key = args['key'] as String;
    final value = args['value']?.toString() ?? '';
    if (!_storage.containsKey(key) && _storage.length >= maxStorageKeys) {
      throw PluginExecutionException(
        '插件存储键数超过上限（$maxStorageKeys）',
        code: 'quota_exceeded',
      );
    }
    var total = utf8.encode(value).length;
    _storage.forEach((k, v) {
      if (k != key) total += utf8.encode(v).length;
    });
    if (total > maxStorageBytes) {
      throw PluginExecutionException(
        '插件存储容量超过上限（$maxStorageBytes B）',
        code: 'quota_exceeded',
      );
    }
    _storage[key] = value;
    return null;
  }

  List<Map<String, dynamic>> _handleHtmlSelect(Map<String, dynamic> args) {
    final doc = html_parser.parse(args['html']?.toString() ?? '');
    final selector = args['selector'] as String;
    final elements = doc.querySelectorAll(selector);
    return [
      for (final el in elements)
        {
          'text': el.text.trim(),
          'html': el.innerHtml,
          'outerHtml': el.outerHtml,
          'attrs': {
            for (final e in el.attributes.entries)
              e.key.toString(): e.value,
          },
        },
    ];
  }

  Uint8List _resolveCryptoInput(Object? input) {
    if (input is String) return Uint8List.fromList(utf8.encode(input));
    if (input is Map) {
      final map = Map<String, dynamic>.from(input);
      final key = map['cacheKey'] as String?;
      if (key != null) {
        final slice = cache.readSlice(
          key,
          (map['offset'] as num?)?.toInt() ?? 0,
          (map['length'] as num?)?.toInt(),
        );
        if (slice == null) {
          throw PluginExecutionException('缓存键不存在：$key', code: 'cache_miss');
        }
        return slice;
      }
    }
    throw const PluginExecutionException('无效的加解密输入', code: 'invalid_request');
  }

  Future<Map<String, dynamic>> _handleAesCtrBatch(
    Map<String, dynamic> args,
  ) async {
    final keyStr = args['key'] as String;
    final keyEncoding = args['keyEncoding'] as String? ?? 'hex';
    final keyBytes = keyEncoding == 'base64'
        ? base64Decode(keyStr)
        : hexToBytes(keyStr);
    final rawSegments = (args['segments'] as List? ?? const []);
    final segments = [
      for (final item in rawSegments)
        (() {
          final m = Map<String, dynamic>.from(item as Map);
          return AesCtrSegment(
            offset: (m['offset'] as num).toInt(),
            length: (m['length'] as num).toInt(),
            ivHex: m['iv'] as String,
            skipBytes: (m['skipBytes'] as num?)?.toInt() ?? 0,
          );
        })(),
    ];
    final res = await cryptoSuite.aesCtrDecryptBatch(
      cache: cache,
      keyBytes: keyBytes,
      sourceCacheKey: args['cacheKey'] as String,
      outputCacheKey: args['outputCacheKey'] as String,
      segments: segments,
      ttlMs: (args['ttlMs'] as num?)?.toInt(),
    );
    return {'cacheKey': res.cacheKey, 'byteLength': res.byteLength};
  }
}
