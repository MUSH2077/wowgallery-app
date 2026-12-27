import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

class MutationBridge extends SourceHostBridge {
  MutationBridge(super.store)
    : super(platformCall: (_, __, ___, ____) async => null);
  late Future<Object?> Function(String) reply;
  @override
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String operation,
    Map<String, dynamic> args,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) => reply('${args['op']}');
}

class MutationRegistry extends SourceRegistry {
  MutationRegistry(SourceStore store, MutationBridge bridge)
    : super(
        store,
        PluginPackages(
          Directory.systemTemp,
          store.preferences,
          validate: (_) async {},
        ),
        bridge,
        PlatformSourceBridge(store),
      );
  @override
  Future<SourcePackage> package(String id) async => SourcePackage(
    PluginManifest.fromJson({
      'id': 'fixture',
      'name': 'Fixture',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
    }),
    '''
  Future<dynamic> sourcePlugin(Map request) async {
    final op = request['operation'];
    if (op == 'describe') return {'operations':['favorite','follow','watchSeries','pinItem','getWork'],
      'actions':[{'id':'controlA','operation':'pinItem','mutation':'favorite','scope':'work'}],
      'performance':{'coalesceReadOperations':['pinItem']},
      'auth':{'refreshOperation':'refreshAuth'}};
    return await hostCall('http', {'op':op});
  }
  ''',
  );
}

void main() {
  late MutationRegistry registry;
  late MutationBridge bridge;
  String? expiration, identity;
  setUp(() async {
    expiration = null;
    identity = 'same-account';
    SharedPreferences.setMockInitialValues({});
    final store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (key) async => key.endsWith(':expiresAt')
            ? expiration
            : key.endsWith(':userId')
            ? identity
            : null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    await store.save(
      const SourceInstance(id: 'one', pluginId: 'fixture', name: 'One'),
    );
    await store.save(
      const SourceInstance(id: 'two', pluginId: 'fixture', name: 'Two'),
    );
    bridge = MutationBridge(store);
    registry = MutationRegistry(store, bridge);
  });
  test(
    'successful auth retry updates all work views only in its instance',
    () async {
      var calls = 0;
      bridge.reply = (op) async => op == 'favorite' && calls++ == 0
          ? {'_error': 'expired', 'code': 'auth'}
          : {'ok': true};
      await registry.call('one', 'favorite', {'id': '9', 'value': true});
      expect(calls, 2);
      expect(
        registry.gallery
            .present(SourceWork.fromJson('one', {'id': '9'}))
            .isFavorite,
        true,
      );
      expect(
        registry.gallery
            .present(SourceWork.fromJson('two', {'id': '9'}))
            .isFavorite,
        false,
      );
      expect(registry.gallery.mutation('one')['operation'], 'favorite');
    },
  );
  test(
    'aliased writes use the returned state and never retry on authorization failure',
    () async {
      final calls = <String>[];
      bridge.reply = (op) async {
        calls.add(op);
        return {'isFavorite': true};
      };
      await registry.call('one', 'pinItem', {'id': 'new', 'value': false});
      expect(
        registry.gallery
            .present(SourceWork.fromJson('one', {'id': 'new'}))
            .isFavorite,
        isTrue,
      );
      expect(
        registry.gallery
            .present(SourceWork.fromJson('two', {'id': 'new'}))
            .isFavorite,
        isFalse,
      );
      expect(calls, ['pinItem']);
      calls.clear();
      bridge.reply = (op) async {
        calls.add(op);
        return {'_error': 'expired', 'code': 'auth'};
      };
      await expectLater(
        registry.call('two', 'pinItem', {'id': 'new', 'value': true}),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(calls, ['pinItem']);
    },
  );
  for (final failure in ['refreshAuth', 'retry', 'preemptive']) {
    test(
      'final $failure authentication failure revokes persistent covers',
      () async {
        if (failure == 'preemptive') expiration = '2000-01-01T00:00:00Z';
        bridge.reply = (op) async =>
            op == 'favorite' || (op == 'refreshAuth' && failure != 'retry')
            ? {'_error': 'expired', 'code': 'auth'}
            : {'ok': true};
        await expectLater(
          registry.call('one', 'favorite', {'id': '9', 'value': true}),
          throwsA(
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'auth',
            ),
          ),
        );
        expect(registry.favoriteCoverEpoch('one'), 1);
        expect(
          MutationRegistry(registry.store, bridge).favoriteCoverEpoch('one'),
          1,
        );
        expect(registry.favoriteCoverEpoch('two'), 0);
      },
    );
  }
  test(
    'failed writes and late results after account change cannot patch new state',
    () async {
      final original = registry.browseSessionContext('one');
      bridge.reply = (op) async => {'_error': 'denied', 'code': 'permission'};
      await expectLater(
        registry.call('one', 'favorite', {'id': '9', 'value': true}),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(
        registry.gallery
            .present(SourceWork.fromJson('one', {'id': '9'}))
            .isFavorite,
        false,
      );
      final started = Completer<void>(), response = Completer<Object?>();
      bridge.reply = (op) {
        started.complete();
        return response.future;
      };
      final pending = registry.call('one', 'favorite', {
        'id': '9',
        'value': true,
      });
      await started.future;
      expect(registry.deniedBrowseSession('one', original), true);
      expect(registry.deniedBrowseSession('two', original), false);
      await registry.invalidateAccount('one');
      expect(registry.deniedBrowseSession('one', original), false);
      response.complete({'ok': true});
      await expectLater(
        pending,
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      expect(
        registry.gallery
            .present(SourceWork.fromJson('one', {'id': '9'}))
            .isFavorite,
        false,
      );
    },
  );
  test('follow and watch mutations share state across host surfaces', () async {
    bridge.reply = (op) async => {'ok': true};
    await registry.call('one', 'editFollow', {'id': '3', 'value': true});
    await registry.call('one', 'watchSeries', {'id': '5', 'value': true});
    expect(
      registry.gallery.entity('one', 'creator', {'id': '3'})['isFollowed'],
      true,
    );
    expect(
      registry.gallery.entity('one', 'series', {'id': '5'})['isWatched'],
      true,
    );
    await registry.invalidateAccount('one');
    expect(
      registry.gallery.entity('one', 'creator', {'id': '3'})['isFollowed'],
      isNull,
    );
  });
  test('verified same-account renewal keeps the account version', () async {
    expiration = '2000-01-01T00:00:00Z';
    bridge.reply = (op) async => {'ok': true};
    await registry.call('one', 'browse', {});
    expect(registry.accountVersion('one'), 0);
  });
  for (final nextIdentity in [null, 'other-account']) {
    test(
      'unverified or changed renewal invalidates old read results: $nextIdentity',
      () async {
        expiration = '2000-01-01T00:00:00Z';
        bridge.reply = (op) async {
          if (op == 'refreshAuth') identity = nextIdentity;
          return {'ok': true};
        };
        await expectLater(
          registry.call('one', 'browse', {}),
          throwsA(isA<PluginExecutionException>()),
        );
        expect(registry.accountVersion('one'), 1);
      },
    );
  }
}
