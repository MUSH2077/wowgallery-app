import 'dart:async';
import 'dart:convert';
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

class DelayedDescriptionRegistry extends SourceRegistry {
  DelayedDescriptionRegistry(
    super.store,
    super.packages,
    super.bridge,
    super.platform, {
    super.useHostPersistence,
  });
  Completer<void>? descriptionWait, descriptionStarted;
  int resolves = 0;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    if (operation == 'resolveMedia') resolves++;
    return super.call(id, operation, parameters, cancellation: cancellation);
  }

  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    final description = await super.descriptionFor(
      id,
      cancellation: cancellation,
    );
    if (descriptionStarted?.isCompleted == false) {
      descriptionStarted!.complete();
    }
    if (descriptionWait != null) await descriptionWait!.future;
    return description;
  }
}

class DelayedPackageRegistry extends SourceRegistry {
  DelayedPackageRegistry(
    super.store,
    super.packages,
    super.bridge,
    super.platform, {
    super.useHostPersistence,
  });
  final started = Completer<void>(), release = Completer<void>();
  bool first = true;
  int resolves = 0;
  @override
  Future<SourcePackage> package(String id) async {
    final result = await super.package(id);
    if (first) {
      first = false;
      started.complete();
      await release.future;
    }
    return result;
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> request, {
    PluginCancellation? cancellation,
  }) {
    if (op == 'resolveMedia') resolves++;
    return super.call(id, op, request, cancellation: cancellation);
  }
}

