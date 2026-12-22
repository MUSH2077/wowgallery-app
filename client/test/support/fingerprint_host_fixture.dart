import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart' as signing;
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/core/host_diagnostics.dart';
import 'package:wowgallery/plugins/asset_fingerprints.dart';
import 'package:wowgallery/plugins/asset_fingerprint_cache.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

class _FutureFingerprintDatabase extends GeneratedDatabase {
  _FutureFingerprintDatabase(File file) : super(NativeDatabase(file));
  @override
  int get schemaVersion => 999;
  @override
  Iterable<TableInfo> get allTables => const [];
}

Future<void> createFutureFingerprintDatabase(File file) async {
  final database = _FutureFingerprintDatabase(file);
  try {
    await database.customSelect('SELECT 1').get();
  } finally {
    await database.close();
  }
}

/// Synthetic local input only; no production account, network or native grant.
class FingerprintPlatform extends PlatformSourceBridge {
  FingerprintPlatform(super.store, this.file);
  final File file;
  bool allowed = true;
  int reads = 0, checks = 0;
  Completer<void>? entered, release;
  Completer<void>? mediaEntered, mediaRelease, mediaCancelled;
  Future<void> Function(int)? onCheck;
  PluginManifest? lastCachedManifest;

  @override
  Future<bool> canReadCachedMedia(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref,
    String? kind,
  ) async {
    lastCachedManifest = manifest;
    checks++;
    await onCheck?.call(checks);
    entered?.complete();
    entered = null;
    await release?.future;
    return allowed;
  }

  @override
  Future<File> readMedia(
    SourceInstance instance,
    MediaResource resource,
    CancelToken cancel, {
    void Function(int, int)? onProgress,
  }) async {
    reads++;
    mediaEntered?.complete();
    mediaEntered = null;
    if (mediaRelease case final gate?) {
      try {
        await Future.any<void>([
          gate.future,
          cancel.whenCancel.then<void>((error) => throw error),
        ]);
      } catch (_) {
        if (cancel.isCancelled && mediaCancelled?.isCompleted == false) {
          mediaCancelled!.complete();
        }
        rethrow;
      }
    }
    return file;
  }
}

class FingerprintRegistry extends SourceRegistry {
  FingerprintRegistry(
    super.store,
    super.packages,
    super.bridge,
    super.platform,
    this.cache,
  ) : super(useHostPersistence: false);
  final HostCacheManager cache;
  bool cacheOnly = false;
  SourcePackage? packageOverride;
  Future<SourcePackage> Function(String)? packageProvider;
  HostDiagnostics? diagnosticsOverride;
  @override
  HostDiagnostics get diagnostics => diagnosticsOverride ?? super.diagnostics;
  Completer<void>? packageEntered, packageRelease;
  Future<AssetFingerprintCache> Function(Directory)? featureCacheFactory;
  @override
  Future<AssetFingerprintCache> openFingerprintFeatureCache(Directory root) =>
      featureCacheFactory?.call(root) ??
      super.openFingerprintFeatureCache(root);
  @override
  Future<HostCacheManager> prepareCache() async => cache;
  @override
  Future<SourcePackage> package(String id) async {
    if (cacheOnly) {
      throw StateError('Cache-only fingerprint activated a plugin');
    }
    packageEntered?.complete();
    packageEntered = null;
    await packageRelease?.future;
    return await packageProvider?.call(id) ??
        packageOverride ??
        await super.package(id);
  }
}

class FingerprintHostFixture {
  FingerprintHostFixture(this.root, this.registry, this.platform);
  final Directory root;
  final FingerprintRegistry registry;
  final FingerprintPlatform platform;
  Object? expectedCloseError;
  Future<void> installAuthorizedFixture() async {
    final source = registry.packages.bundled['fixture']!;
    final signer = signing.Ed25519();
    final key = await signer.newKeyPair();
    final public = await key.extractPublicKey();
    final archive = Archive()
      ..addFile(
        ArchiveFile.string(
          'manifest.json',
          jsonEncode(source.manifest.toJson()),
        ),
      )
      ..addFile(ArchiveFile.string('main.dart', source.source));
    final bytes = ZipEncoder().encode(archive);
    final signature = await signer.sign(bytes, keyPair: key);
    await registry.packages.trust(source.manifest.publisher, public.bytes);
    await registry.packages.install(
      SignedPluginPackage(bytes, signature.bytes, public.bytes),
    );
  }

