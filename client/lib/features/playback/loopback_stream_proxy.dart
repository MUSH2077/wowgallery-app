import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../plugins/host_bridge/memory_lru_cache.dart';

class LoopbackProxyRequest {
  const LoopbackProxyRequest({
    required this.method,
    required this.path,
    required this.query,
    this.range,
  });

  final String method;
  final String path;
  final Map<String, String> query;
  final String? range;
}

class LoopbackProxyResponse {
  const LoopbackProxyResponse({
    required this.status,
    required this.contentType,
    this.headers = const {},
    this.bodyBytes,
    this.bodyCacheKey,
    this.releaseAfterSend = false,
  });

  final int status;
  final String contentType;
  final Map<String, String> headers;
  final Uint8List? bodyBytes;
  final String? bodyCacheKey;
  final bool releaseAfterSend;
}

typedef LoopbackProxyHandler =
    Future<LoopbackProxyResponse> Function(LoopbackProxyRequest request);

class _ProxySession {
  _ProxySession({
    required this.token,
    required this.handler,
    required this.cache,
  });

  final String token;
  final LoopbackProxyHandler handler;
  final MemoryLruByteCache? cache;
}

/// Localhost-only ephemeral HTTP stream proxy for dynamic M3U8, signed URL
/// renewal, and decrypted byte-range seeking (T-07).
class LoopbackStreamProxy {
  LoopbackStreamProxy({Random? random}) : _random = random ?? Random.secure();

  final Random _random;
  HttpServer? _server;
  final Map<String, _ProxySession> _sessions = <String, _ProxySession>{};

  bool get isRunning => _server != null;
  int get port => _server?.port ?? 0;

  Future<void> start() async {
    if (_server != null) return;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(_handleRequest);
  }

  String _generateToken() {
    final bytes = Uint8List.fromList(
      List<int>.generate(24, (_) => _random.nextInt(256)),
    );
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  /// Registers an isolated playback session and returns its token-scoped base URI.
  Future<({String token, Uri baseUri})> openSession({
    required LoopbackProxyHandler handler,
    MemoryLruByteCache? cache,
  }) async {
    await start();
    final token = _generateToken();
    _sessions[token] = _ProxySession(
      token: token,
      handler: handler,
      cache: cache,
    );
    final baseUri = Uri.parse('http://127.0.0.1:${_server!.port}/s/$token');
    return (token: token, baseUri: baseUri);
  }

  Uri buildStreamUri(String token, String streamPath) {
    if (_server == null) {
      throw StateError('LoopbackStreamProxy is not running');
    }
    final normalized = streamPath.startsWith('/') ? streamPath : '/$streamPath';
    return Uri.parse('http://127.0.0.1:${_server!.port}/s/$token$normalized');
  }

  void closeSession(String token) {
    _sessions.remove(token);
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final method = req.method.toUpperCase();
      if (method != 'GET' && method != 'HEAD') {
        req.response.statusCode = HttpStatus.methodNotAllowed;
        await req.response.close();
        return;
      }
      final segments = req.uri.pathSegments;
      if (segments.length < 2 || segments[0] != 's') {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      final token = segments[1];
      final session = _sessions[token];
      if (session == null) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }

      final streamPath = '/${segments.skip(2).join('/')}';
      final reply = await session.handler(
        LoopbackProxyRequest(
          method: method,
          path: streamPath,
          query: req.uri.queryParameters,
          range: req.headers.value(HttpHeaders.rangeHeader),
        ),
      );

      Uint8List? payload = reply.bodyBytes;
      if (payload == null && reply.bodyCacheKey != null) {
        payload = session.cache?.getBytes(reply.bodyCacheKey!);
        if (payload == null) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
      }

      req.response.statusCode = reply.status;
      req.response.headers.set(
        HttpHeaders.contentTypeHeader,
        reply.contentType,
      );
      reply.headers.forEach((k, v) {
        req.response.headers.set(k, v);
      });
      if (payload != null) {
        req.response.headers.contentLength = payload.length;
        if (method != 'HEAD') {
          req.response.add(payload);
        }
      }
      await req.response.flush();
      await req.response.close();

      if (reply.releaseAfterSend && reply.bodyCacheKey != null) {
        session.cache?.remove(reply.bodyCacheKey!);
      }
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.badGateway;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    _sessions.clear();
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
  }
}
