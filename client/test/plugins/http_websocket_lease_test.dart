import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/http_websocket_lease.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

const token = 'synthetic%2F+token';
const arguments = {
  'url': 'https://source.test/cable?remember_token=synthetic%252F%2Btoken',
  'protocol': 'fixture-v1',
  'readyMatch': {'type': 'welcome'},
  'failureMatch': {'type': 'disconnect'},
  'headers': {
    'Origin': 'https://source.test',
    'User-Agent': 'Fixture Browser',
    'Cookie': 'transport=synthetic',
  },
};

class LeaseFixtureBridge extends SourceHostBridge {
  LeaseFixtureBridge(super.store, SourceWebSocketConnector connector)
    : super(
        platformCall: (_, __, ___, ____) async => null,
        webSocketConnector: connector,
      );
  final reached = Completer<void>(), finish = Completer<void>();
  int httpCalls = 0;
  @override
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String operation,
    Map<String, dynamic> arguments,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) async {
    if (operation == 'http') {
      httpCalls++;
      reached.complete();
      await finish.future;
      return {'ok': true};
    }
    return super.call(
      manifest,
      instance,
      operation,
      arguments,
      cancel,
      allowReadOnlyHttpWrite: allowReadOnlyHttpWrite,
    );
  }
}

void main() {
  late HttpServer server;
  late List<WebSocket> sockets;
  late List<Completer<void>> ended;
  late List<Object?> sent;
  late CancelToken cancel;
  late Completer<void> connected;
  late void Function(WebSocket) onConnect;
  late bool redirect, omitProtocol, current;
  late bool invalidateAfterUpgrade;
  late int requests;
  SourceWebSocketLease? lease;

  setUp(() async {
    lease = null;
    sockets = [];
    ended = [];
    sent = [];
    connected = Completer<void>();
    cancel = CancelToken();
    redirect = false;
    omitProtocol = false;
    current = true;
    invalidateAfterUpgrade = false;
    requests = 0;
    onConnect = (socket) => socket.add(jsonEncode({'type': 'welcome'}));
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      expect(request.uri.path, '/cable');
      expect(request.uri.queryParameters['remember_token'], token);
      expect(request.headers.value('user-agent'), 'Fixture Browser');
      expect(request.headers.value('cookie'), 'transport=synthetic');
      expect(request.headers.value('origin'), 'https://source.test');
      if (redirect) {
        request.response.statusCode = 302;
        request.response.headers.set(
          'location',
          'http://127.0.0.1:${server.port}/forbidden',
        );
        await request.response.close();
        return;
      }
      if (invalidateAfterUpgrade) current = false;
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: omitProtocol
            ? null
            : (protocols) {
                expect(protocols.toList(), ['fixture-v1']);
                return 'fixture-v1';
              },
      );
      sockets.add(socket);
      final done = Completer<void>();
      ended.add(done);
      socket.listen(sent.add, onDone: done.complete);
      connected.complete();
      onConnect(socket);
    });
  });
  Future<WebSocket> connector(
    Uri uri,
    Map<String, String> headers,
    String protocol,
    HttpClient client,
    void Function(Socket) takeSocket,
    void Function() check,
  ) {
    client.findProxy = (_) => 'DIRECT';
    return connectSourceWebSocket(
      uri.replace(scheme: 'http', host: '127.0.0.1', port: server.port),
      headers,
      protocol,
      client,
      takeSocket,
      check,
    );
  }

  void check() {
    if (!current) {
      throw const PluginExecutionException('changed', code: 'auth_changed');
    }
  }

  Future<SourceWebSocketLease> open([
    Map<String, dynamic> args = arguments,
    Duration timeout = const Duration(seconds: 1),
  ]) => SourceWebSocketLease.open(
    args,
    authorize: (uri) => expect(uri.host, 'source.test'),
    checkCurrent: check,
    cancel: cancel,
    connector: connector,
    timeout: timeout,
  );
  tearDown(() async {
    await lease?.close();
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  });

  test(
    'readiness keeps the transport alive without sending subscriptions',
    () async {
      lease = await open();
      lease!.check();
      expect(sockets.single.readyState, WebSocket.open);
      expect(sent, isEmpty);
      await lease!.close();
      await ended.single.future.timeout(const Duration(seconds: 1));
    },
  );
  test('cancellation during upgrade closes a late transport', () async {
    onConnect = (_) {};
    final rejected = expectLater(
      open(),
      throwsA(isA<PluginExecutionException>()),
    );
    await connected.future;
    cancel.cancel();
    await rejected;
    await ended.single.future.timeout(const Duration(seconds: 1));
  });
  test('missing welcome times out without leaking the URL', () async {
    onConnect = (_) {};
    await expectLater(
      open(arguments, const Duration(milliseconds: 150)),
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.toString().contains('synthetic'),
          'no session URL',
          false,
        ),
      ),
    );
    await ended.single.future.timeout(const Duration(seconds: 1));
  });
  test('changed account before welcome rejects the connection', () async {
    onConnect = (_) {};
    final rejected = expectLater(
      open(),
      throwsA(isA<PluginExecutionException>()),
    );
    await connected.future;
    current = false;
    sockets.single.add(jsonEncode({'type': 'welcome'}));
    await rejected;
    await ended.single.future.timeout(const Duration(seconds: 1));
  });
  test('redirect never sends the session URL to another location', () async {
    redirect = true;
    await expectLater(open(), throwsA(isA<PluginExecutionException>()));
    expect(requests, 1);
  });
  test('server must select the declared subprotocol', () async {
    omitProtocol = true;
    await expectLater(open(), throwsA(isA<PluginExecutionException>()));
    await connected.future.timeout(const Duration(seconds: 1));
    await ended.single.future.timeout(const Duration(seconds: 1));
  });
  test(
    'invalidation during HTTP upgrade still releases the detached socket',
    () async {
      invalidateAfterUpgrade = true;
      await expectLater(open(), throwsA(isA<PluginExecutionException>()));
      await connected.future.timeout(const Duration(seconds: 1));
      await ended.single.future.timeout(const Duration(seconds: 1));
    },
  );
  test('oversized frames fail before readiness', () async {
    onConnect = (socket) => socket.add('x' * 17000);
    await expectLater(open(), throwsA(isA<PluginExecutionException>()));
  });
  test('declared failure after welcome cancels the operation', () async {
    lease = await open();
    sockets.single.add(jsonEncode({'type': 'disconnect'}));
    await cancel.whenCancel.timeout(const Duration(seconds: 1));
    await ended.single.future.timeout(const Duration(seconds: 1));
  });
  test('network profiling stops before dispatching a token URL', () async {
    final old = HttpClient.enableTimelineLogging;
    HttpClient.enableTimelineLogging = true;
    try {
      await expectLater(open(), throwsA(isA<PluginExecutionException>()));
      expect(requests, 0);
    } finally {
      HttpClient.enableTimelineLogging = old;
    }
  });
  test('invalid transport URLs and reserved headers cannot dispatch', () async {
    for (final url in [
      'http://source.test/cable',
      'wss://source.test/cable',
      'https://a:b@source.test/cable',
      'https://source.test:444/cable',
      'https://source.test/cable#fragment',
    ]) {
      await expectLater(
        open({...arguments, 'url': url}),
        throwsA(isA<PluginExecutionException>()),
      );
    }
    for (final header in [
      'Host',
      'Proxy-Authorization',
      'Connection',
      'Sec-WebSocket-Key',
    ]) {
      await expectLater(
        open({
          ...arguments,
          'headers': {header: 'invalid'},
        }),
        throwsA(isA<PluginExecutionException>()),
      );
    }
    expect(requests, 0);
  });

  Future<(SourceRegistry, LeaseFixtureBridge)> registryFixture({
    List<String> permissions = const ['http', 'auth'],
    List<String> capabilities = const ['http.websocketLease'],
    List<String> domains = const ['source.test'],
    bool twice = false,
    bool writeSecret = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    await store.save(
      const SourceInstance(id: 'one', pluginId: 'fixture', name: 'One'),
    );
    final package = SourcePackage(
      PluginManifest.fromJson({
        'id': 'fixture',
        'name': 'Fixture',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': permissions,
        'domains': domains,
        'requiredHostCapabilities': capabilities,
      }),
      "Future<dynamic> sourcePlugin(Map r) async { if(r['operation']=='describe') return {}; await hostCall('websocket', ${jsonEncode(arguments)}); ${twice ? "await hostCall('websocket', ${jsonEncode(arguments)});" : ''} ${writeSecret ? "await hostCall('secretWrite', {'field':'accessToken','value':'synthetic'});" : ''} return await hostCall('http', {}); }",
    );
    final bridge = LeaseFixtureBridge(store, connector);
    return (
      SourceRegistry(
        store,
        PluginPackages(
          Directory.systemTemp,
          store.preferences,
          validate: (_) async {},
          bundled: {'fixture': package},
        ),
        bridge,
        PlatformSourceBridge(store),
        useHostPersistence: false,
      ),
      bridge,
    );
  }

  test(
    'real interpreter holds lease through HTTP and closes after completion',
    () async {
      final (registry, bridge) = await registryFixture();
      final response = registry.call('one', 'read', {});
      await bridge.reached.future.timeout(const Duration(seconds: 3));
      expect(sockets.single.readyState, WebSocket.open);
      bridge.finish.complete();
      expect(await response, {'ok': true});
      await ended.single.future.timeout(const Duration(seconds: 1));
    },
  );
  test(
    'instance change while awaiting welcome prevents subsequent HTTP',
    () async {
      onConnect = (_) {};
      final (registry, bridge) = await registryFixture();
      final rejected = expectLater(
        registry.call('one', 'read', {}),
        throwsA(isA<PluginExecutionException>()),
      );
      await connected.future;
      await registry.store.save(
        registry.store.find('one').copyWith(config: {'changed': true}),
      );
      sockets.single.add(jsonEncode({'type': 'welcome'}));
      await rejected;
      expect(bridge.httpCalls, 0);
      await ended.single.future.timeout(const Duration(seconds: 1));
    },
  );
  test('manifest capability, permissions and domain are required', () async {
    for (final config in [
      (
        {
          'permissions': <String>['http'],
        },
        'auth',
      ),
      ({'capabilities': <String>[]}, 'capability'),
      (
        {
          'domains': <String>['other.test'],
        },
        'domain',
      ),
    ]) {
      final (registry, bridge) = await registryFixture(
        permissions: config.$1['permissions'] ?? ['http', 'auth'],
        capabilities: config.$1['capabilities'] ?? ['http.websocketLease'],
        domains: config.$1['domains'] ?? ['source.test'],
      );
      await expectLater(
        registry.call('one', 'read', {}),
        throwsA(isA<PluginExecutionException>()),
        reason: config.$2,
      );
      expect(bridge.httpCalls, 0);
    }
    expect(requests, 0);
  });
  test('credential change before readiness prevents subsequent HTTP', () async {
    onConnect = (_) {};
    final (registry, bridge) = await registryFixture();
    final rejected = expectLater(
      registry.call('one', 'read', {}),
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'account guard',
          'auth_changed',
        ),
      ),
    );
    await connected.future;
    await registry.store.secrets.write(
      'one',
      'accessToken',
      'synthetic-replacement',
    );
    sockets.single.add(jsonEncode({'type': 'welcome'}));
    await rejected;
    expect(bridge.httpCalls, 0);
    await ended.single.future.timeout(const Duration(seconds: 1));
  });
  test(
    'credentials cannot be changed while a lease binds the old session',
    () async {
      final (registry, bridge) = await registryFixture(
        permissions: ['http', 'auth', 'secrets'],
        writeSecret: true,
      );
      final before = registry.store.secrets.revision('one');
      await expectLater(
        registry.call('one', 'read', {}),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(registry.store.secrets.revision('one'), before);
      expect(bridge.httpCalls, 0);
      await ended.single.future.timeout(const Duration(seconds: 1));
    },
  );
  test(
    'a second lease is rejected and the first connection is closed',
    () async {
      final (registry, bridge) = await registryFixture(twice: true);
      await expectLater(
        registry.call('one', 'read', {}),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(bridge.httpCalls, 0);
      expect(requests, 1);
      await ended.single.future.timeout(const Duration(seconds: 1));
    },
  );
}
