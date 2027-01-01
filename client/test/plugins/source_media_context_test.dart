import 'dart:async';
import 'package:wowgallery/plugins/source_read_queue.dart';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/core/network/system_proxy.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

class ContextPlatform extends PlatformSourceBridge {
  ContextPlatform(super.store, this.file);
  final File file;
  int reads = 0;
  Completer<void>? started, release;
  @override
  Future<bool> canReadCachedMedia(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref,
    String? kind,
  ) async => true;
  @override
  Future<File> readMedia(
    SourceInstance instance,
    MediaResource resource,
    CancelToken cancel, {
    void Function(int, int)? onProgress,
  }) async {
    reads++;
    if (started?.isCompleted == false) started!.complete();
    if (release != null) await release!.future;
    return file;
  }
}

class ContextRegistry extends SourceRegistry {
  ContextRegistry(
    super.store,
    super.packages,
    super.bridge,
    super.platform,
    this.cache,
  ) : super(useHostPersistence: false);
  final HostCacheManager cache;
  Completer<void>? resolutionStarted, resolutionRelease;
  @override
  Future<HostCacheManager> prepareCache() async => cache;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'resolveMedia' && resolutionRelease != null) {
      if (resolutionStarted?.isCompleted == false) {
        resolutionStarted!.complete();
      }
      await resolutionRelease!.future;
    }
    return result;
  }
}

Future<(ContextRegistry, ContextPlatform)> fixture({
  bool video = false,
  bool renew = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final directory = await Directory.systemTemp.createTemp('source-context-');
  addTearDown(() => directory.delete(recursive: true));
  final values = <String, String>{};
  final store = SourceStore(
    await SharedPreferences.getInstance(),
    SourceSecrets(
      read: (key) async => values[key],
      write: (key, value) async => values[key] = value,
      delete: (key) async => values.remove(key),
    ),
  );
  final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => upstream.close(force: true));
  upstream.listen((request) async {
    request.response
      ..headers.set('content-type', 'video/mp4')
      ..contentLength = 2
      ..add([8, 9]);
    await request.response.close();
  });
  for (final id in ['one', 'two']) {
    await store.save(
      SourceInstance(
        id: id,
        pluginId: 'fixture',
        name: id,
        config: {
          'baseUrl': 'http://127.0.0.1:${upstream.port}',
          'renew': renew,
          'resource': {
            'kind': video ? 'http' : 'document',
            'locator': video
                ? 'http://127.0.0.1:${upstream.port}/video'
                : 'fixture',
            'mimeType': video ? 'video/mp4' : 'image/png',
          },
        },
      ),
    );
    await store.secrets.write(id, 'userId', 'fixture-user');
    if (renew) {
      await store.secrets.write(id, 'expiresAt', '2000-01-01T00:00:00Z');
    }
  }
  final source = SourcePackage(
    PluginManifest.fromJson({
      'id': 'fixture',
      'name': 'Fixture',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'domains': ['@configured'],
      'permissions': ['http', 'documents', 'secrets'],
    }),
    '''
Future<dynamic> sourcePlugin(Map r) async {
  if(r['operation']=='describe') return {'operations':['resolveMedia'],
    'playback':{'containers':['video/mp4']},
    if(r['config']['renew']==true) 'auth':{'refreshOperation':'refreshAuth'}};
  if(r['operation']=='refreshAuth') {
    await hostCall('secretWrite', {'field':'accessToken','value':'renewed'});
    await hostCall('secretWrite', {'field':'expiresAt','value':'2099-01-01T00:00:00Z'});
    return {};
  }
  return r['config']['resource'];
}
''',
  );
  final platform = ContextPlatform(
    store,
    await File('${directory.path}/fixture').writeAsString('fixture'),
  );
  addTearDown(() {
    if (platform.release?.isCompleted == false) platform.release!.complete();
  });
  final registry = ContextRegistry(
    store,
    PluginPackages(
      directory,
      store.preferences,
      validate: (_) async {},
      bundled: {'fixture': source},
    ),
    SourceHostBridge(store, http: Dio(), platformCall: platform.call),
    platform,
    HostCacheManager(directory),
  );
  addTearDown(registry.closePlayback);
  addTearDown(() {
    if (registry.resolutionRelease?.isCompleted == false) {
      registry.resolutionRelease!.complete();
    }
  });
  addTearDown(
    () => SystemProxyManager.instance.configure(const ProxyConfiguration()),
  );
  return (registry, platform);
}

Future<void> changeContext(SourceRegistry registry, String change) async {
  if (change == 'credentials') {
    await registry.store.secrets.write('one', 'accessToken', 'changed');
  } else if (change == 'proxy') {
    await SystemProxyManager.instance.configure(
      const ProxyConfiguration(mode: ProxyMode.direct),
    );
  } else {
    await registry.packages.setEnabled('fixture', false);
  }
}

