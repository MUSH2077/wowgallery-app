import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_auth.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

class _SyntheticOAuthBridge extends SourceHostBridge {
  _SyntheticOAuthBridge(super.store)
    : super(platformCall: (_, _, _, _) async => null);

  final grants = <String>[];
  final requested = Completer<void>();
  Completer<void>? delay;

  @override
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String op,
    Map<String, dynamic> args,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) async {
    if (op != 'http') {
      return super.call(
        manifest,
        instance,
        op,
        args,
        cancel,
        allowReadOnlyHttpWrite: allowReadOnlyHttpWrite,
      );
    }
    grants.add('${instance.id}:${args['code']}');
    if (!requested.isCompleted) requested.complete();
    if (delay != null) await delay!.future;
    return {'userId': instance.id == 'first' ? '91' : '92'};
  }
}

Future<({SourceRegistry registry, _SyntheticOAuthBridge bridge})> _fixture({
  bool requireState = true,
}) async {
  final values = <String, String>{};
  final secrets = SourceSecrets(
    read: (key) async => values[key],
    write: (key, value) async => values[key] = value,
    delete: (key) async => values.remove(key),
  );
  SharedPreferences.setMockInitialValues({});
  final store = SourceStore(await SharedPreferences.getInstance(), secrets);
  await store.save(
    const SourceInstance(id: 'first', pluginId: 'synthetic-auth', name: 'One'),
  );
  await store.save(
    const SourceInstance(id: 'second', pluginId: 'synthetic-auth', name: 'Two'),
  );
  final bridge = _SyntheticOAuthBridge(store);
  final source = SourcePackage(
    PluginManifest.fromJson({
      'id': 'synthetic-auth',
      'name': 'Synthetic Auth',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'permissions': ['http', 'auth', 'secrets'],
      'domains': ['identity.invalid'],
      'requiredHostCapabilities': [
        'auth.atomicSession',
        if (requireState) 'auth.callbackState',
      ],
    }),
    '''
Future<dynamic> sourcePlugin(Map r) async {
  if (r['operation'] == 'describe') {
    return {'operations': ['beginAuth', 'completeAuth']};
  }
  if (r['operation'] == 'beginAuth') {
    const challenge = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
    await hostCall('secretWrite', {'field': 'codeVerifier', 'value': 'v-1'});
    return {
      'kind': 'webview',
      'url': 'https://identity.invalid/authorize?code_challenge=\$challenge&code_challenge_method=S256',
      'callbackScheme': 'syntheticapp',
      'callbackHost': 'callback',
      'codeParameter': 'code',
    };
  }
  if (r['operation'] == 'completeAuth') {
    final code = r['parameters']['code'];
    final response = await hostCall('http', {'code': code});
    await hostCall('secretWrite', {'field': 'accessToken', 'value': 'tok-\$code'});
    await hostCall('secretWrite', {'field': 'userId', 'value': response['userId']});
    return {'ok': true};
  }
  return {'_error': 'unsupported', 'code': 'unsupported'};
}''',
  );
  final registry = SourceRegistry(
    store,
    PluginPackages(
      Directory.systemTemp,
      store.preferences,
      bundled: {'synthetic-auth': source},
      validate: (_) async {},
    ),
    bridge,
    PlatformSourceBridge(store),
    useHostPersistence: false,
  );
  return (registry: registry, bridge: bridge);
}

Future<String> _start(SourceAuthentication auth, String instanceId) async {
  final flow = await auth.begin(instanceId);
  final uri = Uri.parse(flow['url'] as String);
  final state = uri.queryParametersAll['state']!.single;
  expect(state, hasLength(43));
  expect(
    auth.registry.store.preferences.getString(SourceAuthentication.pendingKey),
    isNot(contains(state)),
  );
  return state;
}

Uri _callback(String code, {String? state, Map<String, String>? extra}) => Uri(
  scheme: 'syntheticapp',
  host: 'callback',
  queryParameters: {'code': code, if (state != null) 'state': state, ...?extra},
);

