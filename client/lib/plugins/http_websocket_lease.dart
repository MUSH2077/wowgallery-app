import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../core/network/system_proxy.dart';
import 'plugin_runtime.dart';

typedef SourceWebSocketConnector =
    Future<WebSocket> Function(
      Uri uri,
      Map<String, String> headers,
      String protocol,
      HttpClient client,
      void Function(Socket) takeSocket,
      void Function() checkCurrent,
    );

/// Native upgrade seam. Never follows redirects or exposes a credential-bearing URL.
Future<WebSocket> connectSourceWebSocket(
  Uri uri,
  Map<String, String> headers,
  String protocol,
  HttpClient client,
  void Function(Socket) takeSocket,
  void Function() checkCurrent,
) async {
  checkCurrent();
  final random = Random.secure();
  final key = base64Encode(List<int>.generate(16, (_) => random.nextInt(256)));
  final request = await client.getUrl(uri);
  checkCurrent();
  request.followRedirects = false;
  headers.forEach(request.headers.set);
  request.headers.set('Upgrade', 'websocket');
  request.headers.set('Connection', 'Upgrade');
  request.headers.set('Sec-WebSocket-Version', '13');
  request.headers.set('Sec-WebSocket-Key', key);
  request.headers.set('Sec-WebSocket-Protocol', protocol);
  final response = await request.close();
  if (response.statusCode != 101) {
    checkCurrent();
    throw SourceWebSocketLease.unavailable();
  }
  // A 101 response has left the HTTP pool. Own it before any guard can throw.
  final socket = await response.detachSocket();
  try {
    checkCurrent();
    final accept = base64Encode(
      sha1
          .convert(utf8.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
          .bytes,
    );
    if (response.headers.value('sec-websocket-accept') != accept ||
        response.headers.value('sec-websocket-protocol') != protocol ||
        response.headers.value('upgrade')?.toLowerCase() != 'websocket' ||
        !(response.headers.value('connection') ?? '')
            .toLowerCase()
            .split(',')
            .map((v) => v.trim())
            .contains('upgrade') ||
        response.headers.value('sec-websocket-extensions') != null) {
      throw SourceWebSocketLease.unavailable();
    }
    takeSocket(socket);
    return WebSocket.fromUpgradedSocket(
      socket,
      serverSide: false,
      protocol: protocol,
      compression: CompressionOptions.compressionOff,
      maxPayloadLength: 16384,
    );
  } catch (_) {
    socket.destroy();
    rethrow;
  }
}

/// One bounded, receive-only connection owned by one interpreted operation.
/// Only readiness is returned to the plugin; frames and transports stay native.
class SourceWebSocketLease {
  SourceWebSocketLease._(this._checkContext, this._cancel) {
    _ready.future.ignore();
    unawaited(_cancel.whenCancel.then((_) => close()));
  }
  final void Function() _checkContext;
  final CancelToken _cancel;
  final _ready = Completer<void>();
  HttpClient? _client;
  Socket? _transport;
  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _lifetime;
  bool _closed = false, _welcomed = false;
  int _frames = 0, _bytes = 0;

  static PluginExecutionException unavailable() =>
      const PluginExecutionException('来源请求失败，请检查网络与登录状态', code: 'websocket');

  static bool _validMatch(Object? value) =>
      value is Map &&
      value.isNotEmpty &&
      value.length <= 8 &&
      value.entries.every(
        (e) =>
            e.key is String &&
            '${e.key}'.length <= 100 &&
            (e.value == null ||
                e.value is String ||
                e.value is bool ||
                e.value is num),
      ) &&
      utf8.encode(jsonEncode(value)).length <= 1024;
  static bool _matches(Map message, Map match) => match.entries.every(
    (e) => message.containsKey(e.key) && message[e.key] == e.value,
  );

  void check() {
    _checkContext();
    // Native HTTP profiling records request URLs, which may contain a session token.
    if (HttpClient.enableTimelineLogging) throw unavailable();
    if (_cancel.isCancelled || _closed) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    if (_welcomed && _socket?.readyState != WebSocket.open) throw unavailable();
  }

  static Future<SourceWebSocketLease> open(
    Map<String, dynamic> arguments, {
    required void Function(Uri) authorize,
    required void Function() checkCurrent,
    required CancelToken cancel,
    SourceWebSocketConnector connector = connectSourceWebSocket,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final uri = Uri.tryParse('${arguments['url'] ?? ''}');
    final protocol = arguments['protocol'];
    final match = arguments['readyMatch'];
    final failure = arguments['failureMatch'];
    final supplied = arguments['headers'];
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        utf8.encode(uri.toString()).length > 8192 ||
        protocol is! String ||
        !RegExp(r'^[A-Za-z0-9_.-]{1,100}$').hasMatch(protocol) ||
        !_validMatch(match) ||
        (failure != null && !_validMatch(failure)) ||
        supplied is! Map ||
        supplied.length > 16 ||
        utf8.encode(jsonEncode(supplied)).length > 16384) {
      throw const PluginExecutionException('来源请求地址无效', code: 'query');
    }
    final headers = <String, String>{};
    final seen = <String>{};
    for (final entry in supplied.entries) {
      final name = '${entry.key}', value = entry.value;
      final lower = name.toLowerCase();
      if (entry.key is! String ||
          !RegExp(r'^[A-Za-z0-9-]{1,100}$').hasMatch(name) ||
          !seen.add(lower) ||
          value is! String ||
          utf8.encode(value).length > 8192 ||
          value.contains('\r') ||
          value.contains('\n') ||
          {
            'host',
            'connection',
            'upgrade',
            'content-length',
            'transfer-encoding',
            'proxy-authorization',
          }.contains(lower) ||
          lower.startsWith('sec-websocket-')) {
        throw const PluginExecutionException('来源请求地址无效', code: 'query');
      }
      headers[name] = value;
    }
    authorize(uri);
    final lease = SourceWebSocketLease._(checkCurrent, cancel);
    try {
      lease.check();
      final client = HttpClient()
        ..userAgent = null
        ..connectionTimeout = timeout
        ..findProxy = SystemProxyManager.instance.findProxy;
      lease._client = client;
      final connecting = connector(uri, headers, protocol, client, (socket) {
        lease.check();
        lease._transport = socket;
      }, lease.check);
      unawaited(
        connecting.then<void>((socket) {
          if (lease._closed || cancel.isCancelled) {
            unawaited(socket.close().catchError((Object _) {}));
            lease._transport?.destroy();
          }
        }, onError: (Object _) {}),
      );
      final socket = await Future.any([
        connecting,
        cancel.whenCancel.then<WebSocket>((_) => throw unavailable()),
      ]).timeout(timeout);
      lease._socket = socket;
      lease.check();
      if (socket.protocol != protocol) throw unavailable();
      socket.pingInterval = const Duration(seconds: 3);
      lease._subscription = socket.listen(
        (event) {
          if (lease._closed) return;
          try {
            lease.check();
            if (event is! String || ++lease._frames > 16) throw unavailable();
            final size = utf8.encode(event).length;
            lease._bytes += size;
            if (size > 16384 || lease._bytes > 65536) throw unavailable();
            final message = jsonDecode(event);
            if (message is! Map) throw unavailable();
            if (failure is Map && _matches(message, failure)) {
              throw unavailable();
            }
            if (!lease._ready.isCompleted && _matches(message, match as Map)) {
              lease._ready.complete();
            }
          } catch (_) {
            lease._fail();
          }
        },
        onError: (Object _) => lease._fail(),
        onDone: () {
          if (!lease._closed) lease._fail();
        },
      );
      await Future.any([
        lease._ready.future,
        cancel.whenCancel.then<void>((_) => throw unavailable()),
      ]).timeout(timeout);
      lease.check();
      if (socket.readyState != WebSocket.open) throw unavailable();
      lease._welcomed = true;
      lease._lifetime = Timer(const Duration(seconds: 30), lease._fail);
      return lease;
    } catch (error) {
      await lease.close();
      if (error is PluginExecutionException) rethrow;
      throw unavailable();
    }
  }

  void _fail() {
    if (_closed) return;
    if (!_ready.isCompleted) _ready.completeError(unavailable());
    if (_welcomed && !_cancel.isCancelled) _cancel.cancel();
    unawaited(close());
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _lifetime?.cancel();
    if (!_ready.isCompleted) _ready.completeError(unavailable());
    unawaited(
      _socket?.close().catchError((Object _) {}) ?? Future<void>.value(),
    );
    _transport?.destroy();
    _client?.close(force: true);
    await _subscription?.cancel();
    _socket = null;
    _transport = null;
    _client = null;
  }
}