void main() {
  const ref = AssetRef(WorkRef('one', 'work'), 'asset');
  test(
    'video covers recover once on miss, reuse the authorized file, and never resolve the stream',
    () async {
      final (registry, platform) = await fixture();
      const thumbnail = AssetRef(
        WorkRef('one', 'work'),
        'cover',
        quality: 'thumbnail',
      );
      var recoveries = 0;
      ThumbnailReadToken read(bool available) => ThumbnailReadToken(
        prefetch: false,
        coverOnly: true,
        recover: (_) async {
          recoveries++;
          return available
              ? {
                  'kind': 'document',
                  'locator': 'fixture',
                  'mimeType': 'image/png',
                }
              : null;
        },
      );
      await expectLater(
        registry.media(thumbnail, cancellation: read(false)),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'missing_cover',
          ),
        ),
      );
      expect(platform.reads, 0);
      final file = await registry.media(thumbnail, cancellation: read(true));
      expect(await registry.media(thumbnail, cancellation: read(false)), file);
      expect(recoveries, 2);
      expect(platform.reads, 1);
      await registry.invalidateAccount('one');
      await expectLater(
        registry.media(thumbnail, cancellation: read(false)),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'missing_cover',
          ),
        ),
      );
      expect(recoveries, 3);
      expect(platform.reads, 1);
    },
  );

  test(
    'invalidation remains available for disabled and missing instances',
    () async {
      final (registry, _) = await fixture();
      await registry.store.save(
        registry.store.find('one').copyWith(enabled: false),
      );
      await registry.invalidateAccount('one');
      expect(registry.accountVersion('one'), 1);
      await registry.invalidateAccount('missing');
      expect(registry.accountVersion('missing'), 1);
    },
  );
  test(
    'cancellation retains priority over credentials changed during handoff',
    () async {
      final (registry, _) = await fixture();
      registry.resolutionStarted = Completer<void>();
      registry.resolutionRelease = Completer<void>();
      final cancel = CancelToken();
      final rejected = expectLater(
        registry.media(ref, cancellation: cancel),
        throwsA(
          isA<PluginExecutionException>().having(
            (error) => error.code,
            'code',
            'cancelled',
          ),
        ),
      );
      await registry.resolutionStarted!.future;
      cancel.cancel();
      await registry.store.secrets.write('one', 'accessToken', 'external');
      registry.resolutionRelease!.complete();
      await rejected;
    },
  );
  for (final video in [false, true]) {
    for (final renew in [false, true]) {
      test(
        'late resolved media cannot adopt an external credential change (video=$video, renew=$renew)',
        () async {
          final (registry, _) = await fixture(video: video, renew: renew);
          registry.resolutionStarted = Completer<void>();
          registry.resolutionRelease = Completer<void>();
          final rejected = expectLater(
            video ? registry.openPlayback(ref) : registry.media(ref),
            throwsA(
              isA<PluginExecutionException>().having(
                (error) => error.code,
                'code',
                'auth_changed',
              ),
            ),
          );
          await registry.resolutionStarted!.future;
          await registry.store.secrets.write('one', 'accessToken', 'external');
          if (renew) {
            await registry.call('one', 'refreshAuth', {});
          }
          registry.resolutionRelease!.complete();
          await rejected;
        },
      );
    }
  }
  for (final change in ['credentials', 'proxy']) {
    test('completed media is re-resolved after $change changes', () async {
      final (registry, platform) = await fixture();
      await registry.media(ref);
      await changeContext(registry, change);
      await registry.media(ref);
      expect(platform.reads, 2);
    });
    test(
      'in-flight media cannot enter the cache after $change changes',
      () async {
        final (registry, platform) = await fixture();
        platform.started = Completer<void>();
        platform.release = Completer<void>();
        final rejected = expectLater(
          registry.media(ref),
          throwsA(
            isA<PluginExecutionException>().having(
              (error) => error.code,
              'code',
              'auth_changed',
            ),
          ),
        );
        await platform.started!.future;
        await changeContext(registry, change);
        platform.release!.complete();
        await rejected;
        await registry.media(ref);
        expect(platform.reads, 2);
      },
    );
  }
  for (final change in ['credentials', 'proxy', 'plugin']) {
    test('a video handle closes after $change changes', () async {
      final (registry, _) = await fixture(video: true);
      final session = await registry.openPlayback(ref);
      await changeContext(registry, change);
      await session.closed.timeout(const Duration(seconds: 2));
      expect(session.isClosed, true);
    });
  }
  test(
    'display preferences and other instance credentials preserve cached media',
    () async {
      final (registry, platform) = await fixture();
      await registry.media(ref);
      final instance = registry.store.find('one');
      await registry.store.save(
        instance.copyWith(name: 'Renamed', navigation: {'entry': 'other'}),
      );
      await registry.store.secrets.write('two', 'accessToken', 'other-user');
      await registry.media(ref);
      expect(platform.reads, 1);
    },
  );
  for (final video in [false, true]) {
    test(
      'normal credential renewal preserves the media intent (video=$video)',
      () async {
        final (registry, platform) = await fixture(video: video, renew: true);
        if (video) {
          final session = await registry.openPlayback(ref);
          final client = HttpClient();
          addTearDown(() => client.close(force: true));
          final response = await (await client.getUrl(session.uri)).close();
          expect(
            await response.fold<List<int>>(
              [],
              (all, bytes) => all..addAll(bytes),
            ),
            [8, 9],
          );
          expect(session.isClosed, false);
        } else {
          await registry.media(ref);
          await registry.media(ref);
          expect(platform.reads, 1);
        }
        expect(
          await registry.store.secrets.read('one', 'accessToken'),
          'renewed',
        );
      },
    );
  }
}
