import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'playback_session.dart';
import 'plugin_runtime.dart';
import 'video_save_object_probe.dart';
import 'video_save_staging_budget.dart';
import 'video_save_workspace.dart';

typedef VideoSaveTrackEvidence = ({VideoSaveObject object, String sha256});

/// Intermediate host staging only; no complete-file, clear-media or publication
/// proof. Production callers enter through the preparing SourceRegistry.
class VideoSaveTrackStaging {
  static const _timeout = Duration(seconds: 15);
  // checkpoint.json and atomic checkpoint.tmp each have a 64 KiB bound.
  // Native, mux and publication reserve their own independent allocations.
  static const journalOverheadBytes = 128 * 1024;

  /// Preserves strict scope/ETag identity, including default resume refusals.
  static Future<Map<SourceMediaKind, VideoSaveObject>> read({
    required PlaybackSession session,
    required SourceDashMedia media,
    required VideoSaveWorkspace workspace,
    required VideoSaveStagingBudget budget,
    required void Function() checkCurrent,
  }) => _read(
    session: session,
    media: media,
    workspace: workspace,
    budget: budget,
    checkCurrent: checkCurrent,
    revalidate: false,
  );

  /// Host-only fresh preparation with the original private binding/principal.
  /// Every retained byte must match one full authorized candidate response.
  static Future<Map<SourceMediaKind, VideoSaveObject>> readRevalidated({
    required PlaybackSession session,
    required SourceDashMedia media,
    required VideoSaveWorkspace workspace,
    required VideoSaveStagingBudget budget,
    required void Function() checkCurrent,
  }) => _read(
    session: session,
    media: media,
    workspace: workspace,
    budget: budget,
    checkCurrent: checkCurrent,
    revalidate: true,
  );

  /// Proves continuity before publication. A changed resource scope or
  /// validator requires a fresh response whose full digest matches the sealed
  /// staged track. It writes nothing and uses only the fresh scope and validator.
  static Future<bool> matchesForPublication({
    required PlaybackSession session,
    required SourceDashMedia media,
    required Map<SourceMediaKind, VideoSaveTrackEvidence> expected,
    required void Function() checkCurrent,
  }) async {
    final objects = await VideoSaveObjectProbe.read(
      session: session,
      media: media,
      checkCurrent: checkCurrent,
    );
    checkCurrent();
    if (objects.length != expected.length) return false;
    final changedObjects = <SourceMediaKind>[];
    for (final entry in expected.entries) {
      final before = entry.value.object;
      final fresh = objects[entry.key];
      if (fresh == null ||
          before.length != fresh.length ||
          before.initializationSha256 != fresh.initializationSha256 ||
          before.indexSha256 != fresh.indexSha256) {
        return false;
      }
      if (before.validatorScopeSha256 != fresh.validatorScopeSha256 ||
          before.etag != fresh.etag) {
        if (before.validatorScopeSha256 == null) return false;
        changedObjects.add(entry.key);
      }
    }
    if (changedObjects.isEmpty) return true;
    final http = _openClient(session);
    try {
      for (final kind in changedObjects) {
        final object = objects[kind]!;
        final track = kind == SourceMediaKind.video
            ? media.video
            : media.audio!;
        final response = await _openWholeTrack(
          http,
          session,
          kind,
          object,
          checkCurrent,
        );
        final digest = await sha256
            .bind(_body(response, track, object, checkCurrent))
            .single;
        checkCurrent();
        if (digest.toString() != expected[kind]!.sha256) return false;
      }
      return true;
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
      http.close(force: true);
    }
  }

  static HttpClient _openClient(PlaybackSession session) {
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = _timeout
      ..findProxy = (_) => 'DIRECT';
    unawaited(session.closed.then((_) => client.close(force: true)));
    return client;
  }

