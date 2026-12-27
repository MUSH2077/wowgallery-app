import 'dart:async';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/network/system_proxy.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/library/host_database.dart';

class DescriptionHistoryDatabase extends HostDatabase {
  DescriptionHistoryDatabase() : super(NativeDatabase.memory());
  final reads = <String>[];
  @override
  dynamic read(String scope) {
    reads.add(scope);
    return super.read(scope);
  }
}

class ReadBridge extends SourceHostBridge {
  ReadBridge(super.store)
    : super(platformCall: (_, __, ___, ____) async => null);
  final started = Completer<void>(), answer = Completer<void>();
  int reads = 0;
  bool unauthorized = false;
  bool denied = false;
  bool throwsDenied = false;
  final cancellations = <CancelToken>[];
  @override
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String operation,
    Map<String, dynamic> args,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) async {
    reads++;
    cancellations.add(cancel);
    if (!started.isCompleted) started.complete();
    await answer.future;
    if (throwsDenied) {
      throw const PluginExecutionException(
        'photo access denied',
        code: 'permission',
      );
    }
    if (unauthorized) return {'_error': 'expired session', 'code': 'auth'};
    if (denied) return {'_error': 'photo access denied', 'code': 'permission'};
    return {
      'items': [
        {'id': 'one'},
      ],
    };
  }
}

class GateRegistry extends SourceRegistry {
  GateRegistry(
    super.store,
    super.packages,
    super.bridge,
    super.platform, {
    required this.gated,
  }) : super(useHostPersistence: false);
  final bool gated;
  final waiting = Completer<void>(), proceed = Completer<void>();
  bool blocked = false;
  bool pauseClosing = false;
  final closing = Completer<void>(), finishClosing = Completer<void>();
  @override
  Future<void> closePlayback([String? instanceId]) async {
    if (pauseClosing) {
      pauseClosing = false;
      closing.complete();
      await finishClosing.future;
    }
    await super.closePlayback(instanceId);
  }

  @override
  Future<SourcePackage> package(String id) async {
    if (gated && !blocked) {
      blocked = true;
      waiting.complete();
      await proceed.future;
    }
    return super.package(id);
  }
}

Future<(GateRegistry, ReadBridge)> fixture({
  bool enabled = true,
  bool gated = false,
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
    const SourceInstance(id: 'one', pluginId: 'sample', name: 'One'),
  );
  final package = SourcePackage(
    PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
    }),
    '''
Future<dynamic> sourcePlugin(Map r) async {
  if(r['operation']=='describe') return {'operations':['search'],
    'performance':{'cacheValidatedDescription':POLICY,'coalesceReadOperations':READS}};
  return await hostCall('http',{});
}
'''
        .replaceAll('POLICY', enabled.toString())
        .replaceAll('READS', enabled ? "['search']" : '[]'),
  );
  final bridge = ReadBridge(store);
  return (
    GateRegistry(
      store,
      PluginPackages(
        Directory.systemTemp,
        store.preferences,
        bundled: {'sample': package},
        validate: (_) async {},
      ),
      bridge,
      PlatformSourceBridge(store),
      gated: gated,
    ),
    bridge,
  );
}

