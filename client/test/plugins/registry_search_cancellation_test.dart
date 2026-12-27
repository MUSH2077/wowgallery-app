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
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

class WaitingBridge extends SourceHostBridge {
  WaitingBridge(super.store)
    : super(
        platformCall: (instance, operation, arguments, cancel) async => null,
      );
  final started = Completer<void>(), answer = Completer<Object?>();
  final bothRenewing = Completer<void>();
  final secondExpiryRead = Completer<void>();
  int expiryReads = 0;
  int searches = 0, renewals = 0;
  @override
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String operation,
    Map<String, dynamic> args,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) async {
    if (args['path'] == 'search') {
      searches++;
      return {'items': []};
    }
    if (args['path'] == 'refresh') {
      renewals++;
      if (renewals == 2) bothRenewing.complete();
    }
    if (!started.isCompleted) started.complete();
    return answer.future;
  }
}

Future<(SourceRegistry, WaitingBridge)> fixture(String script) async {
  SharedPreferences.setMockInitialValues({});
  late WaitingBridge bridge;
  final store = SourceStore(
    await SharedPreferences.getInstance(),
    SourceSecrets(
      read: (key) async {
        if (key.endsWith(':expiresAt')) {
          if (++bridge.expiryReads == 2) bridge.secondExpiryRead.complete();
          return '2000-01-01T00:00:00Z';
        }
        return key.endsWith(':userId') ? 'same-account' : null;
      },
      write: (key, value) async {},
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
    }),
    script,
  );
  bridge = WaitingBridge(store);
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
    ),
    bridge,
  );
}

void main() {
  test('renewal invalidation stays within its source instance', () async {
    final (registry, bridge) = await fixture(
      "Future<dynamic> sourcePlugin(Map r) async { if (r['operation']=='describe') return {'auth':{'refreshOperation':'refreshAuth'}}; return await hostCall('http', {'path': r['operation']=='refreshAuth' ? 'refresh' : 'search'}); }",
    );
    await registry.store.save(
      const SourceInstance(id: 'two', pluginId: 'fixture', name: 'Two'),
    );
    final rejected = expectLater(
      registry.call('one', 'search', {}),
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'auth_changed',
        ),
      ),
    );
    final other = registry.call('two', 'search', {});
    await bridge.bothRenewing.future.timeout(const Duration(seconds: 2));
    await registry.invalidateAccount('one');
    bridge.answer.complete({'ok': true});
    await rejected;
    expect((await other)['items'], isEmpty);
    expect(bridge.renewals, 2);
    expect(bridge.searches, 1);
  });

  test('registry cancels capability interpreter before issuing search', () async {
    final (registry, bridge) = await fixture(
      "Future<dynamic> sourcePlugin(Map r) async { if (r['operation']=='describe') return await hostCall('wait', {}); return await hostCall('http', {'path':'search'}); }",
    );
    final token = PluginCancellation();
    final result = registry.call('one', 'search', {}, cancellation: token);
    await bridge.started.future;
    final rejected = expectLater(
      result,
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'cancelled',
        ),
      ),
    );
    token.cancel();
    await rejected;
    bridge.answer.complete({});
    expect(bridge.searches, 0);
  });
  test(
    'registry leaves shared auth renewal available to another search',
    () async {
      final (registry, bridge) = await fixture(
        "Future<dynamic> sourcePlugin(Map r) async { if (r['operation']=='describe') return {'auth':{'refreshOperation':'refreshAuth'}}; return await hostCall('http', {'path': r['operation']=='refreshAuth' ? 'refresh' : 'search'}); }",
      );
      final token = PluginCancellation();
      final first = registry.call('one', 'search', {}, cancellation: token);
      await bridge.started.future;
      final second = registry.call('one', 'search', {});
      await bridge.secondExpiryRead.future;
      // The expiry read completes before its caller can join the renewal.
      await Future<void>.delayed(Duration.zero);
      final rejected = expectLater(
        first,
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'cancelled',
          ),
        ),
      );
      token.cancel();
      await rejected;
      bridge.answer.complete({'ok': true});
      await second;
      expect(bridge.renewals, 1);
      expect(bridge.searches, 1);
    },
  );
}
