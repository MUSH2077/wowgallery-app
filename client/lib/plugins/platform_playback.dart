part of 'platform_bridge.dart';

const _videoResourceChannel = MethodChannel(
  'io.wowgallery.wowgallery/video_resource',
);
int _nativeVideoSequence = 0;

extension PlatformPlayback on PlatformSourceBridge {
  Future<PlatformPlaybackTransport> openPlaybackTransport(
    SourceInstance instance,
    MediaResource resource, {
    required bool Function() isCurrent,
    PluginCancellation? cancellation,
  }) async {
    if (resource.kind == 'webdav') {
      final path = guardedWebDavPath(
        resource.locator,
        '${instance.config['rootPath'] ?? '/'}',
      );
      final client = await _davClient(instance);
      final uri = Uri.parse(
        '${client.uri.replaceAll(RegExp(r'/+$'), '')}/',
      ).resolve(path.substring(1));
      final http = Dio(BaseOptions(receiveTimeout: const Duration(seconds: 20)))
        ..httpClientAdapter = _DavPlaybackAdapter(
          client,
          uri,
          instance.config['authType'] == 'digest',
          isCurrent,
        );
      return PlatformPlaybackTransport(http, () async {
        client.c.close(force: true);
      });
    }
    if (resource.kind == 'smb') {
      final path = guardedRelativePath(
        resource.locator,
        '${instance.config['rootPath'] ?? '/'}',
      );
      final pool = await _pool(instance);
      try {
        final (handle, size) = await pool.openFileWithSize(path.substring(1));
        final adapter = ByteRangeTransport(
          size: size,
          mimeType: resource.mimeType,
          isCurrent: isCurrent,
          read: (offset, length) =>
              pool.readFromHandle(handle, offset: offset, length: length),
        );
        return PlatformPlaybackTransport(
          Dio()..httpClientAdapter = adapter,
          () async {
            try {
              await pool.closeHandle(handle);
            } finally {
              await pool.disconnect();
            }
          },
        );
      } catch (_) {
        await pool.disconnect();
        rethrow;
      }
    }
    if (!{'photo', 'document'}.contains(resource.kind) || !Platform.isAndroid) {
      throw const PluginExecutionException(
        '此来源尚未提供受控视频传输',
        code: 'unsupported',
      );
    }
    var locator = resource.locator;
    if (resource.kind == 'photo') {
      final entity = await AssetEntity.fromId(locator);
      final uri = await entity?.getMediaUrl();
      if (uri == null) {
        throw const PluginExecutionException('照片授权已失效', code: 'permission');
      }
      locator = uri;
    }
    final args = {
      'sessionId':
          '${DateTime.now().microsecondsSinceEpoch}-${++_nativeVideoSequence}',
      'kind': resource.kind,
      'uri': locator,
      if (resource.kind == 'document') 'root': instance.config['directoryUri'],
    };
    Future<void>? closing;
    Future<void> closeNative() => closing ??= _videoResourceChannel
        .invokeMethod<void>('cancel', {'sessionId': args['sessionId']})
        .timeout(const Duration(seconds: 3));
    final pending = PluginCancellation();
    cancellation?.whenCancelled.then((_) => pending.cancel());
    final watcher = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!isCurrent()) pending.cancel();
    });
    try {
      cancellation?.check();
      if (!isCurrent()) {
        throw const PluginExecutionException(
          '媒体访问权限或账号已变化',
          code: 'auth_changed',
        );
      }
      final info = jsonMap(
        await pending
            .wait(_videoResourceChannel.invokeMethod<Object?>('info', args))
            .timeout(const Duration(seconds: 22)),
      );
      final size = info['size'];
      if (size is! int || size < 0) {
        throw const PluginExecutionException('无法读取授权文件', code: 'permission');
      }
      final adapter = ByteRangeTransport(
        size: size,
        mimeType: resource.mimeType,
        isCurrent: isCurrent,
        read: (offset, length) async {
          final bytes = await _videoResourceChannel
              .invokeMethod<Uint8List>('range', {
                ...args,
                'offset': offset,
                'length': length,
              })
              .timeout(const Duration(seconds: 22));
          if (bytes == null) {
            throw const PluginExecutionException(
              '无法读取授权文件',
              code: 'permission',
            );
          }
          return bytes;
        },
      );
      return PlatformPlaybackTransport(
        Dio()..httpClientAdapter = adapter,
        closeNative,
      );
    } catch (_) {
      await closeNative();
      rethrow;
    } finally {
      watcher.cancel();
    }
  }
}

/// Reuses the configured DAV authentication implementation while keeping
/// redirect decisions and streaming backpressure in the host playback session.
class _DavPlaybackAdapter implements HttpClientAdapter {
  _DavPlaybackAdapter(
    this.client,
    this.uri,
    this.requireDigest,
    this.isCurrent,
  );
  final dav.Client client;
  final Uri uri;
  final bool requireDigest;
  final bool Function() isCurrent;
  bool _closed = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? request,
    Future<void>? cancelFuture,
  ) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (_closed || !isCurrent()) {
        throw const PluginExecutionException(
          '媒体访问权限或账号已变化',
          code: 'auth_changed',
        );
      }
      final authorization = client.auth.authorize(options.method, uri.path);
      final upstream = options.copyWith(
        path: uri.toString(),
        baseUrl: '',
        followRedirects: false,
        headers: {
          ...options.headers,
          if (authorization != null) 'Authorization': authorization,
        },
      );
      final body = await client.c.httpClientAdapter.fetch(
        upstream,
        null,
        cancelFuture,
      );
      if (body.statusCode != 401 || attempt != 0) return body;
      final challenge = Headers.fromMap(body.headers).value('www-authenticate');
      if (challenge?.toLowerCase().contains('digest') == true) {
        await body.stream.listen((_) {}).cancel();
        client.auth = dav.DigestAuth(
          user: client.auth.user,
          pwd: client.auth.pwd,
          dParts: dav.DigestParts(challenge),
        );
      } else if (!requireDigest &&
          challenge?.toLowerCase().contains('basic') == true) {
        await body.stream.listen((_) {}).cancel();
        client.auth = dav.BasicAuth(
          user: client.auth.user,
          pwd: client.auth.pwd,
        );
      } else {
        return body;
      }
    }
    throw const PluginExecutionException('服务器认证失败', code: 'auth');
  }

  @override
  void close({bool force = false}) {
    _closed = true;
  }
}
