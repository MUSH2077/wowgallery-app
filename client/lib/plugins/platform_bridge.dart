import 'dart:io';
import '../core/host_cache.dart';
import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dart_smb2/dart_smb2.dart';
import 'directory_file_order.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:webdav_client/webdav_client.dart' as dav;
import 'plugin_runtime.dart';
import 'source_store.dart';
import 'media_files.dart';
import 'byte_range_transport.dart';
import 'wasm_compute.dart';

part 'platform_playback.dart';

const sourcePlatformChannel = MethodChannel(
  'io.wowgallery.wowgallery/source_platform',
);

Future<PermissionState> requestHostVisualMediaPermission(RequestType type) =>
    PhotoManager.requestPermissionExtend(
      requestOption: PermissionRequestOption(
        androidPermission: AndroidPermission(type: type, mediaLocation: false),
      ),
    );

String guardedRelativePath(String input, String root) {
  final parts = input.replaceAll('\\', '/').split('/');
  if (parts.any((part) => part == '..' || part.contains('\u0000'))) {
    throw const PluginExecutionException('目录超出来源授权范围', code: 'permission');
  }
  final value =
      '/${parts.where((part) => part.isNotEmpty && part != '.').join('/')}';
  final base =
      '/${root.replaceAll('\\', '/').split('/').where((part) => part.isNotEmpty).join('/')}';
  if (root
      .split(RegExp(r'[/\\]'))
      .any((part) => part == '..' || part.contains('\u0000'))) {
    throw const PluginExecutionException('授权根目录无效', code: 'permission');
  }
  if (base != '/' && value != base && !value.startsWith('$base/')) {
    throw const PluginExecutionException('目录超出来源授权范围', code: 'permission');
  }
  return value;
}

/// SDK file paths contain decoded names; encode each segment exactly once.
String guardedWebDavPath(String input, String root) {
  final value = guardedRelativePath(input, root);
  for (final segment in value.split('/')) {
    if (!RegExp(r'%[0-9a-fA-F]{2}').hasMatch(segment)) {
      continue;
    }
    final decoded = Uri.decodeComponent(segment);
    if (decoded == '.' ||
        decoded == '..' ||
        decoded.contains('/') ||
        decoded.contains('\\') ||
        decoded.contains('\u0000')) {
      throw const PluginExecutionException('编码路径超出授权范围', code: 'permission');
    }
  }
  return value.split('/').map(Uri.encodeComponent).join('/');
}

bool supportedImage(String name) => RegExp(
  r'\.(jpe?g|png|gif|webp|bmp|heic|heif|avif)$',
  caseSensitive: false,
).hasMatch(name);

String guardedDirectoryChild(String parent, String name) {
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      name.contains('/') ||
      name.contains('\\') ||
      name.contains('\u0000')) {
    throw const PluginExecutionException('文件服务器返回了无效名称', code: 'permission');
  }
  return '${parent == '/' ? '' : parent}/$name';
}

typedef PlatformMediaStorage = ({
  Directory temporary,
  Future<HostCacheManager> Function() cache,
});

class PlatformSourceBridge {
  /// Resolve an authorized app-owned Wallpaper Engine Workshop video file
  /// without opening a remote transport or bypassing permission checks.
  Future<String?> wallpaperWorkshopVideoUri(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref,
  ) async {
    if (!manifest.permissions.contains('steamWorkshop') ||
        !RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(ref.id)) {
      return null;
    }
    final raw = await sourcePlatformChannel.invokeMethod<Object?>(
      'steamWorkshop',
      {'action': 'localStatus', 'id': ref.id},
    );
    final data = jsonMap(raw);
    if (data['downloaded'] != true || data['type'] != 'video') return null;
    final path = data['filePath'];
    if (path is! String || path.isEmpty) return null;
    return Uri.file(path).toString();
  }

  /// Resolve an authorized Android MediaStore asset without opening a source
  /// script, a browsing cache file or a remote transport.
  Future<String?> wallpaperPhotoUri(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref, {
    required bool video,
  }) async {
    if (!await canReadCachedMedia(manifest, instance, ref, 'photo')) {
      return null;
    }
    final entity = await AssetEntity.fromId(ref.id);
    if (entity?.type != (video ? AssetType.video : AssetType.image)) {
      return null;
    }
    return entity!.getMediaUrl();
  }

