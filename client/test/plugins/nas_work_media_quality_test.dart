import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9YQAAAAASUVORK5CYII=',
);
const _path = '/albums/a folder/合成.png';
late Directory _root;

/// Replace only the NAS transport; Registry executes the complete generated
/// plugin, checks its manifest and context, and owns the cache/working copy.
class _NasPlatform extends PlatformSourceBridge {
  _NasPlatform(super.store, this.original);
  final File original;
  final resources = <MediaResource>[];
  bool allowed = true;
  Completer<void>? started, release;

  @override
  Future<bool> canReadCachedMedia(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref,
    String? kind,
  ) async {
    guardedRelativePath(ref.id, '${instance.config['rootPath']}');
    return allowed && manifest.permissions.contains(kind);
  }

  @override
  Future<File> readMedia(
    SourceInstance instance,
    MediaResource resource,
    CancelToken cancel, {
    void Function(int, int)? onProgress,
  }) async {
    guardedRelativePath(resource.locator, '${instance.config['rootPath']}');
    if (!allowed) {
      throw const PluginExecutionException(
        'Synthetic grant revoked',
        code: 'permission',
      );
    }
    resources.add(resource);
    started?.complete();
    await release?.future;
    onProgress?.call(_png.length, _png.length);
    return original;
  }
}

class _Fixture {
  _Fixture(this.registry, this.platform, this.work, this.manifest);
  final SourceRegistry registry;
  final _NasPlatform platform;
  final SourceWork work;
  final Map<String, dynamic> manifest;
  AssetRef ref([String quality = 'original']) =>
      AssetRef(work.ref, _path, quality: quality);
  MediaWorkSession session([String quality = 'original']) {
    final result = MediaWorkSession(
      registry,
      work,
      asset: ref(quality),
      page: 0,
      purpose: MediaWorkPurpose.edit,
    );
    addTearDown(result.close);
    return result;
  }
}

Future<_Fixture> _fixture(String plugin) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final values = <String, String>{};
  final store = SourceStore(
    preferences,
    SourceSecrets(
      read: (key) async => values[key],
      write: (key, value) async {
        values[key] = value;
      },
      delete: (key) async {
        values.remove(key);
      },
    ),
  );
  await store.save(
    SourceInstance(
      id: 'nas',
      pluginId: plugin,
      name: 'Synthetic NAS',
      config: {
        'rootPath': '/albums',
        if (plugin == 'webdav') 'baseUrl': 'https://nas.example/webdav',
        if (plugin == 'smb') ...{'host': 'nas.example', 'share': 'synthetic'},
      },
    ),
  );
  final directory = await _root.createTemp('$plugin-');
  final original = await File(
    '${directory.path}/source.png',
  ).writeAsBytes(_png);
  final platform = _NasPlatform(store, original);
  final manifest = jsonMap(
    jsonDecode(await File('../plugins/$plugin/manifest.json').readAsString()),
  );
  final package = SourcePackage(
    PluginManifest.fromJson(manifest),
    await File('../plugins/$plugin/main.dart').readAsString(),
  );
  // Test-only bundled package seam; production signed installation is unchanged.
  final registry = SourceRegistry(
    store,
    PluginPackages(
      directory,
      preferences,
      bundled: {plugin: package},
      validate: (_) async {},
    ),
    SourceHostBridge(store, platformCall: platform.call),
    platform,
    useHostPersistence: false,
  );
  addTearDown(() async {
    if (platform.release?.isCompleted == false) platform.release!.complete();
    await registry.closePlayback();
    await registry.disposeCache();
  });
  return _Fixture(
    registry,
    platform,
    await registry.getWork(const WorkRef('nas', _path)),
    manifest,
  );
}

