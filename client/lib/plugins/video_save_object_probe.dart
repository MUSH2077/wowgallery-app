import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'playback_session.dart';
import 'plugin_runtime.dart';
import 'video_save_workspace.dart';

/// Bounded metadata from an already authorized local inspection session.
/// Neither these fingerprints nor the session establish whole-file clear media.
class VideoSaveObjectProbe {
  // A parser allocation limit, separate from the eventual video staging budget.
  static const maxMetadataBytes = 2 * 1024 * 1024;
  static const _timeout = Duration(seconds: 15);

  static Future<Map<SourceMediaKind, VideoSaveObject>> read({
    required PlaybackSession session,
    required SourceDashMedia media,
    required void Function() checkCurrent,
  }) async {
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = _timeout
      ..findProxy = (_) => 'DIRECT';
    unawaited(session.closed.then((_) => client.close(force: true)));
    try {
      final objects = <SourceMediaKind, VideoSaveObject>{};
      for (final entry in {
        SourceMediaKind.video: media.video,
        if (media.audio != null) SourceMediaKind.audio: media.audio!,
      }.entries) {
        checkCurrent();
        final track = entry.value;
        final initial = track.initializationRange
            .split('-')
            .map(int.parse)
            .toList();
        final index = track.indexRange.split('-').map(int.parse).toList();
        // Read the prefix in one response so weak/absent validators cannot
        // accidentally join initialization and index from different objects.
        final end = index.last;
        if (end >= maxMetadataBytes) {
          throw const PluginExecutionException('视频索引超出检查范围', code: 'limit');
        }
        final request = await client
            .getUrl(session.uri.resolve(entry.key.name))
            .timeout(_timeout);
        checkCurrent();
        request.followRedirects = false;
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-$end');
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        final response = await request.close().timeout(_timeout);
        checkCurrent();
        final range = RegExp(r'^bytes 0-([0-9]{1,16})/([0-9]{1,16})$')
            .firstMatch(
              response.headers.value(HttpHeaders.contentRangeHeader) ?? '',
            );
        final total = range == null ? null : int.tryParse(range[2]!);
        final scope = response.headers.value(
          PlaybackSession.inspectionScopeHeader,
        );
        if (response.statusCode != HttpStatus.partialContent ||
            range == null ||
            int.tryParse(range[1]!) != end ||
            total == null ||
            total <= end ||
            total > 9007199254740991 ||
            response.contentLength != end + 1 ||
            scope == null ||
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(scope)) {
          throw const PluginExecutionException('视频文件信息不完整', code: 'protocol');
        }
        final bytes = BytesBuilder();
        await for (final chunk in response.timeout(_timeout)) {
          checkCurrent();
          if (bytes.length + chunk.length > end + 1) {
            throw const PluginExecutionException('视频索引响应过长', code: 'protocol');
          }
          bytes.add(chunk);
        }
        checkCurrent();
        if (bytes.length != end + 1) {
          throw const PluginExecutionException('视频索引响应不完整', code: 'protocol');
        }
        final prefix = bytes.takeBytes();
        objects[entry.key] = VideoSaveObject(
          length: total,
          initializationSha256: sha256
              .convert(
                Uint8List.sublistView(prefix, initial.first, initial.last + 1),
              )
              .toString(),
          indexSha256: sha256
              .convert(
                Uint8List.sublistView(prefix, index.first, index.last + 1),
              )
              .toString(),
          etag: response.headers.value(HttpHeaders.etagHeader),
          validatorScopeSha256: scope,
        );
      }
      checkCurrent();
      return Map.unmodifiable(objects);
    } on SocketException {
      checkCurrent();
      throw const PluginExecutionException('视频文件检查连接失败', code: 'network');
    } on HttpException {
      checkCurrent();
      throw const PluginExecutionException('视频文件检查响应中断', code: 'network');
    } on TimeoutException {
      checkCurrent();
      throw const PluginExecutionException('视频文件检查超时', code: 'network');
    } finally {
      client.close(force: true);
    }
  }
}
