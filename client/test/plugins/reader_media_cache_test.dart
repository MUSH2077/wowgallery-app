import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

class FilePlatform extends PlatformSourceBridge {
  FilePlatform(super.store, this.file);
  final File file;
  int reads = 0;
  bool allowed = true;
  bool uniqueFiles = false;
  @override
  Future<bool> canReadCachedMedia(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref,
    String? kind,
  ) async {
    expect(ref.id, 'fixture');
    expect(kind, 'document');
    return allowed;
  }

  Completer<void>? gate, started;
  @override
  Future<File> readMedia(
    SourceInstance instance,
    MediaResource resource,
    CancelToken cancel, {
    void Function(int, int)? onProgress,
  }) async {
    reads++;
    if (started?.isCompleted == false) started!.complete();
    if (gate != null) await gate!.future;
    if (cancel.isCancelled) {
      throw const PluginExecutionException('Cancelled', code: 'cancelled');
    }
    return uniqueFiles
        ? File('${file.path}-$reads').writeAsString('fixture')
        : file;
  }
}

class CachedRegistry extends SourceRegistry {
  CachedRegistry(
    super.store,
    super.packages,
    super.bridge,
    super.platform,
    this.cache,
  ) : super(useHostPersistence: false);
  final HostCacheManager cache;
  @override
  Future<HostCacheManager> prepareCache() async => cache;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'media disposal settles across error zones without losing caller failure',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp('reader-cache-');
      addTearDown(() => directory.delete(recursive: true));
      final file = await File(
        '${directory.path}/image',
      ).writeAsString('fixture');
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      );
      await store.save(
        const SourceInstance(id: 'one', pluginId: 'fixture', name: 'Fixture'),
      );
      final package = SourcePackage(
        PluginManifest.fromJson({
          'id': 'fixture',
          'name': 'Fixture',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': ['documents'],
        }),
        "dynamic sourcePlugin(Map r) { if(r['operation']=='describe') return {'operations':['resolveMedia']}; return {'kind':'document','locator':'fixture','mimeType':'image/png'}; }",
      );
      final platform = FilePlatform(store, file);
      final registry = CachedRegistry(
        store,
        PluginPackages(
          directory,
          store.preferences,
          validate: (_) async {},
          bundled: {'fixture': package},
        ),
        SourceHostBridge(store, platformCall: platform.call),
        platform,
        HostCacheManager(directory),
      );
      const ref = AssetRef(WorkRef('one', 'work'), 'asset');

      platform.gate = Completer<void>();
      platform.started = Completer<void>();
      final originalObserved = Completer<void>();
      final uncaught = <Object>[];
      runZonedGuarded(
        () {
          registry
              .media(ref, cancellation: CancelToken())
              .then<void>(
                (_) => originalObserved.completeError(
                  StateError('Unexpected success'),
                ),
                onError: (Object error, StackTrace stack) {
                  expect(error, isA<PluginExecutionException>());
                  originalObserved.complete();
                },
              );
        },
        (error, stack) {
          uncaught.add(error);
        },
      );
      await platform.started!.future;
      var closed = false;
      final closing = registry.disposeCache().then((_) {
        closed = true;
      });
      platform.gate!.complete();
      await originalObserved.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(uncaught, isEmpty);
      expect(closed, isTrue);
      await closing.timeout(const Duration(seconds: 2));
    },
  );
  test(
    'completed files are reused by cancellable readers; cancellation and configuration never reuse stale files',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp('reader-cache-');
      addTearDown(() => directory.delete(recursive: true));
      final file = await File(
        '${directory.path}/image',
      ).writeAsString('fixture');
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      );
      await store.save(
        const SourceInstance(id: 'one', pluginId: 'fixture', name: 'Fixture'),
      );
      final package = SourcePackage(
        PluginManifest.fromJson({
          'id': 'fixture',
          'name': 'Fixture',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': ['documents'],
        }),
        "dynamic sourcePlugin(Map r) { if(r['operation']=='describe') return {'operations':['resolveMedia']}; return {'kind':'document','locator':'fixture','mimeType':'image/png'}; }",
      );
      final platform = FilePlatform(store, file);
      final registry = CachedRegistry(
        store,
        PluginPackages(
          directory,
          store.preferences,
          validate: (_) async {},
          bundled: {'fixture': package},
        ),
        SourceHostBridge(store, platformCall: platform.call),
        platform,
        HostCacheManager(directory),
      );
      const ref = AssetRef(WorkRef('one', 'work'), 'asset');
      await registry.media(ref, cancellation: CancelToken());
      await registry.media(ref, cancellation: CancelToken());
      await registry.media(ref);
      expect(platform.reads, 1);
      platform.allowed = false;
      await expectLater(
        registry.media(ref, cancellation: CancelToken()),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'permission',
          ),
        ),
      );
      expect(platform.reads, 1);
      platform.allowed = true;
      final cancelled = CancelToken()..cancel();
      await expectLater(
        registry.media(ref, cancellation: cancelled),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(platform.reads, 1);
      await store.save(
        store.find('one').copyWith(config: {'directory': 'changed'}),
      );
      await registry.media(ref, cancellation: CancelToken());
      expect(platform.reads, 2);
      await registry.invalidateAccount('one');
      await registry.media(ref, cancellation: CancelToken());
      expect(platform.reads, 3);
      platform.gate = Completer<void>();
      platform.started = Completer<void>();
      final token = CancelToken();
      final loading = registry.media(
        const AssetRef(WorkRef('one', 'work'), 'second'),
        cancellation: token,
      );
      final assertion = expectLater(
        loading,
        throwsA(isA<PluginExecutionException>()),
      );
      await platform.started!.future;
      token.cancel();
      platform.gate!.complete();
      await assertion;
      platform.gate = null;
      await registry.media(
        const AssetRef(WorkRef('one', 'work'), 'second'),
        cancellation: CancelToken(),
      );
      expect(platform.reads, 5);
      platform.uniqueFiles = true;
      final a = await registry.media(ref, fresh: true);
      registry.cache.register(a, CacheCategory.browsing);
      await store.save(
        store.find('one').copyWith(config: {'directory': 'other'}),
      );
      final b = await registry.media(ref);
      registry.cache.register(b, CacheCategory.browsing);
      final lease = registry.cache.retain(b);
      await registry.cache.clear({CacheCategory.browsing});
      expect(await a.exists(), false);
      await store.save(
        store.find('one').copyWith(config: {'directory': 'changed'}),
      );
      final restored = await registry.media(ref);
      expect(await restored.exists(), true);
      expect(restored.path, isNot(a.path));
      await store.save(
        const SourceInstance(id: 'two', pluginId: 'fixture', name: 'Other'),
      );
      const otherRef = AssetRef(WorkRef('two', 'work'), 'asset');
      final other = await registry.media(otherRef);
      await registry.invalidateAccount('one');
      expect((await registry.media(otherRef)).path, other.path);
      registry.invalidateMedia();
      expect(await other.exists(), true);
      expect((await registry.media(otherRef)).path, isNot(other.path));
      lease.release();
    },
  );
  test(
    'unknown authenticated identities do not share anonymous reading progress',
    () async {
      SharedPreferences.setMockInitialValues({});
      final secrets = <String, String>{};
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (key) async => secrets[key],
          write: (key, value) async => secrets[key] = value,
          delete: (key) async => secrets.remove(key),
        ),
      );
      await store.save(
        const SourceInstance(id: 'one', pluginId: 'fixture', name: 'Fixture'),
      );
      final registry = SourceRegistry(
        store,
        PluginPackages(
          Directory.systemTemp,
          store.preferences,
          validate: (_) async {},
        ),
        SourceHostBridge(store, platformCall: (_, __, ___, ____) async => null),
        PlatformSourceBridge(store),
        useHostPersistence: false,
      );
      final description = SourceDescription.fromJson({});
      expect(await registry.readerAccount('one', description), 'anonymous');
      await store.secrets.write('one', 'refreshToken', 'fixture');
      expect(await registry.readerAccount('one', description), null);
      await store.secrets.write('one', 'userId', '123');
      final account = await registry.readerAccount('one', description);
      expect(account, isNotNull);
      expect(
        account,
        isNot('anonymous'),
        reason: 'Authenticated identity must have its own namespace',
      );
    },
  );
}