Matcher _code(String code) =>
    isA<PluginExecutionException>().having((e) => e.code, 'code', code);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    _root = await Directory.systemTemp.createTemp('nas-working-quality-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => _root.path,
        );
  });
  tearDownAll(() => _root.delete(recursive: true));

  for (final plugin in ['webdav', 'smb']) {
    test(
      '$plugin actual generated plugin prepares and consumes an original working copy',
      () async {
        final f = await _fixture(plugin);
        final session = f.session();
        final input = await session.prepare();
        expect(
          (input.page, input.width, input.height, input.quality),
          (0, 1, 1, 'original'),
        );
        await session.use((file, _, __) async {
          expect(file.path, isNot(f.platform.original.path));
          expect(await file.readAsBytes(), _png);
          await file.writeAsBytes([9]);
        });
        expect(await f.platform.original.readAsBytes(), _png);
        expect(f.platform.resources, hasLength(1));
        expect(f.platform.resources.single.locator, _path);
        expect(f.platform.resources.single.mimeType, 'image/png');
        expect(f.platform.resources.single.quality, 'original');
      },
    );

    test(
      '$plugin declares only original without changing SDK, publisher or grants',
      () async {
        final f = await _fixture(plugin);
        final description = await f.registry.call('nas', 'describe', {});
        expect(description['mediaQualities'], ['original']);
        expect(f.manifest['version'], '1.1.0');
        expect(f.manifest['publisher'], 'wowgallery.base');
        expect(f.manifest['permissions'], [plugin, 'secrets', 'download']);
        expect(f.manifest['sdkMajor'], 1);
        expect(f.manifest['sdk'], {'min': '1.22.0', 'maxExclusive': '2.0.0'});
        for (final path in [_path, '/albums/photo.JPG', '/albums/clip.mp4']) {
          final raw = await f.registry.call('nas', 'resolveMedia', {
            'id': path,
            'quality': 'original',
          });
          expect(raw['quality'], 'original');
          expect(raw['locator'], path);
          expect(
            raw['mimeType'],
            path.endsWith('.JPG')
                ? 'image/jpeg'
                : path.endsWith('.mp4')
                ? 'video/mp4'
                : 'image/png',
          );
          expect(raw['kind'], plugin);
        }
      },
    );

    for (final quality in ['medium', 'large', 'thumbnail', 'preview']) {
      test(
        '$plugin $quality remains original bytes for browsing and is rejected for strict use',
        () async {
          final f = await _fixture(plugin);
          final raw = await f.registry.call('nas', 'resolveMedia', {
            'id': _path,
            'quality': quality,
          });
          expect(raw['quality'], 'original');
          expect(raw['locator'], _path);
          expect(raw['mimeType'], 'image/png');
          final browserFile = await f.registry.media(f.ref(quality));
          expect(await browserFile.readAsBytes(), _png);
          await expectLater(
            f.session(quality).prepare(),
            throwsA(_code('quality')),
          );
          expect(f.platform.resources, hasLength(1));
          expect(await f.registry.media(f.ref(quality)), browserFile);
          // NAS returns before the host's HTTP-only cross-quality reuse path.
          // Selecting original performs its own read; subsequent same-key
          // access must reuse that result, preserving the transport policy.
          await f.session().use(
            (file, _, __) async => expect(await file.readAsBytes(), _png),
          );
          expect(f.platform.resources, hasLength(2));
          expect(await (await f.registry.media(f.ref())).readAsBytes(), _png);
          expect(f.platform.resources, hasLength(2));
        },
      );
    }

    test(
      '$plugin revocation and account replacement block prepared consumption',
      () async {
        final f = await _fixture(plugin);
        final grant = f.session();
        await grant.prepare();
        f.platform.allowed = false;
        await expectLater(
          grant.use((_, __, ___) async => fail('revoked')),
          throwsA(_code('permission')),
        );
        f.platform.allowed = true;
        final account = f.session();
        await account.prepare();
        await f.registry.store.secrets.write(
          'nas',
          'password',
          'synthetic-replacement',
        );
        await expectLater(
          account.use((_, __, ___) async => fail('stale account')),
          throwsA(_code('auth_changed')),
        );
      },
    );

    test('$plugin cancellation rejects a late transport result', () async {
      final f = await _fixture(plugin);
      f.platform.started = Completer<void>();
      f.platform.release = Completer<void>();
      final session = f.session();
      final rejected = expectLater(
        session.prepare(),
        throwsA(_code('cancelled')),
      );
      await f.platform.started!.future;
      final closing = session.cancel();
      f.platform.release!.complete();
      await rejected;
      await closing;
      expect(await f.platform.original.readAsBytes(), _png);
    });
  }
}