void main() {
  test(
    'interleaved instance switch rejects old callback with zero HTTP calls',
    () async {
      final f = await _fixture();
      final auth = SourceAuthentication(f.registry);
      final stateA = await _start(auth, 'first');
      final stateB = await _start(auth, 'second');
      expect(stateA, isNot(stateB));

      expect(await auth.callback(_callback('code-a', state: stateA)), isNull);
      expect(f.bridge.grants, isEmpty);

      expect(await auth.callback(_callback('code-b', state: stateB)), 'second');
      expect(
        await f.registry.store.secrets.read('first', 'accessToken'),
        isNull,
      );
      expect(await f.registry.store.secrets.read('second', 'userId'), '92');
      expect(f.bridge.grants, ['second:code-b']);
    },
  );

  test(
    'missing, wrong, duplicate state and tampered URI parts never reach exchange',
    () async {
      final f = await _fixture();
      final auth = SourceAuthentication(f.registry);
      final state = await _start(auth, 'first');
      final good = _callback('code-1', state: state);

      for (final bad in [
        _callback('code-1'),
        _callback('code-1', state: 'wrong'),
        Uri.parse('$good&state=$state'),
        Uri.parse('$good&code=other'),
        good.replace(userInfo: 'user'),
        good.replace(port: 8080),
        good.replace(path: '/other'),
        good.replace(fragment: 'frag'),
      ]) {
        expect(await auth.callback(bad), isNull);
        expect(f.bridge.grants, isEmpty);
      }

      expect(await auth.callback(good, expectedInstance: 'second'), isNull);
      expect(await auth.callback(good), 'first');
      expect(await auth.callback(good), isNull);
      expect(f.bridge.grants, hasLength(1));
    },
  );

  test('explicit OAuth error cancellation cannot be replayed', () async {
    final f = await _fixture();
    final auth = SourceAuthentication(f.registry);
    final state = await _start(auth, 'first');
    final good = _callback('code-1', state: state);

    expect(
      await auth.callback(
        _callback('code-1', state: state, extra: {'error': 'access_denied'}),
      ),
      isNull,
    );
    expect(await auth.callback(good), isNull);
    expect(f.bridge.grants, isEmpty);
  });

  test('restart and account invalidation reject prior transaction', () async {
    final f = await _fixture();
    final auth = SourceAuthentication(f.registry);
    final state = await _start(auth, 'first');
    final good = _callback('code-1', state: state);

    // Fresh controller simulates process restart: in-memory state is gone.
    expect(await SourceAuthentication(f.registry).callback(good), isNull);

    await f.registry.invalidateAccount('first');
    await expectLater(
      auth.callback(good),
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'auth_changed',
        ),
      ),
    );
    expect(f.bridge.grants, isEmpty);
  });

  test(
    'in-flight exchange blocks concurrent replay and preserves newer login',
    () async {
      final f = await _fixture();
      f.bridge.delay = Completer<void>();
      final auth = SourceAuthentication(f.registry);
      final stateA = await _start(auth, 'first');

      final inflight = auth.callback(_callback('code-a', state: stateA));
      await f.bridge.requested.future.timeout(const Duration(seconds: 10));

      // Concurrent replay with same state is rejected
      expect(await auth.callback(_callback('code-x', state: stateA)), isNull);
      expect(f.bridge.grants, hasLength(1));

      // Starting a newer login for another instance survives completion of the old exchange
      final stateB = await _start(auth, 'second');
      f.bridge.delay!.complete();

      expect(await inflight, 'first');
      expect(await auth.callback(_callback('code-b', state: stateB)), 'second');
      expect(await f.registry.store.secrets.read('first', 'userId'), '91');
      expect(await f.registry.store.secrets.read('second', 'userId'), '92');
    },
  );

  test(
    'non-opt-in plugins keep accepting callbacks that include plugin-managed state',
    () async {
      final f = await _fixture(requireState: false);
      final auth = SourceAuthentication(f.registry);
      final flow = await auth.begin('first');
      expect(Uri.parse(flow['url'] as String).queryParameters['state'], isNull);

      expect(
        await auth.callback(_callback('legacy-code', state: 'plugin-state-1')),
        'first',
      );
      expect(f.bridge.grants, ['first:legacy-code']);
      expect(await f.registry.store.secrets.read('first', 'userId'), '91');
    },
  );
  for (final bound in [true, false]) {
    test(
      'dismissal claims only the matching browser transaction bound=$bound',
      () async {
        final f = await _fixture(requireState: bound);
        final auth = SourceAuthentication(f.registry);
        final old = await auth.begin('first');
        final flow = await auth.begin('second');
        await auth.cancelBrowser(old);
        expect(
          f.registry.store.preferences.getString(
            SourceAuthentication.pendingKey,
          ),
          isNotNull,
        );
        await auth.cancelBrowser(flow);
        final state = Uri.parse(flow['url'] as String).queryParameters['state'];
        expect(await auth.callback(_callback('code-1', state: state)), isNull);
        expect(f.bridge.grants, isEmpty);
      },
    );
  }
}