void main() {
  test(
    'download purpose is interpreted and stale video format is rejected before IO',
    () async {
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
        const SourceInstance(id: 'mime.one', pluginId: 'mime', name: 'Mime'),
      );
      final source = SourcePackage(
        PluginManifest.fromJson({
          'id': 'mime',
          'name': 'Mime',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': ['http'],
          'domains': ['example.test'],
        }),
        '''
      dynamic sourcePlugin(Map r) async {
        if (r['operation']=='describe') return {'operations':['resolveMedia']};
        final p=r['parameters'];
        if(p['purpose']!='download' || p['variantId']!='original') throw 'Wrong purpose';
        return {'kind':'http','locator':'https://example.test/file','mimeType':'video/webm'};
      }
    ''',
      );
      final platform = PlatformSourceBridge(store);
      final registry = DelayedPackageRegistry(
        store,
        PluginPackages(
          Directory.systemTemp,
          store.preferences,
          validate: (_) async {},
          bundled: {'mime': source},
        ),
        SourceHostBridge(store, platformCall: platform.call),
        platform,
        useHostPersistence: false,
      );
      registry.release.complete();
      await expectLater(
        registry.media(
          const AssetRef(WorkRef('mime.one', 'p'), 'v', variantId: 'original'),
          fresh: true,
          expectedMimeType: 'video/mp4',
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.message,
            'format message',
            contains('格式已变化'),
          ),
        ),
      );
      expect(registry.resolves, 1);
    },
  );
  test(
    'media started before account change never resolves under the new account',
    () async {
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
        const SourceInstance(id: 'wait.one', pluginId: 'wait', name: 'Wait'),
      );
      final source = SourcePackage(
        PluginManifest.fromJson({
          'id': 'wait',
          'name': 'Wait',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': ['http'],
          'domains': ['example.test'],
        }),
        "dynamic sourcePlugin(Map r) async => {'operations':['resolveMedia']};",
      );
      final platform = PlatformSourceBridge(store);
      final registry = DelayedPackageRegistry(
        store,
        PluginPackages(
          Directory.systemTemp,
          store.preferences,
          validate: (_) async {},
          bundled: {'wait': source},
        ),
        SourceHostBridge(store, platformCall: platform.call),
        platform,
        useHostPersistence: false,
      );
      final request = registry.media(
        const AssetRef(WorkRef('wait.one', 'p'), 'v'),
        fresh: true,
      );
      final assertion = expectLater(
        request,
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      await registry.started.future;
      await registry.invalidateAccount('wait.one');
      registry.release.complete();
      await assertion;
      expect(registry.resolves, 0);
    },
  );
  test(
    'account blacklist loading finishes before search and is cached',
    () async {
      SharedPreferences.setMockInitialValues({});
      var blacklistReads = 0;
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (key) async =>
              key.endsWith(':sessionBundleV1') ? null : 'fixture',
          write: (_, _) async {
            blacklistReads++;
          },
          delete: (_) async {},
        ),
      );
      await store.save(
        const SourceInstance(
          id: 'fixture.one',
          pluginId: 'fixture',
          name: 'Fixture',
        ),
      );
      final source = SourcePackage(
        PluginManifest.fromJson({
          'id': 'fixture',
          'name': 'Fixture',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': ['secrets'],
          'domains': [],
        }),
        """
      dynamic sourcePlugin(Map r) async {
        final op=r['operation'];
        if(op=='describe') return {'operations':['search','readBlacklist'],
          'visibility':{'operation':'readBlacklist','requiresCredentials':['apiKey']}};
        await hostCall('credentials',{});
        if(op=='readBlacklist') {
          await hostCall('secretWrite',{'field':'userId','value':'fixture'});
          return {'predicates':[],'unsupported':[]};
        }
        return {'items':[],'cursor':null};
      }
    """,
      );
      final platform = PlatformSourceBridge(store);
      final registry = DelayedDescriptionRegistry(
        store,
        PluginPackages(
          Directory.systemTemp,
          store.preferences,
          validate: (_) async {},
          bundled: {'fixture': source},
        ),
        SourceHostBridge(store, platformCall: platform.call),
        platform,
        useHostPersistence: false,
      );
      expect(
        (await registry
            .call('fixture.one', 'search', {})
            .timeout(const Duration(seconds: 2)))['items'],
        isEmpty,
      );
      expect(blacklistReads, 1);
      expect(
        (await registry
            .call('fixture.one', 'search', {})
            .timeout(const Duration(seconds: 2)))['items'],
        isEmpty,
      );
      expect(blacklistReads, 1);
    },
  );
  test(
    'interpreted source plays under its grant; disabling the instance closes its handle',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((request) async {
        request.response
          ..headers.set('content-type', 'video/mp4')
          ..contentLength = 2
          ..add([8, 9]);
        await request.response.close();
      });
      SharedPreferences.setMockInitialValues({});
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
        ),
      );
      final base = 'http://127.0.0.1:${upstream.port}';
      await store.save(
        SourceInstance(
          id: 'fixture.one',
          pluginId: 'fixture',
          name: 'Fixture',
          config: {'baseUrl': base},
        ),
      );
      final source = SourcePackage(
        PluginManifest.fromJson({
          'id': 'fixture',
          'name': 'Fixture',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': ['http'],
          'domains': ['@configured'],
        }),
        "dynamic sourcePlugin(Map r) { if(r['operation']=='describe') return {'operations':['resolveMedia'], if(r['config']['legacy']!=true) 'playback':{'containers':['video/mp4']}}; if(r['parameters']['purpose']!='playback' || (r['parameters']['variantId']!=null && r['parameters']['variantId']!='low')) return {'_error':'wrong playback parameters','code':'protocol'}; return {'kind':'http','locator':${jsonEncode('$base/video')},'mimeType':'video/mp4'}; }",
      );
      final platform = PlatformSourceBridge(store);
      final registry = DelayedDescriptionRegistry(
        store,
        PluginPackages(
          Directory.systemTemp,
          store.preferences,
          validate: (_) async {},
          bundled: {'fixture': source},
        ),
        SourceHostBridge(store, http: Dio(), platformCall: platform.call),
        platform,
        useHostPersistence: false,
      );
      addTearDown(registry.closePlayback);
      await store.save(
        store
            .find('fixture.one')
            .copyWith(config: {'baseUrl': base, 'legacy': true}),
      );
      await expectLater(
        registry.openPlayback(
          const AssetRef(WorkRef('fixture.one', 'post'), 'video'),
        ),
        throwsA(isA<Exception>()),
      );
      await store.save(
        store.find('fixture.one').copyWith(config: {'baseUrl': base}),
      );
      registry.descriptionWait = Completer();
      registry.descriptionStarted = Completer();
      final before = registry.resolves;
      final pending = expectLater(
        registry.openPlayback(
          const AssetRef(WorkRef('fixture.one', 'post'), 'video'),
        ),
        throwsA(isA<Exception>()),
      );
      await registry.descriptionStarted!.future;
      await store.save(
        store
            .find('fixture.one')
            .copyWith(config: {'baseUrl': base, 'changed': true}),
      );
      registry.descriptionWait!.complete();
      await pending;
      expect(
        registry.resolves,
        before,
        reason: 'stale intent must not resolve using a new configuration',
      );
      await store.save(
        store.find('fixture.one').copyWith(config: {'baseUrl': base}),
      );
      final session = await registry.openPlayback(
        const AssetRef(
          WorkRef('fixture.one', 'post'),
          'video',
          variantId: 'low',
        ),
      );
      final player = HttpClient();
      addTearDown(() => player.close(force: true));
      final response = await (await player.getUrl(session.uri)).close();
      expect(await response.fold<List<int>>([], (a, b) => a..addAll(b)), [
        8,
        9,
      ]);
      await registry.packages.setEnabled('unrelated', false);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(session.isClosed, false);
      await store.save(
        SourceInstance(
          id: 'fixture.two',
          pluginId: 'fixture',
          name: 'Second instance',
          config: {'baseUrl': base},
        ),
      );
      final other = await registry.openPlayback(
        const AssetRef(WorkRef('fixture.two', 'post'), 'video'),
      );
      await registry.invalidateAccount('fixture.one');
      expect(session.isClosed, true);
      expect(other.isClosed, false);
      final next = await registry.openPlayback(
        const AssetRef(WorkRef('fixture.one', 'post'), 'video'),
      );
      await store.save(store.find('fixture.one').copyWith(enabled: false));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(next.isClosed, true);
      await registry.closePlayback();
      expect(other.isClosed, true);
      await store.save(
        store
            .find('fixture.one')
            .copyWith(enabled: true, config: {'baseUrl': 'http://127.0.0.1:1'}),
      );
      await expectLater(
        registry.openPlayback(
          const AssetRef(WorkRef('fixture.one', 'post'), 'video'),
        ),
        throwsA(isA<Exception>()),
      );
    },
  );
}
