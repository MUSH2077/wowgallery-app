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
import 'package:wowgallery/plugins/source_store.dart';

class _CountingAdapter implements HttpClientAdapter {
  int reads = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    reads++;
    return ResponseBody.fromBytes([1, 2, 3, 4], 200);
  }

  @override
  void close({bool force = false}) {}
}

class _TestRegistry extends SourceRegistry {
  _TestRegistry(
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
  late _TestRegistry registry;
  late _CountingAdapter adapter;
  late SourceStore store;
  late HostCacheManager cache;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('sync-media-cache-');
    addTearDown(() => dir.delete(recursive: true));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    final secrets = <String, String>{};
    store = SourceStore(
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
  if (r['operation'] == 'describe') return {'operations': ['resolveMedia']};
  return {
    'kind': 'http',
    'locator': 'https://example.test/avatar.png',
    'mimeType': 'image/png',
    'quality': 'thumbnail',
  };
}
''',
    );
    adapter = _CountingAdapter();
    final http = Dio()..httpClientAdapter = adapter;
    final platform = PlatformSourceBridge(store);
    cache = HostCacheManager(dir);
    registry = _TestRegistry(
      store,
      PluginPackages(
        dir,
        store.preferences,
        validate: (_) async {},
        bundled: {'fixture': package},
      ),
      SourceHostBridge(store, http: http, platformCall: platform.call),
      platform,
      cache,
    );
    addTearDown(() async {
      await registry.closePlayback();
      await registry.disposeCache();
    });
  });

  test(
    'sync hot-hit and locator secondary index deduplicate avatar fetches',
    () async {
      const hint = {
        'kind': 'http',
        'locator': 'https://example.test/avatar.png',
        'mimeType': 'image/png',
        'quality': 'thumbnail',
      };
      const workAvatar = AssetRef(
        WorkRef('one', 'work-1'),
        'avatar',
        quality: 'thumbnail',
      );
      const creatorAvatar = AssetRef(
        CreatorRef('one', 'creator-1'),
        'avatar',
        quality: 'thumbnail',
      );
      const otherInstanceAvatar = AssetRef(
        CreatorRef('two', 'creator-1'),
        'avatar',
        quality: 'thumbnail',
      );

      expect(registry.peekCachedMediaSync(workAvatar, hint: hint), isNull);

      final firstFile = await registry.media(workAvatar, hint: hint);
      expect(adapter.reads, 1);

      // Direct sync hit on the exact ref.
      expect(
        registry.peekCachedMediaSync(workAvatar)?.path,
        equals(firstFile.path),
      );
      // Secondary-index sync hit via matching locator under CreatorRef.
      expect(
        registry.peekCachedMediaSync(creatorAvatar, hint: hint)?.path,
        equals(firstFile.path),
      );
      // Async read under CreatorRef with same hint hits cached file without HTTP.
      final secondFile = await registry.media(creatorAvatar, hint: hint);
      expect(secondFile.path, equals(firstFile.path));
      expect(adapter.reads, 1);

      // Cross-instance mediaKey isolation blocks both sync and async locator reuse.
      expect(
        registry.peekCachedMediaSync(otherInstanceAvatar, hint: hint),
        isNull,
      );
      final otherFile = await registry.media(otherInstanceAvatar, hint: hint);
      expect(adapter.reads, 2);
      expect(otherFile.path, isNot(equals(firstFile.path)));

      // Invalidation clears instance one without disturbing instance two.
      await registry.invalidateAccount('one');
      expect(registry.peekCachedMediaSync(workAvatar, hint: hint), isNull);
      expect(registry.peekCachedMediaSync(creatorAvatar, hint: hint), isNull);
      expect(
        registry.peekCachedMediaSync(otherInstanceAvatar, hint: hint)?.path,
        equals(otherFile.path),
      );
    },
  );

  test('deleted cached file clears locator index on next read', () async {
    const hint = {
      'kind': 'http',
      'locator': 'https://example.test/avatar.png',
      'mimeType': 'image/png',
      'quality': 'thumbnail',
    };
    const workAvatar = AssetRef(
      WorkRef('one', 'work-2'),
      'avatar',
      quality: 'thumbnail',
    );
    const creatorAvatar = AssetRef(
      CreatorRef('one', 'creator-2'),
      'avatar',
      quality: 'thumbnail',
    );

    final file = await registry.media(workAvatar, hint: hint);
    expect(adapter.reads, 1);
    expect(
      registry.peekCachedMediaSync(creatorAvatar, hint: hint)?.path,
      equals(file.path),
    );

    await file.delete();
    // Default pure-memory lookup stays O(1) without synchronous disk stat().
    expect(
      registry.peekCachedMediaSync(workAvatar, hint: hint)?.path,
      equals(file.path),
    );
    // Explicit verifyDisk checks filesystem existence and rejects missing file.
    expect(
      registry.peekCachedMediaSync(workAvatar, hint: hint, verifyDisk: true),
      isNull,
    );
    expect(
      registry.peekCachedMediaSync(creatorAvatar, hint: hint, verifyDisk: true),
      isNull,
    );

    // Async read cleans up the stale entry and re-downloads cleanly.
    final refreshed = await registry.media(creatorAvatar, hint: hint);
    expect(adapter.reads, 2);
    expect(refreshed.existsSync(), isTrue);
    expect(
      registry.peekCachedMediaSync(creatorAvatar, hint: hint)?.path,
      equals(refreshed.path),
    );
  });
}