  Future<bool> canReadCachedMedia(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref,
    String? kind,
  ) async {
    if (kind == 'document') {
      if (!manifest.permissions.contains('documents')) return false;
      await sourcePlatformChannel.invokeMethod<Object?>('documentInfo', {
        'root': instance.config['directoryUri'],
        'uri': ref.id,
      });
      return true;
    }
    if (kind != 'photo') return manifest.permissions.contains(kind);
    if (!manifest.permissions.contains('media')) return false;
    final entity = await AssetEntity.fromId(ref.id);
    if (entity == null) return false;
    final permission = await PhotoManager.getPermissionState(
      requestOption: PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: switch (entity.type) {
            AssetType.video => RequestType.video,
            AssetType.audio => throw const PluginExecutionException(
              '音频不支持浏览',
              code: 'unsupported',
            ),
            _ => RequestType.image,
          },
          mediaLocation: false,
        ),
      ),
    );
    if (!permission.hasAccess) return false;
    return permission != PermissionState.limited ||
        await AssetEntity.fromId(ref.id) != null;
  }

  PlatformSourceBridge(this.store, {this.mediaCache});
  final SourceStore store;

  /// An explicit cache scopes both native copies and their attribution ledger.
  final HostCacheManager? mediaCache;

  /// Instance seam for the existing default environment. The cache is lazy so
  /// destination creation still precedes acquisition, exactly as before.
  Future<PlatformMediaStorage> defaultMediaStorage() async =>
      (temporary: await getTemporaryDirectory(), cache: () => hostCacheManager);

  /// Native origin accessor; host fixtures may supply only their declared file.
  /// Android callers retain the actual PhotoManager Future and media checks.
  Future<File?> originalMediaFile(AssetEntity entity) => entity.originFile;
  String? _originSnapshot;
  Map<String, Map<String, dynamic>> _origins = {};
  Future<Object?> call(
    SourceInstance instance,
    String operation,
    Map<String, dynamic> arguments,
    CancelToken cancel,
  ) async {
    if (cancel.isCancelled) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    try {
      switch (operation) {
        case 'compute':
          return await runWasmComputation(arguments, cancel);
        case 'text':
          if (!Platform.isAndroid) {
            throw const PluginExecutionException(
              '此平台尚不支持该文本规则验证',
              code: 'unsupported',
            );
          }
          return await sourcePlatformChannel.invokeMethod<Object?>(
            'validateText',
            {'text': arguments['text']},
          );
        case 'media':
          return await _photos(arguments);
        case 'documents':
          final root = instance.config['directoryUri'] as String?;
          if (root == null || root.isEmpty) {
            throw const PluginExecutionException(
              '请先选择并授权文件夹',
              code: 'permission',
            );
          }
          final result = await sourcePlatformChannel.invokeMethod<Object?>(
            arguments['action'] == 'detail' ? 'documentInfo' : 'listDocuments',
            {
              'root': root,
              'uri': arguments['id'] ?? arguments['directory'] ?? root,
              'query': arguments['query'] ?? '',
              'offset': arguments['cursor']?['offset'] ?? 0,
              'sort': arguments['sort'] ?? 'name',
            },
          );
          final data = jsonMap(result);
          Map<String, dynamic> normalize(Map<String, dynamic> work) => {
            ...work,
            'assets': [
              for (final asset in jsonMaps(work['assets']))
                () {
                  final normalized = Map<String, dynamic>.from(
                    documentMediaAsset(
                      asset,
                      '${asset['fileName'] ?? work['title']}',
                    ),
                  );
                  if (sourcePlayableMimeTypes.contains(
                        normalized['mimeType'],
                      ) &&
                      normalized['thumbnailResource'] == null) {
                    normalized['thumbnailResource'] = {
                      'kind': 'document',
                      'locator': '${asset['id']}',
                      'mimeType': 'image/jpeg',
                      'quality': 'thumbnail',
                    };
                  }
                  return normalized;
                }(),
            ],
          };
          return arguments['action'] == 'detail'
              ? normalize(data)
              : {
                  ...data,
                  'items': jsonMaps(data['items']).map(normalize).toList(),
                };
        case 'webdav':
          return await _webdav(instance, arguments, cancel);
        case 'smb':
          return await _smb(instance, arguments, cancel);
        case 'steamWorkshop':
          return await _steamWorkshop(instance, arguments, cancel);
      }
      throw const PluginExecutionException('未知平台能力');
    } on PluginExecutionException {
      rethrow;
    } on PlatformException catch (_) {
      throw const PluginExecutionException(
        '目录授权已失效，请重新选择文件夹',
        code: 'permission',
      );
    } on DioException catch (error) {
      throw PluginExecutionException(
        error.response?.statusCode == 401 ? '服务器认证失败' : '文件服务器连接失败，请检查网络',
        code: error.response?.statusCode == 401 ? 'auth' : 'network',
      );
    } on Smb2Exception catch (_) {
      throw const PluginExecutionException(
        'SMB 连接或读取失败，请检查共享、账号及网络',
        code: 'network',
      );
    }
  }

  Future<Map<String, dynamic>> _photos(Map<String, dynamic> args) async {
    final detail = args['action'] == 'detail'
        ? await AssetEntity.fromId('${args['id']}')
        : null;
    final type = detail == null
        ? switch (args['mediaType']) {
            'video' => RequestType.video,
            'audio' => throw const PluginExecutionException(
              '音频不支持浏览',
              code: 'unsupported',
            ),
            'visual' || 'all' => RequestType.common,
            _ => RequestType.image,
          }
        : switch (detail.type) {
            AssetType.video => RequestType.video,
            AssetType.audio => throw const PluginExecutionException(
              '音频不支持浏览',
              code: 'unsupported',
            ),
            _ => RequestType.image,
          };
    if (args['action'] == 'permission') {
      final result = await requestHostVisualMediaPermission(type);
      return {'status': result.name, 'ok': result.hasAccess};
    }
    final permission = await PhotoManager.getPermissionState(
      requestOption: PermissionRequestOption(
        androidPermission: AndroidPermission(type: type, mediaLocation: false),
      ),
    );
    if (!permission.hasAccess) {
      throw const PluginExecutionException(
        '请授权照片访问；有限授权仅显示所选照片',
        code: 'permission',
      );
    }
    if (args['action'] == 'detail') {
      final asset = detail;
      if (asset == null ||
          !{AssetType.image, AssetType.video}.contains(asset.type)) {
        throw const PluginExecutionException(
          '照片已删除或不在授权范围内',
          code: 'permission',
        );
      }
      return _photoWork(asset);
    }
    if (args['action'] == 'timeline') {
      final allPaths = await PhotoManager.getAssetPathList(
        type: type,
        onlyAll: true,
      );
      final all = allPaths.firstOrNull;
      if (all == null) {
        return {'items': const <Map<String, dynamic>>[], 'cursor': null};
      }
      final page = (args['cursor']?['page'] as num?)?.toInt() ?? 0;
      final assets = await all.getAssetListPaged(page: page, size: 60);
      final query = '${args['query'] ?? ''}'.toLowerCase();
      return {
        'items': assets
            .where(
              (asset) =>
                  query.isEmpty ||
                  (asset.title ?? '').toLowerCase().contains(query),
            )
            .map(_photoWork)
            .toList(),
        'cursor': (page + 1) * 60 < await all.assetCountAsync
            ? {'page': page + 1}
            : null,
      };
    }
    final albums = await PhotoManager.getAssetPathList(type: type);
    if (args['collection'] == null || '${args['collection']}'.isEmpty) {
      final query = '${args['query'] ?? ''}'.trim().toLowerCase();
      final includeCover = args['includeCover'] == true;
      return {
        'collections': await Future.wait(
          albums.where((album) => album.name.toLowerCase().contains(query)).map(
            (album) async {
              final count = await album.assetCountAsync;
              String? coverAssetId;
              if (includeCover && count > 0) {
                try {
                  final first = await album.getAssetListRange(start: 0, end: 1);
                  if (first.isNotEmpty) {
                    coverAssetId = first.first.id;
                  }
                } catch (_) {
                  // Best-effort cover metadata; never fail album listing.
                }
              }
              return {
                'id': album.id,
                'name': album.name,
                'count': count,
                if (coverAssetId != null) 'coverAssetId': coverAssetId,
              };
            },
          ),
        ),
        'warning': permission == PermissionState.limited
            ? '按相册名称搜索，当前仅显示已授权相册'
            : '按相册名称搜索；进入相册后按文件名查找',
      };
    }
    final album = albums
        .where((album) => album.id == args['collection'])
        .firstOrNull;
    if (album == null) {
      throw const PluginExecutionException('相册不存在或授权已变化', code: 'permission');
    }
    final page = (args['cursor']?['page'] as num?)?.toInt() ?? 0;
    final assets = await album.getAssetListPaged(page: page, size: 60);
    final query = '${args['query'] ?? ''}'.toLowerCase();
    return {
      'items': assets
          .where(
            (asset) =>
                query.isEmpty ||
                (asset.title ?? '').toLowerCase().contains(query),
          )
          .map(_photoWork)
          .toList(),
      'cursor': (page + 1) * 60 < await album.assetCountAsync
          ? {'page': page + 1}
          : null,
      if (query.isNotEmpty) 'warning': '按当前分页中的文件名筛选，可继续加载更多',
    };
  }

  Map<String, dynamic> _photoWork(AssetEntity asset) => {
    'id': asset.id,
    'title': asset.title ?? '照片',
    if (asset.createDateTime.millisecondsSinceEpoch > 0)
      'postedAt': asset.createDateTime.toUtc().toIso8601String(),
    if (_downloadOrigin(asset.id) != null) 'origin': _downloadOrigin(asset.id),
    'assets': [
      {
        'id': asset.id,
        'width': asset.width,
        'height': asset.height,
        if (asset.type == AssetType.video && asset.duration > 0)
          'durationMs': asset.duration * 1000,
        'mimeType':
            asset.mimeType ??
            (asset.type == AssetType.image
                ? imageMime(asset.title ?? '')
                : sourceHostFileMime(asset.title ?? '')),
        if (sourceHostPlayableMimeTypes.contains(
          asset.mimeType ?? sourceHostFileMime(asset.title ?? ''),
        ))
          'variants': [
            {
              'id': 'original',
              'mimeType':
                  asset.mimeType ?? sourceHostFileMime(asset.title ?? ''),
              'purposes': ['playback', 'download'],
            },
          ],
        if (asset.type == AssetType.video)
          'thumbnailResource': {
            'kind': 'photo',
            'locator': asset.id,
            'mimeType': 'image/jpeg',
            'quality': 'thumbnail',
          },
        'previewUrl': 'photo:${asset.id}',
        'originalUrl': 'photo:${asset.id}',
      },
    ],
  };

  Map<String, dynamic>? _downloadOrigin(String photoId) {
    final binding = store.database?.readLocalMediaByStoreId(photoId);
    if (binding != null) {
      return {
        'instanceId': binding.workRef.instanceId,
        'id': binding.workRef.id,
        'assetId': binding.assetId,
        'mediaKind': binding.mediaKind,
        'localUri': binding.localUri,
        'displayName': binding.displayName,
      };
    }
    final raw = store.preferences.getString('wowgallery_source_downloads_v2');
    if (raw == null) {
      return null;
    }
    if (_originSnapshot != raw) {
      _origins = downloadOrigins(jsonMaps(jsonDecode(raw)));
      _originSnapshot = raw;
    }
    return _origins[photoId];
  }

  Future<dav.Client> _davClient(SourceInstance instance) async {
    final base = Uri.tryParse('${instance.config['baseUrl'] ?? ''}');
    if (base == null ||
        !['http', 'https'].contains(base.scheme) ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const PluginExecutionException(
        '请配置有效的 WebDAV 地址',
        code: 'configuration',
      );
    }
    final client = dav.newClient(
      base.toString(),
      user: await store.secrets.read(instance.id, 'username') ?? '',
      password: await store.secrets.read(instance.id, 'password') ?? '',
    );
    if ('${instance.config['authType']}'.toLowerCase() != 'digest') {
      client.auth = dav.BasicAuth(user: client.auth.user, pwd: client.auth.pwd);
    }
    client.c.options.followRedirects = false;
    client.setConnectTimeout(8000);
    client.setReceiveTimeout(20000);
    return client;
  }

  Future<Map<String, dynamic>> _webdav(
    SourceInstance instance,
    Map<String, dynamic> args,
    CancelToken cancel,
  ) async {
    final decodedPath = guardedRelativePath(
      '${args['path'] ?? instance.config['rootPath'] ?? '/'}',
      '${instance.config['rootPath'] ?? '/'}',
    );
    final path = guardedWebDavPath(
      decodedPath,
      '${instance.config['rootPath'] ?? '/'}',
    );
    final client = await _davClient(instance);
    final files = await client.readDir(path, cancel);
    final query = '${args['query'] ?? ''}'.toLowerCase();
    return directoryFilePage(
      files.map((file) {
        final name = file.name ?? '';
        return DirectoryFileEntry(
          id: guardedDirectoryChild(decodedPath, name),
          name: name,
          directory: file.isDir == true,
        );
      }),
      query,
      args['cursor'],
      sort: '${args['sort'] ?? 'name'}',
    );
  }

  Future<Smb2Pool> _pool(SourceInstance instance) async {
    final host = '${instance.config['host'] ?? ''}';
    final share = '${instance.config['share'] ?? ''}';
    if (host.isEmpty ||
        share.isEmpty ||
        share.contains('/') ||
        share.contains('\\') ||
        host.contains('/') ||
        host.contains('\\')) {
      throw const PluginExecutionException(
        '请配置 SMB 主机和共享名称',
        code: 'configuration',
      );
    }
    return Smb2Pool.connect(
      host: host,
      share: share,
      user: await store.secrets.read(instance.id, 'username'),
      password: await store.secrets.read(instance.id, 'password'),
      domain: '${instance.config['domain'] ?? ''}',
      workers: 1,
      timeoutSeconds: 15,
      signing: instance.config['signing'] != false,
      seal: instance.config['seal'] == true,
    );
  }

  Future<Object?> _steamWorkshop(
    SourceInstance instance,
    Map<String, dynamic> arguments,
    CancelToken cancel,
  ) async {
    if (!Platform.isAndroid) {
      throw const PluginExecutionException(
        'Steam 创意工坊原生通道当前仅支持 Android',
        code: 'unsupported',
      );
    }
    final action = '${arguments['action'] ?? ''}';
    const allowedActions = {
      'authBeginQr',
      'authBeginPassword',
      'authGuardCode',
      'authPoll',
      'authRestore',
      'authStatus',
      'authSignOut',
      'query',
      'details',
      'cancelQuery',
      'download',
      'downloadStatus',
      'downloadCancel',
      'localStatus',
      'listLocal',
      'deleteLocal',
    };
    if (!allowedActions.contains(action)) {
      throw const PluginExecutionException('不支持的 Steam 工坊操作', code: 'query');
    }
    final payload = Map<String, dynamic>.from(arguments);
    final itemId = payload['id'];
    if (itemId != null && !RegExp(r'^[1-9][0-9]{0,19}$').hasMatch('$itemId')) {
      throw const PluginExecutionException('工坊 ID 无效', code: 'query');
    }
    final username = await store.secrets.read(instance.id, 'username');
    final refreshToken = await store.secrets.read(instance.id, 'refreshToken');
    final hasCredentials =
        username != null &&
        username.isNotEmpty &&
        refreshToken != null &&
        refreshToken.isNotEmpty;
    final credentialRevision = hasCredentials
        ? sha256.convert(utf8.encode('$username\u0000$refreshToken')).toString()
        : 'anon';
    if (action != 'authBeginPassword') {
      payload.remove('username');
      payload.remove('refreshToken');
    }
    payload['instanceId'] = instance.id;
    payload['credentialRevision'] = credentialRevision;
    if (hasCredentials &&
        const {
          'authRestore',
          'authStatus',
          'query',
          'details',
          'download',
        }.contains(action)) {
      payload['username'] = username;
      payload['refreshToken'] = refreshToken;
    }
    final result = await sourcePlatformChannel.invokeMethod<Object?>(
      'steamWorkshop',
      payload,
    );
    if (cancel.isCancelled) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    return result;
  }

  Future<Map<String, dynamic>> _smb(
    SourceInstance instance,
    Map<String, dynamic> args,
    CancelToken cancel,
  ) async {
    final path = guardedRelativePath(
      '${args['path'] ?? instance.config['rootPath'] ?? '/'}',
      '${instance.config['rootPath'] ?? '/'}',
    );
    final pool = await _pool(instance);
    try {
      if (cancel.isCancelled) {
        throw const PluginExecutionException('请求已取消', code: 'cancelled');
      }
      final entries = await pool.listDirectory(path.substring(1));
      return directoryFilePage(
        entries
            .where((entry) => !['.', '..'].contains(entry.name))
            .map(
              (entry) => DirectoryFileEntry(
                id: '${path == '/' ? '' : path}/${entry.name}',
                name: entry.name,
                directory: entry.isDirectory,
              ),
            ),
        '${args['query'] ?? ''}'.toLowerCase(),
        args['cursor'],
        sort: '${args['sort'] ?? 'name'}',
      );
    } finally {
      await pool.disconnect();
    }
  }

  Future<File> readMedia(
    SourceInstance instance,
    MediaResource resource,
    CancelToken cancel, {
    void Function(int, int)? onProgress,
  }) async {
    final explicit = mediaCache;
    final storage = explicit == null
        ? await defaultMediaStorage()
        : (temporary: explicit.temporary, cache: () async => explicit);
    final temporary = storage.temporary;
    final destination = File(
      '${temporary.path}/source-${DateTime.now().microsecondsSinceEpoch}',
    );
    final cache = await storage.cache();
    cache.register(
      destination,
      CacheCategory.browsing,
      instanceId: instance.id,
    );
    final lease = cache.retain(destination);
    var exceeded = false;
    final readCancel = CancelToken();
    unawaited(cancel.whenCancel.then((_) => readCancel.cancel()));
    void progress(int received, int total) {
      if (received > 160 * 1024 * 1024 || total > 160 * 1024 * 1024) {
        exceeded = true;
        readCancel.cancel();
      }
      onProgress?.call(received, total);
    }

    try {
      switch (resource.kind) {
        case 'photo':
          final entity = await AssetEntity.fromId(resource.locator);
          if (entity == null ||
              !{AssetType.image, AssetType.video}.contains(entity.type)) {
            throw const PluginExecutionException('照片授权已失效', code: 'permission');
          }
          if (resource.quality == 'thumbnail') {
            final bytes = await entity.thumbnailDataWithSize(
              const ThumbnailSize(600, 600),
              format: ThumbnailFormat.jpeg,
            );
            if (bytes == null) {
              throw const PluginExecutionException('缩略图读取失败', code: 'media');
            }
            await destination.writeAsBytes(bytes);
            return destination;
          }
          final file = await originalMediaFile(entity);
          if (file == null) {
            throw const PluginExecutionException('无法读取照片', code: 'media');
          }
          if (await file.length() > 160 * 1024 * 1024) {
            throw const PluginExecutionException('图片超过读取限制', code: 'media');
          }
          return await file.copy(destination.path);
        case 'document':
          final method = resource.quality == 'thumbnail'
              ? 'documentThumbnail'
              : 'cacheDocument';
          final path = await sourcePlatformChannel
              .invokeMethod<String>(method, {
                'root': instance.config['directoryUri'],
                'uri': resource.locator,
                'cachePath': destination.path,
              });
          if (path == null) {
            throw const PluginExecutionException(
              '无法读取授权文件',
              code: 'permission',
            );
          }
          return File(path);
        case 'webdav':
          final path = guardedWebDavPath(
            resource.locator,
            '${instance.config['rootPath'] ?? '/'}',
          );
          final client = await _davClient(instance);
          await client.read2File(
            path,
            destination.path,
            onProgress: progress,
            cancelToken: readCancel,
          );
          return destination;
        case 'smb':
          final path = guardedRelativePath(
            resource.locator,
            '${instance.config['rootPath'] ?? '/'}',
          );
          final pool = await _pool(instance);
          try {
            await pool.downloadToFile(
              path.substring(1),
              destination,
              isCanceled: () => cancel.isCancelled || exceeded,
              onProgress: progress,
            );
            if (exceeded) {
              throw const PluginExecutionException('媒体超过读取限制', code: 'media');
            }
            return destination;
          } finally {
            await pool.disconnect();
          }
        default:
          throw const PluginExecutionException('未知文件资源类型', code: 'media');
      }
    } catch (error) {
      if (await destination.exists()) {
        await destination.delete();
      }
      await cache.forget(destination);
      if (exceeded) {
        throw const PluginExecutionException('媒体超过读取限制', code: 'media');
      }
      rethrow;
    } finally {
      lease.release();
    }
  }
}
