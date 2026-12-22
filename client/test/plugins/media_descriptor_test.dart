import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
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

class DescriptorPlatform extends PlatformSourceBridge {
  DescriptorPlatform(super.store, this.file);
  final File file;
  int reads = 0;
  @override
  Future<File> readMedia(
    SourceInstance instance,
    MediaResource resource,
    CancelToken cancel, {
    void Function(int, int)? onProgress,
  }) async {
    reads++;
    return file;
  }
}

class DelayedMediaAdapter implements HttpClientAdapter {
  final started = Completer<void>();
  final response = Completer<ResponseBody>();
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    if (!started.isCompleted) started.complete();
    return response.future;
  }

  @override
  void close({bool force = false}) {}
}

class DescriptorRegistry extends SourceRegistry {
  DescriptorRegistry(
    super.store,
    super.packages,
    super.bridge,
    super.platform,
    this.cache,
  ) : super(useHostPersistence: false);
  final HostCacheManager cache;
  bool pauseClosing = false;
  final closing = Completer<void>(), releaseClosing = Completer<void>();
  @override
  Future<HostCacheManager> prepareCache() async => cache;
  @override
  Future<void> closePlayback([String? id]) async {
    if (pauseClosing) {
      pauseClosing = false;
      closing.complete();
      await releaseClosing.future;
    }
    await super.closePlayback(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DescriptorRegistry registry;
  late DescriptorPlatform platform;
  late Directory directory;
  const ref = AssetRef(WorkRef('one', 'work'), 'asset');
  Future<void> resource(Map<String, dynamic> value) => registry.store.save(
    registry.store.find('one').copyWith(config: {'resource': value}),
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('media-descriptor-');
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
      const SourceInstance(id: 'one', pluginId: 'fixture', name: 'One'),
    );
    final package = SourcePackage(
      PluginManifest.fromJson({
        'id': 'fixture',
        'name': 'Fixture',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': ['documents', 'http'],
        'domains': ['example.test'],
      }),
      "dynamic sourcePlugin(Map r) { if(r['operation']=='describe') return {'operations':['resolveMedia'],'playback':{'containers':['video/mp4','video/webm']}}; return r['config']['resource']; }",
    );
    platform = DescriptorPlatform(
      store,
      await File('${directory.path}/fixture').writeAsString('fixture'),
    );
    registry = DescriptorRegistry(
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
  });
  tearDown(() async {
    await registry.closePlayback();
    await registry.disposeCache();
    await directory.delete(recursive: true);
  });

  test(
    'closing cancels pending HTTP and drains abandoned attribution before returning',
    () async {
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      final adapter = DelayedMediaAdapter();
      registry.bridge.http.httpClientAdapter = adapter;
      await resource({
        'kind': 'http',
        'locator': 'https://example.test/image',
        'mimeType': 'image/png',
      });
      final rejected = expectLater(
        registry.media(ref, fresh: true),
        throwsA(
          anyOf(
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.cancel,
            ),
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'cancelled',
            ),
          ),
        ),
      );
      await adapter.started.future;
      await registry.disposeCache();
      await rejected;
      final before = (await registry.cache.inspectByInstance());
      expect(before, isEmpty);
      adapter.response.complete(ResponseBody.fromBytes([1, 2, 3], 200));
      await Future<void>.delayed(Duration.zero);
      expect(await registry.cache.inspectByInstance(), isEmpty);
      expect(
        (await directory.list().toList()).whereType<File>().where(
          (f) => f.uri.pathSegments.last.startsWith('source-media-'),
        ),
        isEmpty,
      );
    },
  );
  for (final change in ['none', 'beforeResponse', 'duringClose']) {
    final changed = change != 'none';
    test(
      'HTTP authentication failure respects the captured context ($change)',
      () async {
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
        addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
        final adapter = DelayedMediaAdapter();
        registry.bridge.http.httpClientAdapter = adapter;
        addTearDown(() {
          if (!adapter.response.isCompleted) {
            adapter.response.complete(ResponseBody.fromString('', 401));
          }
          if (!registry.releaseClosing.isCompleted) {
            registry.releaseClosing.complete();
          }
        });
        await resource({
          'kind': 'http',
          'locator': 'https://example.test/image',
          'mimeType': 'image/png',
        });
        final rejected = expectLater(
          registry.media(ref, fresh: true),
          throwsA(
            isA<PluginExecutionException>().having(
              (error) => error.code,
              'code',
              changed ? 'auth_changed' : 'auth',
            ),
          ),
        );
        await adapter.started.future.timeout(const Duration(seconds: 2));
        if (change == 'beforeResponse') {
          await registry.store.secrets.write('one', 'accessToken', 'new');
        }
        registry.pauseClosing = change == 'duringClose';
        adapter.response.complete(ResponseBody.fromString('', 401));
        if (change == 'duringClose') {
          await registry.closing.future.timeout(const Duration(seconds: 2));
          await registry.store.secrets.write('one', 'accessToken', 'new');
          registry.releaseClosing.complete();
        }
        await rejected;
        expect(registry.accountVersion('one'), changed ? 0 : 1);
        if (changed) {
          expect(
            await registry.store.secrets.read('one', 'accessToken'),
            'new',
          );
        }
      },
    );
  }

  test(
    'legacy image defaults and future optional metadata remain compatible',
    () async {
      await resource({
        'kind': 'document',
        'locator': 'fixture',
        'futureExtension': {'revision': 2},
        'headers': {'x-count': 7},
      });
      final value = await registry.resolveMedia(ref);
      expect(value.mimeType, 'image/jpeg');
      expect(value.quality, 'original');
      expect(value.headers, {'x-count': '7'});
      expect((await registry.media(ref, fresh: true)).existsSync(), true);
    },
  );
  test(
    'existing image animation and video MIME values retain their identity',
    () async {
      for (final mime in [
        'image/png',
        'image/gif',
        'video/mp4',
        'video/webm',
      ]) {
        await resource({
          'kind': 'document',
          'locator': 'fixture',
          'mimeType': mime,
        });
        expect((await registry.resolveMedia(ref)).mimeType, mime);
      }
    },
  );
  for (final route in ['resolve', 'load', 'hint', 'playback']) {
    for (final mime in ['audio/mpeg', 'text/plain', 'application/zip']) {
      test(
        '$route rejects explicit unsupported $mime before file access',
        () async {
          final raw = {
            'kind': 'document',
            'locator': 'fixture',
            'mimeType': mime,
          };
          await resource(raw);
          final Future<Object?> pending = switch (route) {
            'resolve' => registry.resolveMedia(ref),
            'load' => registry.media(ref, fresh: true),
            'hint' => registry.media(ref, hint: raw, fresh: true),
            _ => registry.openPlayback(ref),
          };
          await expectLater(
            pending,
            throwsA(
              isA<PluginExecutionException>().having(
                (error) => error.code,
                'code',
                'unsupported',
              ),
            ),
          );
          expect(platform.reads, 0);
        },
      );
    }
  }
  test(
    'Ugoira archives retain the animation route without enabling general ZIP reading',
    () async {
      final raw = {
        'kind': 'document',
        'locator': 'fixture',
        'mimeType': 'application/zip',
      };
      await resource(raw);
      const animation = AssetRef(
        WorkRef('one', 'work'),
        'animation',
        quality: 'animation',
      );
      expect(
        (await registry.resolveMedia(animation)).mimeType,
        'application/zip',
      );
      expect(
        (await registry.media(animation, hint: raw, fresh: true)).existsSync(),
        true,
      );
    },
  );
  test(
    'malformed known fields produce a media error instead of a cast failure',
    () async {
      for (final raw in [
        {'kind': 'document'},
        {'kind': 'document', 'locator': 'fixture', 'mimeType': 7},
        {'kind': 'document', 'locator': '   '},
      ]) {
        await resource(raw);
        await expectLater(
          registry.resolveMedia(ref),
          throwsA(
            isA<PluginExecutionException>().having(
              (error) => error.code,
              'code',
              'media',
            ),
          ),
        );
      }
    },
  );
}