  static Future<Map<SourceMediaKind, VideoSaveObject>> _read({
    required PlaybackSession session,
    required SourceDashMedia media,
    required VideoSaveWorkspace workspace,
    required VideoSaveStagingBudget budget,
    required void Function() checkCurrent,
    required bool revalidate,
  }) async {
    final http = _openClient(session);
    VideoSaveStagingReservation? reservation;
    late final Map<SourceMediaKind, VideoSaveObject> completed;
    final transfers = <SourceMediaKind, VideoSaveTrackTransfer>{};
    try {
      checkCurrent();
      final objects = await VideoSaveObjectProbe.read(
        session: session,
        media: media,
        checkCurrent: checkCurrent,
      );
      checkCurrent();
      var needed = journalOverheadBytes;
      for (final entry in objects.entries) {
        checkCurrent();
        final transfer = revalidate
            ? await workspace.prepareTrackCandidate(
                entry.key,
                entry.value,
                checkCurrent: checkCurrent,
              )
            : await workspace.prepareTrackTransfer(
                entry.key,
                entry.value,
                checkCurrent: checkCurrent,
              );
        transfers[entry.key] = transfer;
        checkCurrent();
        if (transfer.remainingBytes > 9007199254740991 - needed) {
          throw const PluginExecutionException('视频暂存大小超出支持范围', code: 'limit');
        }
        needed += transfer.remainingBytes;
      }
      // Retained files already count in budget._used. After owned truncation,
      // reserve only new tail and explicit journal/temp overhead.
      final lease = reservation = await budget.reserve(
        needed,
        checkCurrent: checkCurrent,
        stagingDirectory: workspace.directory,
      );
      checkCurrent();
      final tracks = {
        SourceMediaKind.video: media.video,
        if (media.audio != null) SourceMediaKind.audio: media.audio!,
      };
      for (final entry in tracks.entries) {
        final object = objects[entry.key]!;
        final response = await _openWholeTrack(
          http,
          session,
          entry.key,
          object,
          checkCurrent,
        );
        try {
          await transfers[entry.key]!.consume(
            _body(response, entry.value, object, checkCurrent),
            write: lease.write,
          );
        } on VideoSaveWorkspaceException catch (error) {
          checkCurrent();
          if (error.code == 'object_changed') {
            throw const PluginExecutionException(
              '视频断点与当前文件不符',
              code: 'object_changed',
            );
          }
          if (error.code == 'response_length') {
            throw const PluginExecutionException('视频文件响应不完整', code: 'protocol');
          }
          rethrow;
        }
        checkCurrent();
      }
      checkCurrent();
      completed = objects;
    } on SocketException {
      checkCurrent();
      throw const PluginExecutionException('视频暂存连接失败', code: 'network');
    } on HttpException {
      checkCurrent();
      throw const PluginExecutionException('视频暂存读取中断', code: 'network');
    } on TimeoutException {
      checkCurrent();
      throw const PluginExecutionException('视频暂存读取超时', code: 'network');
    } on FileSystemException {
      checkCurrent();
      throw const PluginExecutionException('视频暂存写入失败', code: 'storage');
    } finally {
      http.close(force: true);
      try {
        for (final transfer in transfers.values) {
          await transfer.close();
        }
      } on FileSystemException {
        checkCurrent();
        throw const PluginExecutionException('视频断点文件关闭失败', code: 'storage');
      } finally {
        await reservation?.release();
      }
    }
    // Reservation/producer cleanup is asynchronous as well. No result from an
    // obsolete source generation may become successful during that boundary.
    checkCurrent();
    return completed;
  }

  static Future<HttpClientResponse> _openWholeTrack(
    HttpClient http,
    PlaybackSession session,
    SourceMediaKind kind,
    VideoSaveObject object,
    void Function() checkCurrent,
  ) async {
    checkCurrent();
    final request = await http
        .getUrl(session.uri.resolve(kind.name))
        .timeout(_timeout);
    checkCurrent();
    request.followRedirects = false;
    request.headers.set(
      HttpHeaders.rangeHeader,
      'bytes=0-${object.length - 1}',
    );
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (object.resumable) {
      request.headers.set(HttpHeaders.ifRangeHeader, object.etag!);
      request.headers.set(
        PlaybackSession.inspectionScopeHeader,
        object.validatorScopeSha256!,
      );
    }
    final response = await request.close().timeout(_timeout);
    checkCurrent();
    if (response.statusCode != HttpStatus.partialContent ||
        response.contentLength != object.length ||
        response.headers.value(HttpHeaders.contentRangeHeader) !=
            'bytes 0-${object.length - 1}/${object.length}' ||
        response.headers.value(PlaybackSession.inspectionScopeHeader) !=
            object.validatorScopeSha256 ||
        response.headers.value(HttpHeaders.etagHeader) != object.etag) {
      throw const PluginExecutionException('视频文件对象已变化或响应不完整', code: 'protocol');
    }
    return response;
  }

  static Stream<List<int>> _body(
    HttpClientResponse response,
    SourceDashTrack track,
    VideoSaveObject object,
    void Function() checkCurrent,
  ) async* {
    checkCurrent();
    final initial = track.initializationRange
        .split('-')
        .map(int.parse)
        .toList();
    final index = track.indexRange.split('-').map(int.parse).toList();
    final metadataBytes = index.last + 1;
    if (metadataBytes > VideoSaveObjectProbe.maxMetadataBytes) {
      throw const PluginExecutionException('视频索引超出检查范围', code: 'limit');
    }
    final prefix = BytesBuilder();
    var observed = 0;
    var prefixChecked = false;
    await for (final chunk in response.timeout(_timeout)) {
      checkCurrent();
      if (chunk.length > object.length - observed) {
        throw const PluginExecutionException('视频文件响应过长', code: 'protocol');
      }
      observed += chunk.length;
      var start = 0;
      if (!prefixChecked) {
        final take = metadataBytes - prefix.length < chunk.length
            ? metadataBytes - prefix.length
            : chunk.length;
        prefix.add(chunk.sublist(0, take));
        start = take;
        if (prefix.length == metadataBytes) {
          final bytes = prefix.takeBytes();
          if (sha256
                      .convert(
                        Uint8List.sublistView(
                          bytes,
                          initial.first,
                          initial.last + 1,
                        ),
                      )
                      .toString() !=
                  object.initializationSha256 ||
              sha256
                      .convert(
                        Uint8List.sublistView(
                          bytes,
                          index.first,
                          index.last + 1,
                        ),
                      )
                      .toString() !=
                  object.indexSha256) {
            throw const PluginExecutionException(
              '视频文件索引已变化',
              code: 'object_changed',
            );
          }
          prefixChecked = true;
          checkCurrent();
          yield bytes;
          checkCurrent();
        }
      }
      if (prefixChecked && start < chunk.length) {
        checkCurrent();
        yield chunk.sublist(start);
        checkCurrent();
      }
    }
    checkCurrent();
    if (!prefixChecked || observed != object.length) {
      throw const PluginExecutionException('视频文件响应不完整', code: 'protocol');
    }
  }
}