  AssetRef ref([String id = 'page-1']) =>
      AssetRef(const WorkRef('one', 'work'), id, quality: 'thumbnail');
  Future<FingerprintResult?> compute({
    AssetRef? asset,
    PluginCancellation? cancellation,
    bool Function()? current,
  }) => registry.fingerprintCachedThumbnail(
    asset ?? ref(),
    cancellation: cancellation ?? PluginCancellation(),
    isCurrent: current ?? () => true,
  );
  Future<void> warm({
    String page = 'page-1',
    String quality = 'thumbnail',
    bool fresh = false,
  }) async {
    registry.cacheOnly = false;
    await registry.media(
      AssetRef(const WorkRef('one', 'work'), page, quality: quality),
      fresh: fresh,
    );
    registry.cacheOnly = true;
  }

  Future<void> close() async {
    if (platform.release?.isCompleted == false) platform.release!.complete();
    if (platform.mediaRelease?.isCompleted == false) {
      platform.mediaRelease!.complete();
    }
    if (registry.packageRelease?.isCompleted == false) {
      registry.packageRelease!.complete();
    }
    try {
      await registry.disposeCache();
    } catch (error) {
      if (!identical(error, expectedCloseError)) rethrow;
    }
    await registry.closePlayback();
    await registry.cache.flushOwnership();
  }
}

Future<FingerprintHostFixture> fingerprintHostFixture(
  Directory parent, {
  String? actualQuality,
  bool omitQuality = false,
  String mimeType = 'image/png',
  List<int>? inputBytes,
}) async {
  SharedPreferences.setMockInitialValues({});
  final values = <String, String>{};
  final store = SourceStore(
    await SharedPreferences.getInstance(),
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
  final root = await parent.createTemp('fingerprint-');
  final image = img.Image(width: 40, height: 40);
  for (var y = 0; y < 40; y++) {
    for (var x = 0; x < 40; x++) {
      image.setPixelRgb(x, y, x * 6, y * 6, (x + y) * 3);
    }
  }
  final file = await File(
    '${root.path}/source-123',
  ).writeAsBytes(inputBytes ?? img.encodePng(image));
  final platform = FingerprintPlatform(store, file);
  await store.save(
    SourceInstance(
      id: 'one',
      pluginId: 'fixture',
      name: 'One',
      config: {'quality': actualQuality, 'omit': omitQuality, 'mime': mimeType},
    ),
  );
  final source = SourcePackage(
    PluginManifest.fromJson({
      'id': 'fixture',
      'name': 'Fixture',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'permissions': ['documents', 'secrets'],
    }),
    '''
Future<dynamic> sourcePlugin(Map r) async {
  if (r['operation']=='describe') return {'operations':['resolveMedia','refreshAuth']};
  if (r['operation']=='refreshAuth') {
    await hostCall('secretWrite',{'field':'accessToken','value':'synthetic-renewal'});
    return {};
  }
  return {'kind':'document','locator':'synthetic-thumbnail','mimeType':r['config']['mime'],
    if(r['config']['omit']!=true) 'quality':r['config']['quality'] ?? r['parameters']['quality']};
}
''',
  );
  final registry = FingerprintRegistry(
    store,
    PluginPackages(
      Directory('${root.path}/plugins'),
      store.preferences,
      bundled: {'fixture': source},
      validate: (_) async {},
    ),
    SourceHostBridge(store, platformCall: platform.call),
    platform,
    HostCacheManager(root),
  );
  return FingerprintHostFixture(root, registry, platform);
}
