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
import 'package:wowgallery/plugins/source_login_automation.dart';

class CandidateBridge extends SourceHostBridge {
  CandidateBridge(super.store)
    : super(platformCall: (_, _, _, _) async => null);
  final started = Completer<void>(), release = Completer<void>();
  bool reject = false, delay = false;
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
    if (!started.isCompleted) started.complete();
    if (delay) await release.future;
    return {'valid': !reject};
  }
}

void main() {
  late Map<String, String> values;
  late SourceSecrets secrets;
  late SourceRegistry registry;
  late CandidateBridge bridge;
  late List<String> writes;
  setUp(() async {
    values = {
      'wowgallery_source:one:authToken': 'old-token',
      'wowgallery_source:one:userId': 'old-id',
      'wowgallery_source:two:authToken': 'other-token',
    };
    writes = [];
    secrets = SourceSecrets(
      read: (key) async => values[key],
      write: (key, value) async {
        writes.add(key);
        values[key] = value;
      },
      delete: (key) async {
        values.remove(key);
      },
    );
    SharedPreferences.setMockInitialValues({});
    final store = SourceStore(await SharedPreferences.getInstance(), secrets);
    await store.save(
      const SourceInstance(id: 'one', pluginId: 'fixture', name: 'One'),
    );
    bridge = CandidateBridge(store);
    final source = SourcePackage(
      PluginManifest.fromJson({
        'id': 'fixture',
        'name': 'Fixture',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': ['http', 'auth', 'secrets'],
        'requiredHostCapabilities': ['auth.atomicSession'],
      }),
      '''
Future<dynamic> sourcePlugin(Map r) async {
  if (r['operation']=='describe') return {'operations':['completeAuth']};
  await hostCall('secretWrite', {'field':'authToken','value':'new-token'});
  final credentials = await hostCall('credentials', {});
  if (credentials['authToken'] != 'new-token') return {'_error':'candidate missing','code':'auth'};
  final verified = await hostCall('http', {});
  if (verified['valid'] != true) return {'_error':'candidate invalid','code':'auth'};
  await hostCall('secretWrite', {'field':'userId','value':'new-id'});
  return {'ok':true};
}''',
    );
    registry = SourceRegistry(
      store,
      PluginPackages(
        Directory.systemTemp,
        store.preferences,
        bundled: {'fixture': source},
        validate: (_) async {},
      ),
      bridge,
      PlatformSourceBridge(store),
      useHostPersistence: false,
    );
  });
  test(
    'verified candidate commits one secure value; restart and logout never resurrect old fields',
    () async {
      expect(await registry.call('one', 'completeAuth', {}), {'ok': true});
      expect(writes, ['wowgallery_source:one:sessionBundleV1']);
      expect(await secrets.read('one', 'authToken'), 'new-token');
      expect(await secrets.read('one', 'userId'), 'new-id');
      expect(await secrets.read('two', 'authToken'), 'other-token');
      final restarted = SourceSecrets(
        read: (key) async => values[key],
        write: (key, value) async {
          values[key] = value;
        },
        delete: (key) async {
          values.remove(key);
        },
      );
      expect(await restarted.read('one', 'authToken'), 'new-token');
      await restarted.delete('one', 'authToken');
      expect(await restarted.read('one', 'authToken'), isNull);
      expect(values['wowgallery_source:one:authToken'], 'old-token');
    },
  );
  test(
    'rejected candidate retains old credentials and account generation',
    () async {
      bridge.reject = true;
      await expectLater(
        registry.call('one', 'completeAuth', {}),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(writes, isEmpty);
      expect(await secrets.read('one', 'authToken'), 'old-token');
      expect(registry.accountVersion('one'), 0);
      expect(registry.accountNeedsLogin('one'), isFalse);
    },
  );
  for (final change in ['cancel', 'account', 'disable', 'credentials']) {
    test(
      '$change rejects late candidate without overwriting newer session',
      () async {
        bridge.delay = true;
        final cancel = PluginCancellation();
        final operation = registry.call(
          'one',
          'completeAuth',
          {},
          cancellation: cancel,
        );
        final assertion = expectLater(
          operation,
          throwsA(isA<PluginExecutionException>()),
        );
        await bridge.started.future;
        switch (change) {
          case 'cancel':
            cancel.cancel();
          case 'account':
            await registry.invalidateAccount('one');
          case 'disable':
            await registry.store.save(
              registry.store.find('one').copyWith(enabled: false),
            );
          case 'credentials':
            await secrets.write('one', 'authToken', 'newer-token');
        }
        bridge.release.complete();
        await assertion;
        expect(
          await secrets.read('one', 'authToken'),
          change == 'credentials' ? 'newer-token' : 'old-token',
        );
        expect(writes.where((key) => key.endsWith('sessionBundleV1')), isEmpty);
      },
    );
  }
  test('failed atomic storage keeps all old fields together', () async {
    final broken = SourceSecrets(
      read: (key) async => values[key],
      write: (key, value) async {
        throw StateError('storage failed');
      },
      delete: (key) async {},
    );
    await expectLater(
      broken.commitSession(
        'one',
        {'authToken': 'new', 'userId': 'new'},
        ['authToken', 'userId'],
        () {},
      ),
      throwsStateError,
    );
    expect(await broken.read('one', 'authToken'), 'old-token');
    expect(await broken.read('one', 'userId'), 'old-id');
  });
  test(
    'a new login lease cancels an old verification before it can commit',
    () async {
      bridge.delay = true;
      final cancel = PluginCancellation();
      final lease = SourceLoginLease(onReplaced: cancel.cancel);
      final operation = registry.call(
        'one',
        'completeAuth',
        {},
        cancellation: cancel,
      );
      final assertion = expectLater(
        operation,
        throwsA(isA<PluginExecutionException>()),
      );
      await bridge.started.future;
      final replacement = SourceLoginLease();
      expect(lease.isCurrent, isFalse);
      bridge.release.complete();
      await assertion;
      expect(writes, isEmpty);
      expect(await secrets.read('one', 'authToken'), 'old-token');
      replacement.release();
    },
  );
  for (final change in ['cancel', 'account', 'disable', 'new-write']) {
    test(
      '$change while secure write awaits restores old bundle before queued writes',
      () async {
        final started = Completer<void>(), release = Completer<void>();
        final guarded = SourceSecrets(
          read: (key) async => values[key],
          write: (key, value) async {
            values[key] = value;
            if (!started.isCompleted && value.contains('candidate-token')) {
              started.complete();
              await release.future;
            }
          },
          delete: (key) async {
            values.remove(key);
          },
        );
        var current = true;
        final operation = guarded.commitSession(
          'one',
          {'authToken': 'candidate-token', 'userId': 'candidate-id'},
          ['authToken', 'userId'],
          () {
            if (!current) throw StateError('stale');
          },
        );
        final assertion = expectLater(operation, throwsStateError);
        await started.future;
        expect(await guarded.read('one', 'authToken'), 'old-token');
        current = false;
        final queued = change == 'new-write'
            ? guarded.write('one', 'authToken', 'latest-token')
            : null;
        release.complete();
        await assertion;
        if (queued != null) await queued;
        final restarted = SourceSecrets(
          read: (key) async => values[key],
          write: (key, value) async {},
          delete: (key) async {},
        );
        expect(
          await restarted.read('one', 'authToken'),
          change == 'new-write' ? 'latest-token' : 'old-token',
        );
        expect(await restarted.read('one', 'userId'), 'old-id');
      },
    );
  }
}
