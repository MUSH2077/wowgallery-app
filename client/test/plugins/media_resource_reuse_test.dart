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
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_read_queue.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

class ReusePlatform extends PlatformSourceBridge {
  ReusePlatform(super.store);
  Completer<void>? started, release;
  bool allowed = true;
  @override
  Future<bool> canReadCachedMedia(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref,
    String? kind,
  ) async {
    if (started?.isCompleted == false) started!.complete();
    if (release != null) await release!.future;
    return allowed &&
        await super.canReadCachedMedia(manifest, instance, ref, kind);
  }
}

class ImageAdapter implements HttpClientAdapter {
  int reads = 0;
  int thumbnailStatus = 200;
  bool rejectResolution = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    reads++;
    if (options.uri.path == '/thumb') {
      return ResponseBody.fromBytes([], thumbnailStatus);
    }
    if (rejectResolution && options.path.endsWith('/resolve')) {
      return ResponseBody.fromString('{}', 401);
    }
    return ResponseBody.fromBytes([1, 2, 3], 200);
  }

  @override
  void close({bool force = false}) {}
}

class ImageRegistry extends SourceRegistry {
  ImageRegistry(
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
  late ImageRegistry registry;
  late ImageAdapter adapter;
  late ReusePlatform platform;
  Completer<void>? deletionStarted, releaseDeletion;
  const work = WorkRef('one', 'work');
  const thumbnail = AssetRef(work, 'asset', quality: 'thumbnail');
  const medium = AssetRef(work, 'asset', quality: 'medium');
  setUp(() async {
    deletionStarted = releaseDeletion = null;
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('resource-reuse-');
    addTearDown(() => dir.delete(recursive: true));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    final secrets = <String, String>{};
    final store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (k) async => secrets[k],
        write: (k, v) async => secrets[k] = v,
        delete: (k) async => secrets.remove(k),
      ),
    );
    for (final id in ['one', 'two']) {
      await store.save(SourceInstance(id: id, pluginId: 'fixture', name: id));
    }
    final package = SourcePackage(
      PluginManifest.fromJson({
        'id': 'fixture',
        'name': 'Fixture',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': ['http'],
        'domains': ['example.test'],
      }),
      '''
Future<dynamic> sourcePlugin(Map r) async {
 if(r['operation']=='describe') return {'operations':['resolveMedia']};
 await hostCall('http', {'url':'https://example.test/resolve','method':'GET'});
 final q=r['parameters']['quality'];
 return {'kind':'http','locator':q=='blocked' ? 'https://denied.test/image' : q=='large' ? 'https://example.test/large' : 'https://example.test/image',
   'mimeType':q=='gif' ? 'image/gif' : 'image/png',
   'quality':q=='declared' ? 'large' : 'original',
   'headers':{'X-Test':q=='original' ? 'different' : 'same'}};
}
''',
    );
    adapter = ImageAdapter();
    final http = Dio()..httpClientAdapter = adapter;
    platform = ReusePlatform(store);
    addTearDown(() {
      if (platform.release?.isCompleted == false) platform.release!.complete();
    });
    registry = ImageRegistry(
      store,
      PluginPackages(
        dir,
        store.preferences,
        validate: (_) async {},
        bundled: {'fixture': package},
      ),
      SourceHostBridge(store, http: http, platformCall: platform.call),
      platform,
      HostCacheManager(
        dir,
        deleteFile: (file) async {
          if (deletionStarted?.isCompleted == false) {
            deletionStarted!.complete();
          }
          if (releaseDeletion != null) await releaseDeletion!.future;
          await file.delete();
        },
      ),
    );
    addTearDown(() async {
      await registry.closePlayback();
      await registry.disposeCache();
    });
  });
  for (final status in [404, 410, 401, 403, 429, 500]) {
    test(
      'only missing thumbnail can use same-site original ($status)',
      () async {
        adapter.thumbnailStatus = status;
        final read = registry.media(
          thumbnail,
          hint: {
            'kind': 'http',
            'locator': 'https://example.test/thumb',
            'quality': 'thumbnail',
            'mimeType': 'image/png',
            'thumbnailFallback': {
              'kind': 'http',
              'locator': 'https://example.test/original',
              'mimeType': 'image/png',
              'quality': 'original',
            },
          },
        );
        if (status == 404 || status == 410) {
          expect(await (await read).readAsBytes(), [1, 2, 3]);
          expect(adapter.reads, 2);
        } else {
          await expectLater(read, throwsA(isA<PluginExecutionException>()));
          expect(adapter.reads, 1);
        }
      },
    );
  }
  test(
    'a matching live cover prevents single-work resolution after cache miss',
    () async {
      int recovery = 0;
      ThumbnailReadToken token() => ThumbnailReadToken(
        prefetch: false,
        recover: (_) async {
          recovery++;
          return {
            'kind': 'http',
            'locator': 'https://example.test/thumb',
            'quality': 'thumbnail',
            'mimeType': 'image/png',
          };
        },
      );
      await registry.media(thumbnail, cancellation: token());
      await registry.media(thumbnail, cancellation: token());
      expect(recovery, 1);
      expect(adapter.reads, 1);
    },
  );
  test(
    'live resolution keeps selected quality but avoids identical image transfer',
    () async {
      final first = await registry.media(
        thumbnail,
        cancellation: CancelToken(),
      );
      expect(adapter.reads, 2); // Resolution plus image.
      final second = await registry.media(medium, cancellation: CancelToken());
      expect(
        adapter.reads,
        3,
      ); // Resolution still runs; identical bytes are reused.
      expect(second.path, first.path);
      expect(await second.readAsBytes(), [1, 2, 3]);
    },
  );
  for (final quality in ['large', 'original', 'gif', 'declared']) {
    test(
      'different locator, headers or MIME ($quality) still downloads selected resource',
      () async {
        final first = await registry.media(thumbnail);
        final selected = await registry.media(
          AssetRef(work, 'asset', quality: quality),
        );
        expect(adapter.reads, 4);
        expect(selected.path, isNot(first.path));
      },
    );
  }
  for (final ref in [
    AssetRef(WorkRef('two', 'work'), 'asset', quality: 'medium'),
    AssetRef(WorkRef('one', 'other'), 'asset', quality: 'medium'),
    AssetRef(work, 'other', quality: 'medium'),
  ]) {
    test('identical URL cannot cross source, work or asset ($ref)', () async {
      final first = await registry.media(thumbnail);
      final next = await registry.media(ref);
      expect(adapter.reads, 4);
      expect(next.path, isNot(first.path));
    });
  }
  for (final change in ['credentials', 'account', 'configuration']) {
    test('$change invalidates resource reuse', () async {
      final first = await registry.media(thumbnail);
      if (change == 'credentials') {
        await registry.store.secrets.write(
          'one',
          'accessToken',
          'synthetic-changed',
        );
      } else if (change == 'account') {
        await registry.invalidateAccount('one');
      } else {
        await registry.store.save(
          registry.store.find('one').copyWith(config: {'changed': true}),
        );
      }
      final next = await registry.media(medium);
      expect(adapter.reads, 4);
      expect(next.path, isNot(first.path));
    });
  }
  test('fresh read still downloads', () async {
    await registry.media(thumbnail);
    await registry.media(medium, fresh: true);
    expect(adapter.reads, 4);
  });
  test('removed identical file is downloaded again', () async {
    final first = await registry.media(thumbnail);
    await first.delete();
    final next = await registry.media(medium);
    expect(await next.exists(), true);
    expect(adapter.reads, 4);
  });
  test(
    'cache cleanup cannot remove candidate during permission handoff',
    () async {
      final first = await registry.media(thumbnail);
      platform.started = Completer<void>();
      platform.release = Completer<void>();
      final pending = registry.media(medium);
      await platform.started!.future;
      await registry.cache.clear({CacheCategory.browsing});
      platform.release!.complete();
      final result = await pending;
      expect(await result.exists(), true);
      expect(result.path, first.path);
    },
  );
  test(
    'cleanup already deleting candidate falls back to a new download',
    () async {
      final first = await registry.media(thumbnail);
      deletionStarted = Completer<void>();
      releaseDeletion = Completer<void>();
      final clearing = registry.cache.clear({CacheCategory.browsing});
      await deletionStarted!.future;
      try {
        final next = await registry.media(medium);
        final lease = registry.cache.retain(next);
        try {
          releaseDeletion!.complete();
          await clearing;
          expect(await next.exists(), true);
          expect(next.path, isNot(first.path));
          expect(adapter.reads, 4);
        } finally {
          lease.release();
        }
      } finally {
        if (!releaseDeletion!.isCompleted) releaseDeletion!.complete();
        await clearing;
      }
    },
  );
  test('live resolver failure cannot fall back to cached image', () async {
    await registry.media(thumbnail);
    adapter.rejectResolution = true;
    await expectLater(
      registry.media(medium),
      throwsA(isA<PluginExecutionException>()),
    );
    expect(adapter.reads, 3);
  });
  test('denied domain cannot use cached bytes', () async {
    await registry.media(thumbnail);
    await expectLater(
      registry.media(const AssetRef(work, 'asset', quality: 'blocked')),
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'permission',
        ),
      ),
    );
    expect(adapter.reads, 3);
  });
  for (final change in ['cancel', 'credentials', 'permission']) {
    test('$change during cache permission handoff rejects reuse', () async {
      await registry.media(thumbnail);
      platform.started = Completer<void>();
      platform.release = Completer<void>();
      final token = CancelToken();
      final result = expectLater(
        registry.media(medium, cancellation: token),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            change == 'cancel'
                ? 'cancelled'
                : change == 'credentials'
                ? 'auth_changed'
                : 'permission',
          ),
        ),
      );
      await platform.started!.future;
      if (change == 'cancel') {
        token.cancel();
      } else if (change == 'credentials') {
        await registry.store.secrets.write(
          'one',
          'accessToken',
          'synthetic-changed',
        );
      } else {
        platform.allowed = false;
      }
      platform.release!.complete();
      await result;
      expect(adapter.reads, 3);
    });
  }
}