void main() {
  test(
    'cached descriptions skip navigation and retain context invalidation',
    () async {
      final (registry, _) = await fixture();
      final database = DescriptionHistoryDatabase();
      addTearDown(database.close);
      registry.store.database = database;
      await database.write('history:search:one', ['latest']);
      await registry.store.save(
        registry.store
            .find('one')
            .copyWith(
              navigation: {
                'pages': {
                  'home': {
                    'items': List.generate(500, (i) => {'id': '$i'}),
                  },
                },
              },
            ),
      );
      final description = await registry.descriptionFor('one');
      await registry.packages.setEnabled('unrelated-plugin', false);
      expect(registry.cachedDescription('one'), same(description));
      database.reads.clear();
      for (var i = 0; i < 3; i++) {
        expect(registry.cachedDescription('one'), same(description));
      }
      expect(database.reads, isEmpty);
      final instance = registry.store.find('one');
      expect(instance.navigation['searchHistory'], ['latest']);
      expect(
        (instance.navigation['pages'] as Map)['home']['items'],
        hasLength(500),
      );
      await registry.store.save(
        instance.copyWith(name: 'Renamed', navigation: {'pages': {}}),
      );
      expect(registry.cachedDescription('one'), same(description));
      await registry.store.save(
        registry.store.find('one').copyWith(config: {'changed': true}),
      );
      expect(registry.cachedDescription('one'), isNull);
      await registry.descriptionFor('one');
      await registry.invalidateAccount('one');
      expect(registry.cachedDescription('one'), isNull);
      await registry.descriptionFor('one');
      await registry.packages.setEnabled(instance.pluginId, false);
      await registry.packages.setEnabled(instance.pluginId, true);
      expect(registry.cachedDescription('one'), isNull);
    },
  );
  for (final change in ['credentials', 'proxy']) {
    test('a pending read rejects a changed $change context', () async {
      final (registry, bridge) = await fixture();
      addTearDown(() {
        if (!bridge.answer.isCompleted) bridge.answer.complete();
      });
      final result = expectLater(
        registry.call('one', 'search', {}),
        throwsA(
          isA<PluginExecutionException>().having(
            (error) => error.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      await bridge.started.future;
      if (change == 'credentials') {
        await registry.store.secrets.write('one', 'accessToken', 'new');
      } else {
        addTearDown(
          () =>
              SystemProxyManager.instance.configure(const ProxyConfiguration()),
        );
        await SystemProxyManager.instance.configure(
          const ProxyConfiguration(mode: ProxyMode.direct),
        );
      }
      bridge.answer.complete();
      await result;
      expect(registry.accountAccessFailure('one'), isNull);
    });
  }
  test(
    'a stale bridge exception cannot become a new config access failure',
    () async {
      final (registry, bridge) = await fixture();
      bridge.throwsDenied = true;
      final check = expectLater(
        registry.call('one', 'search', {}),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      await bridge.started.future;
      await registry.store.save(
        registry.store.find('one').copyWith(config: {'directory': 'new'}),
      );
      bridge.answer.complete();
      await check;
      expect(registry.accountVersion('one'), 0);
      expect(registry.accountAccessFailure('one'), isNull);
    },
  );

  test(
    'old access failure cannot invalidate a config changed while closing playback',
    () async {
      final (registry, bridge) = await fixture();
      bridge.denied = true;
      bridge.answer.complete();
      registry.pauseClosing = true;
      final check = expectLater(
        registry.call('one', 'search', {}),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      await registry.closing.future;
      await registry.store.save(
        registry.store.find('one').copyWith(config: {'directory': 'new'}),
      );
      registry.finishClosing.complete();
      await check;
      expect(registry.accountVersion('one'), 0);
      expect(registry.accountAccessFailure('one'), isNull);
      bridge.denied = false;
      expect((await registry.call('one', 'search', {}))['items'], isNotEmpty);
    },
  );

  test(
    'access invalidation retains its reason only for the failed context',
    () async {
      final (registry, bridge) = await fixture();
      bridge.denied = true;
      bridge.answer.complete();
      await expectLater(
        registry.call('one', 'search', {}),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'permission',
          ),
        ),
      );
      expect(
        registry.accountAccessFailure('one')?.message,
        'photo access denied',
      );
      expect(registry.accountAccessFailure('other'), isNull);
      await registry.store.save(
        registry.store.find('one').copyWith(config: {'directory': 'changed'}),
      );
      expect(registry.accountAccessFailure('one'), isNull);
      bridge.denied = false;
      await registry.invalidateAccount('one');
      expect(registry.accountAccessFailure('one'), isNull);
      expect((await registry.call('one', 'search', {}))['items'], isNotEmpty);
    },
  );

  test(
    'shared authentication failure preserves the auth reason for each consumer',
    () async {
      final (registry, bridge) = await fixture();
      bridge.unauthorized = true;
      final calls = [
        registry.call('one', 'search', {}),
        registry.call('one', 'search', {}),
      ];
      final checks = calls
          .map(
            (f) => expectLater(
              f,
              throwsA(
                isA<PluginExecutionException>().having(
                  (e) => e.code,
                  'code',
                  'auth',
                ),
              ),
            ),
          )
          .toList();
      await bridge.started.future;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      bridge.answer.complete();
      await Future.wait(checks);
      expect(bridge.reads, 1);
    },
  );
  test(
    'config change while package loads cannot cache the old description',
    () async {
      final (registry, bridge) = await fixture(gated: true);
      final pending = registry.call('one', 'search', {});
      final rejection = expectLater(
        pending,
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      await registry.waiting.future;
      await registry.store.save(
        registry.store.find('one').copyWith(config: {'authMode': 'official'}),
      );
      registry.proceed.complete();
      await rejection;
      expect(bridge.reads, 0);
      bridge.answer.complete();
      expect((await registry.call('one', 'search', {}))['items'], isNotEmpty);
    },
  );
  for (final enabled in [true, false]) {
    test(
      'all consumers cancel the transport; default policy remains independent $enabled',
      () async {
        final (registry, bridge) = await fixture(enabled: enabled);
        final a = PluginCancellation(), b = PluginCancellation();
        final calls = [
          registry.call('one', 'search', {'cursor': 'a'}, cancellation: a),
          registry.call('one', 'search', {'cursor': 'a'}, cancellation: b),
        ];
        final rejections = calls
            .map(
              (f) => expectLater(
                f,
                throwsA(
                  isA<PluginExecutionException>().having(
                    (e) => e.code,
                    'code',
                    'cancelled',
                  ),
                ),
              ),
            )
            .toList();
        await bridge.started.future;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(bridge.reads, enabled ? 1 : 2);
        a.cancel();
        b.cancel();
        await Future.wait(rejections);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(bridge.cancellations.every((t) => t.isCancelled), true);
        bridge.answer.complete();
      },
    );
  }
  test('different reply cursors are never merged', () async {
    final (registry, bridge) = await fixture();
    final calls = [
      registry.call('one', 'search', {'cursor': 'a'}),
      registry.call('one', 'search', {'cursor': 'b'}),
    ];
    await bridge.started.future;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    bridge.answer.complete();
    await Future.wait(calls);
    expect(bridge.reads, 2);
  });
  test(
    'same in-flight read is shared, one subscriber can cancel, later reads stay live',
    () async {
      final (registry, bridge) = await fixture();
      final firstToken = PluginCancellation();
      final first = registry.call('one', 'search', {
        'query': 'sky',
      }, cancellation: firstToken);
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
      await bridge.started.future;
      final second = registry.call('one', 'search', {'query': 'sky'});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      firstToken.cancel();
      await rejected;
      expect(bridge.cancellations.first.isCancelled, false);
      bridge.answer.complete();
      final value = await second;
      expect(bridge.reads, 1);
      (value['items'] as List).clear();
      final fresh = await registry.call('one', 'search', {'query': 'sky'});
      expect(bridge.reads, 2);
      expect(fresh['items'], [
        {'id': 'one'},
      ]);
    },
  );
}
