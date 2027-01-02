import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:crypto/crypto.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'plugin_runtime.dart';
import 'video_playback_trace.dart';

/// A short-lived, read-only player handle. Only SourceRegistry may supply
/// upstream resources in production; scripts never receive this handle.
abstract interface class VideoTransportHandle {
  Uri get uri;
  bool get isClosed;
  bool? get seekable;
  String? get errorMessage;
  Future<void> close();
}

/// Optional bounded preview mode; playback reuses the same authorized stream.
abstract interface class PreviewBufferTransport {
  void setPreloading(bool value);
}

abstract interface class VideoSurfaceTransport {
  bool get useHdrSurface;
  bool get hasKnownHdr;
}

/// Re-resolve through the registry, never by following an ungranted Location.
typedef DashRecovery = Future<PlaybackSession> Function();
typedef DashRedirectResolver =
    Future<PlaybackSession> Function({required bool audio});

class PlaybackSession
    implements
        VideoTransportHandle,
        PreviewBufferTransport,
        VideoSurfaceTransport {
  static const inspectionScopeHeader = 'x-wowgallery-object-scope';
  static final _inspectionEtag = RegExp(r'^(?:W/)?"[\x21\x23-\x7e]{1,510}"$');
  PlaybackSession._(
    this._server,
    this._token,
    this._http,
    this._resource,
    this.mimeType,
    this._headers,
    this._authorize,
    this._isCurrent,
    this._checkUri, {
    this.automaticMp4Height,
  });

  /// Set only for a negotiated fallback. Normal MP4 sessions keep their own label.
  final int? automaticMp4Height;

  static Future<PlaybackSession> open({
    required Dio http,
    required Uri resourceUri,
    required String mimeType,
    required Map<String, String> headers,
    required Future<void> Function() authorize,
    required bool Function() isCurrent,
    required void Function(Uri) checkUri,
    Future<void> Function()? onClose,
    void Function()? onFailure,
    int? automaticMp4Height,
  }) async {
    if (!sourceHostPlayableMimeTypes.contains(mimeType)) {
      throw const PluginExecutionException('此视频格式暂不支持播放', code: 'unsupported');
    }
    await authorize();
    checkUri(resourceUri);
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(32, (_) => random.nextInt(256)),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final session = PlaybackSession._(
      server,
      token,
      http,
      resourceUri,
      mimeType,
      Map.unmodifiable(headers),
      authorize,
      isCurrent,
      checkUri,
      automaticMp4Height: automaticMp4Height,
    );
    session._onClose = onClose;
    session._onFailure = onFailure;
    server.listen(session._serve);
    return session;
  }

  /// A generated manifest and its tracks share one token, budget and lifetime.
  /// The player never receives an upstream URL, request header or plugin data.
  static Future<PlaybackSession> openDash({
    required Dio http,
    required SourceDashMedia media,
    required Future<void> Function() authorize,
    required bool Function() isCurrent,
    required void Function(Uri) checkUri,
    void Function()? onFailure,
    DashRedirectResolver? recoverRedirects,
  }) => _openDash(
    http: http,
    media: media,
    authorize: authorize,
    isCurrent: isCurrent,
    checkUri: checkUri,
    onFailure: onFailure,
    recoverRedirects: recoverRedirects,
  );

  static Future<PlaybackSession> _openDash({
    required Dio http,
    required SourceDashMedia media,
    required Future<void> Function() authorize,
    required bool Function() isCurrent,
    required void Function(Uri) checkUri,
    void Function()? onFailure,
    DashRedirectResolver? recoverRedirects,
    bool inspection = false,
  }) async {
    await authorize();
    if (!isCurrent()) {
      throw const PluginExecutionException(
        '媒体访问已撤销，请重新打开',
        code: 'auth_changed',
      );
    }
    for (final track in [media.video, if (media.audio != null) media.audio!]) {
      for (final resource in [track.resource, ...track.backupResources]) {
        checkUri(Uri.parse(resource.locator));
      }
    }
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(32, (_) => random.nextInt(256)),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final session = PlaybackSession._(
      server,
      token,
      http,
      Uri.parse(media.video.resource.locator),
      'application/dash+xml',
      const {},
      authorize,
      isCurrent,
      checkUri,
    );
    session._dashMedia = media;
    session._recoverRedirects = recoverRedirects;
    session._inspection = inspection;
    session._onFailure = onFailure;
    server.listen(session._serve);
    return session;
  }

  /// Host inspection uses the same guarded streaming transport as playback.
  static Future<PlaybackSession> openDashInspection({
    required Dio http,
    required SourceDashMedia media,
    required Future<void> Function() authorize,
    required bool Function() isCurrent,
    required void Function(Uri) checkUri,
  }) => _openDash(
    http: http,
    media: media,
    authorize: authorize,
    isCurrent: isCurrent,
    checkUri: checkUri,
    inspection: true,
  );

  final HttpServer _server;
  final String _token, mimeType;
  final Dio _http;
  final Uri _resource;
  final Map<String, String> _headers;
  final Future<void> Function() _authorize;
  final bool Function() _isCurrent;
  final void Function(Uri) _checkUri;
  SourceDashMedia? _dashMedia;
  bool _inspection = false;
  final Map<SourceDashTrack, int> _dashPreferred = {};
  // Unknown range uses the conservative surface route, without an HDR claim.
  @override
  bool get useHdrSurface =>
      _dashMedia != null && _dashMedia!.video.hdrType != 'sdr';

  @override
  bool get hasKnownHdr {
    final range = _dashMedia?.video.hdrType;
    return range != null && range != 'sdr';
  }

  final Set<CancelToken> _requests = {};
  final Set<Socket> _sockets = {};
  bool _closed = false;
  final _closedSignal = Completer<void>();
  Future<void> get closed => _closedSignal.future;
  Future<void> Function()? _onClose;
  void Function()? _onFailure;
  DashRedirectResolver? _recoverRedirects;
  final _redirectsExhausted = Completer<String>();

  /// Only the initializing player races this signal. Once initialized, a
  /// later range request cannot switch the container of a playing session.
  Future<DashRecovery>? get blockedDashStartup {
    if (_dashMedia == null || _inspection) return null;
    return _redirectsExhausted.future.then((role) {
      final resolve = _recoverRedirects;
      // Even the last attempt must interrupt decoder initialization. Otherwise
      // a denied audio track looks like a decoder failure and lowers video quality.
      if (resolve == null) {
        throw PluginExecutionException(
          role == 'audio' ? '音轨地址不可用，请重试' : '视频地址不可用，请重试',
          code: 'permission',
        );
      }
      return () => resolve(audio: role == 'audio');
    });
  }

  String? errorCode;
  @override
  String? errorMessage;
  int transferredBytes = 0;
  final _trace = VideoPlaybackTrace('stream');

  /// Anonymous opt-in QA identity; never derived from the resource or account.
  int? get diagnosticId => _trace.id;
  int _upstreamRequests = 0;
  int _playerRequests = 0;
  int _profileManifestRequests = 0;
  @override
  bool? seekable;
  @override
  Uri get uri => Uri.parse(
    'http://127.0.0.1:${_server.port}/$_token${_dashMedia == null ? '' : '/manifest.mpd'}',
  );

  /// Authorized local proxy URI for the raw DASH video track (used by libmpv
  /// directly to avoid brittle synthetic MPD demuxing).
  Uri? get dashVideoUri => _dashMedia == null
      ? null
      : Uri.parse('http://127.0.0.1:${_server.port}/$_token/video');

  /// Authorized local proxy URI for the raw DASH audio track, if present.
  Uri? get dashAudioUri => _dashMedia?.audio == null
      ? null
      : Uri.parse('http://127.0.0.1:${_server.port}/$_token/audio');

  @override
  bool get isClosed => _closed;

  static const previewByteLimit = 16 * 1024 * 1024;
  int? _previewLimit;
  Completer<void>? _previewGate;
  @override
  void setPreloading(bool value) {
    _previewLimit = value ? transferredBytes + previewByteLimit : null;
    _wakePreview();
  }

  void _wakePreview() {
    _previewGate?.complete();
    _previewGate = null;
  }

  Stream<List<int>> _forward(
    StreamIterator<List<int>> iterator,
    CancelToken cancel,
    Future<bool> first,
    String track,
    int requestId,
    int upstreamRequest,
  ) async* {
    var next = first;
    var firstChunk = true;
    try {
      while (await next) {
        final chunk = iterator.current;
        if (VideoPlaybackTrace.enabled && firstChunk) {
          firstChunk = false;
          _trace.mark(
            'first_bytes',
            request: requestId,
            count: upstreamRequest,
            kind: track,
          );
        }
        var offset = 0;
        while (offset < chunk.length) {
          _checkCurrent();
          if (cancel.isCancelled) throw cancel.cancelError!;
          final limit = _previewLimit;
          if (limit != null && transferredBytes >= limit) {
            final gate = _previewGate ??= Completer<void>();
            await Future.any([gate.future, cancel.whenCancel.then((_) {})]);
            continue;
          }
          final length = limit != null
              ? min(chunk.length - offset, limit - transferredBytes)
              : chunk.length - offset;
          transferredBytes += length;
          yield offset == 0 && length == chunk.length
              ? chunk
              : chunk.sublist(offset, offset + length);
          offset += length;
        }
        next = iterator.moveNext();
      }
    } finally {
      // HttpClientRequest.abort does not close an already received response.
      // Cancel the actual body even if it is stalled before its next chunk.
      await iterator.cancel();
    }
  }

  void _checkCurrent() {
    if (_closed || !_isCurrent()) {
      throw const PluginExecutionException(
        '媒体访问已撤销，请重新打开',
        code: 'auth_changed',
      );
    }
  }

  String _manifest(SourceDashMedia media) {
    final millis = media.duration.inMilliseconds;
    final remainder = millis % 1000;
    final duration =
        'PT${millis ~/ 1000}${remainder == 0 ? '' : '.${remainder.toString().padLeft(3, '0')}'}S';
    final xml = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>')
      ..write('<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" ')
      ..write('profiles="urn:mpeg:dash:profile:isoff-on-demand:2011" ')
      ..write('minBufferTime="PT1S" mediaPresentationDuration="$duration">')
      ..write('<Period duration="$duration">');
    void addTrack(String role, SourceDashTrack track) {
      xml.write('<AdaptationSet contentType="$role" segmentAlignment="true">');
      xml.write(
        '<Representation id="${track.id}" bandwidth="${track.bandwidth}" ',
      );
      xml.write(
        'mimeType="${track.resource.mimeType}" codecs="${track.codecs}"',
      );
      if (track.width != null) xml.write(' width="${track.width}"');
      if (track.height != null) xml.write(' height="${track.height}"');
      if (track.frameRate != null) xml.write(' frameRate="${track.frameRate}"');
      if (track.sampleRate != null) {
        xml.write(' audioSamplingRate="${track.sampleRate}"');
      }
      xml.write('>');
      if (role == 'audio' && track.channels != null) {
        xml.write(
          '<AudioChannelConfiguration schemeIdUri="urn:mpeg:dash:23003:3:audio_channel_configuration:2011" value="${track.channels}"/>',
        );
      }
      xml.write(
        '<BaseURL>http://127.0.0.1:${_server.port}/$_token/$role</BaseURL>',
      );
      xml.write(
        '<SegmentBase indexRange="${track.indexRange}" indexRangeExact="true">',
      );
      xml.write('<Initialization range="${track.initializationRange}"/>');
      xml.write('</SegmentBase></Representation></AdaptationSet>');
    }

    addTrack('video', media.video);
    if (media.audio != null) addTrack('audio', media.audio!);
    return (xml..write('</Period></MPD>')).toString();
  }

  Future<void> _serve(HttpRequest request) async {
    final output = request.response;
    // Do not interpret query strings, paths, or request headers as resources.
    final media = _dashMedia;
    final path = request.uri.path;
    final manifest = media != null && path == '/$_token/manifest.mpd';
    final track = media == null
        ? null
        : switch (path) {
            final p when p == '/$_token/video' => media.video,
            final p when p == '/$_token/audio' => media.audio,
            _ => null,
          };
    if (_closed ||
        request.uri.hasQuery ||
        (media == null ? path != '/$_token' : !manifest && track == null)) {
      output.statusCode = 404;
      await output.close();
      return;
    }
    if (!const {'GET', 'HEAD'}.contains(request.method)) {
      output.statusCode = 405;
      await output.close();
      return;
    }
    if (manifest) {
      final requestId = VideoPlaybackTrace.enabled
          ? --_profileManifestRequests
          : null;
      _trace.mark('local_arrived', request: requestId, kind: 'mpd');
      try {
        _checkCurrent();
        _trace.mark('authorize_begin', request: requestId, kind: 'mpd');
        await _authorize();
        _checkCurrent();
        _trace.mark('authorize_ready', request: requestId, kind: 'mpd');
        final bytes = utf8.encode(_manifest(media));
        output.headers
          ..set('content-type', 'application/dash+xml')
          ..set('cache-control', 'no-store');
        output.contentLength = bytes.length;
        if (request.method == 'GET') output.add(bytes);
      } catch (_) {
        output.statusCode = 403;
      }
      await output.close();
      _trace.mark(
        'manifest_closed',
        request: requestId,
        status: output.statusCode,
      );
      return;
    }
    final trackResources = track == null
        ? const <MediaResource>[]
        : [track.resource, ...track.backupResources];
    final preferred = track == null ? 0 : _dashPreferred[track] ?? 0;
    var resourceIndex = preferred;
    final selectedResource = track == null ? null : trackResources[preferred];
    final resource = selectedResource == null
        ? _resource
        : Uri.parse(selectedResource.locator);
    final headersForTrack = selectedResource?.headers ?? _headers;
    final mimeType = track?.resource.mimeType ?? this.mimeType;
    final ranges = request.headers['range'];
    if (ranges != null && ranges.length != 1) {
      output.statusCode = 416;
      await output.close();
      return;
    }
    final range = ranges?.single;
    if (range != null && !_validRange(range)) {
      output.statusCode = 416;
      await output.close();
      return;
    }
    final validators = request.headers['if-range'];
    final scopes = request.headers[inspectionScopeHeader];
    final validator = validators?.length == 1 ? validators!.single : null;
    final expectedScope = scopes?.length == 1 ? scopes!.single : null;
    if (_inspection &&
        ((validators == null) != (scopes == null) ||
            validators != null &&
                (validator == null ||
                    range == null ||
                    !_inspectionEtag.hasMatch(validator) ||
                    validator.startsWith('W/')) ||
            scopes != null &&
                (expectedScope == null ||
                    !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedScope)))) {
      output.statusCode = 400;
      await output.close();
      return;
    }
    if (_requests.length >= 12) {
      output.statusCode = 429;
      await output.close();
      return;
    }
    final cancel = CancelToken();
    final requestId = ++_playerRequests;
    final role = track == null
        ? 'progressive'
        : identical(track, media!.video)
        ? 'video'
        : 'audio';
    _trace.mark(
      'local_arrived',
      request: requestId,
      kind: role,
      stage: request.method == 'GET' && range != null ? 'range' : 'other',
    );
    var stage = 'authorization';
    var finishing = false;
    var outcome = 'cancelled';
    _requests.add(cancel);
    _PlaybackOutput? player;
    StreamIterator<List<int>>? bodyIterator;
    Socket? socket;
    try {
      // HttpResponse.done does not observe a peer closing while upstream
      // headers are pending. Keep Dart's HTTP parser, then own this one response
      // socket so a seek/close cancels upstream immediately, even before headers.
      socket = await output.detachSocket(writeHeaders: false);
      _sockets.add(socket);
      socket.listen(
        (_) {
          cancel.cancel();
          socket?.destroy();
        },
        onDone: () {
          if (!finishing) {
            outcome = _closed ? 'host_closed' : 'peer_closed';
            _trace.mark(outcome, request: requestId, stage: stage);
          }
          cancel.cancel();
        },
        onError: (Object error) {
          if (!finishing) {
            outcome = _closed ? 'host_closed' : 'peer_error';
            _trace.mark(outcome, request: requestId, stage: stage);
          }
          cancel.cancel();
        },
      );
      player = _PlaybackOutput(socket);
      _checkCurrent();
      _trace.mark('authorize_begin', request: requestId, kind: role);
      await _authorize();
      _checkCurrent();
      _trace.mark('authorize_ready', request: requestId, kind: role);
      var target = resource;
      var attempt = 0;
      var deniedRedirects = 0;
      final headers = <String, dynamic>{};
      void useHeaders(Map<String, String> values) {
        headers
          ..clear()
          ..addAll(values);
        headers.removeWhere(
          (key, _) => const {
            'range',
            'host',
            'content-length',
            'accept-encoding',
          }.contains(key.toLowerCase()),
        );
        headers['Accept-Encoding'] = 'identity';
        if (range != null) headers['Range'] = range;
      }

      useHeaders(headersForTrack);
      bool useMirror() {
        if (track == null || attempt + 1 >= trackResources.length) return false;
        attempt++;
        resourceIndex = (preferred + attempt) % trackResources.length;
        final next = trackResources[resourceIndex];
        target = Uri.parse(next.locator);
        useHeaders(next.headers);
        return true;
      }

      for (var redirects = 0; redirects <= 4;) {
        _checkCurrent();
        _checkUri(target);
        // Dio's stream response wrapper does not propagate pause upstream.
        // Use the same host adapter (including proxy/TLS) directly so native
        // player and preview backpressure reach the actual network stream.
        // Authorization, redirect and domain checks remain above/in this loop.
        final options = Options(
          method: request.method,
          responseType: ResponseType.stream,
          headers: headers,
          followRedirects: false,
          validateStatus: (value) => value != null && value < 600,
        ).compose(_http.options, target.toString(), cancelToken: cancel);
        if (_inspection) {
          options.headers = <String, dynamic>{
            for (final entry in options.headers.entries)
              if (!const {
                'range',
                'if-range',
                inspectionScopeHeader,
              }.contains(entry.key.toLowerCase()))
                entry.key: entry.value,
            if (range != null) 'Range': range,
            if (validator != null) 'If-Range': validator,
          };
        }
        stage = 'headers';
        final upstreamRequest = ++_upstreamRequests;
        _trace.mark(
          'request',
          count: upstreamRequest,
          request: requestId,
          kind: role,
          connectMs: options.connectTimeout?.inMilliseconds,
          receiveMs: options.receiveTimeout?.inMilliseconds,
        );
        Future<ResponseBody> fetch() =>
            _http.httpClientAdapter.fetch(options, null, cancel.whenCancel);
        final fetching = VideoPlaybackTrace.enabled
            ? _trace.observeCdn(requestId, upstreamRequest, fetch)
            : fetch();
        if (VideoPlaybackTrace.enabled) {
          _trace.mark(
            'range_from',
            count: range == null
                ? -1
                : int.tryParse(range.substring(6).split('-').first) ?? -1,
            request: requestId,
            rangeTo: range == null
                ? -1
                : int.tryParse(range.substring(6).split('-').last) ?? -1,
            kind: range == null
                ? 'none'
                : range.startsWith('bytes=-')
                ? 'suffix'
                : 'bytes',
          );
        }
        unawaited(
          fetching.then((body) async {
            if (cancel.isCancelled) await body.stream.listen((_) {}).cancel();
          }, onError: (Object _) {}),
        );
        late final ResponseBody body;
        try {
          body = await Future.any([
            fetching,
            cancel.whenCancel.then<ResponseBody>((error) => throw error),
          ]);
        } catch (error) {
          _checkCurrent();
          if (!cancel.isCancelled &&
              _retryableFetchFailure(error) &&
              useMirror()) {
            continue;
          }
          rethrow;
        }
        stage = 'body';
        _trace.mark(
          'headers',
          request: requestId,
          count: upstreamRequest,
          kind: role,
          status: body.statusCode,
        );
        final timeout = options.receiveTimeout ?? Duration.zero;
        final stream = timeout > Duration.zero
            ? body.stream.timeout(timeout)
            : body.stream;
        final iterator = bodyIterator = StreamIterator<List<int>>(stream);
        // StreamIterator listens lazily; start a single bounded read now so
        // cancelling before forwarding still cancels the upstream subscription.
        final first = iterator.moveNext();
        unawaited(first.then((_) {}, onError: (Object _) {}));
        // Cover all paths after headers, including revoked access or malformed
        // headers before forwarding starts. One binding per response body.
        unawaited(cancel.whenCancel.then((_) => iterator.cancel()));
        final resultHeaders = Headers.fromMap(body.headers);
        final status = body.statusCode;
        if (const {301, 302, 303, 307, 308}.contains(status)) {
          final location = resultHeaders.value('location');
          // Cancel the body instead of draining an unbounded redirect response.
          await iterator.cancel();
          if (redirects == 4) {
            throw const PluginExecutionException('视频地址重定向失败', code: 'media');
          }
          late final Uri next;
          try {
            if (location == null) {
              throw const PluginExecutionException('视频地址重定向失败', code: 'media');
            }
            next = target.resolve(location);
            _checkUri(next);
          } on PluginExecutionException catch (error) {
            if (location != null && error.code != 'permission') rethrow;
            _trace.mark(
              'redirect_unusable',
              request: requestId,
              count: max(0, trackResources.length - attempt - 1),
              kind: location == null ? 'missing_location' : 'permission',
              stage: role,
            );
            // No media bytes have been sent. A backup locator for the same
            // track still goes through all the original request checks.
            _checkCurrent();
            if (_inspection ||
                cancel.isCancelled ||
                VideoPlaybackTrace.skipRedirectMirror) {
              rethrow;
            }
            if (error.code == 'permission') deniedRedirects++;
            if (!useMirror()) {
              // Count only this GET's denied redirects. A missing Location,
              // HTTP error or interrupted request is not an authorization miss.
              if (track != null &&
                  request.method == 'GET' &&
                  deniedRedirects == trackResources.length &&
                  !_redirectsExhausted.isCompleted) {
                _trace.mark(
                  'dash_redirects_exhausted',
                  kind: role,
                  count: deniedRedirects,
                );
                _redirectsExhausted.complete(role);
              }
              rethrow;
            }
            _trace.mark('redirect_mirror', request: requestId, kind: role);
            continue;
          }
          if (next.origin != target.origin) {
            headers.removeWhere(
              (key, _) => const {
                'authorization',
                'cookie',
                'x-csrf-token',
              }.contains(key.toLowerCase()),
            );
          }
          target = next;
          redirects++;
          continue;
        }
        _checkCurrent();
        if (const {
              401,
              403,
              404,
              408,
              410,
              500,
              502,
              503,
              504,
            }.contains(status) &&
            track != null &&
            attempt + 1 < trackResources.length) {
          await iterator.cancel();
          _checkCurrent();
          useMirror();
          continue;
        }
        if (status != 200 && status != 206 && status != 416) {
          await iterator.cancel();
          throw PluginExecutionException(
            switch (status) {
              401 => '视频登录已失效，请重新授权',
              403 => '此视频没有访问权限或地址已过期',
              404 || 410 => '此视频已失效',
              429 => '视频请求被限流，请稍后重试',
              _ => '视频读取失败（$status）',
            },
            code: switch (status) {
              401 => 'auth',
              403 => 'permission',
              404 || 410 => 'not_found',
              429 => 'rate_limit',
              _ => 'media',
            },
          );
        }
        final actualMime = resultHeaders
            .value('content-type')
            ?.split(';')
            .first
            .trim()
            .toLowerCase();
        final contentRange = resultHeaders.value('content-range');
        final encoding = resultHeaders.value('content-encoding');
        // RFC4337 permits video/mp4 as the general MP4 media type, and real
        // CDNs also return container aliases or generic binary MIME types.
        // The session retains the declared track role, codec and access checks.
        final compatibleMime =
            actualMime == null ||
            actualMime == mimeType.toLowerCase() ||
            actualMime == 'application/octet-stream' ||
            actualMime == 'binary/octet-stream' ||
            (mimeType == 'audio/mp4' &&
                const {
                  'video/mp4',
                  'application/mp4',
                  'audio/m4a',
                  'audio/x-m4a',
                  'audio/aac',
                }.contains(actualMime)) ||
            (mimeType == 'video/mp4' && actualMime == 'application/mp4') ||
            (mimeType == 'audio/webm' && actualMime == 'video/webm');
        if ((status != 416 && !compatibleMime) ||
            (encoding != null && encoding != 'identity') ||
            (status == 206 &&
                (range == null || !_matchesRange(range, contentRange)))) {
          await iterator.cancel();
          throw const PluginExecutionException(
            '视频响应格式或分段范围不符合协议',
            code: 'protocol',
          );
        }
        final inspectionEtag = _inspection ? resultHeaders.value('etag') : null;
        final objectScope = _inspection
            ? _inspectionObjectScope(options)
            : null;
        if (_inspection &&
            (status == 416 ||
                range != null && status != 206 ||
                validator != null &&
                    (inspectionEtag != validator ||
                        objectScope != expectedScope))) {
          await iterator.cancel();
          throw const PluginExecutionException(
            '保存资源或响应版本已变化，请重新检查',
            code: 'media_changed',
          );
        }
        if (track != null && status != 416) {
          _dashPreferred[track] = resourceIndex;
        }
        if (range != null && status != 416) seekable = status == 206;
        player.statusCode = status;
        player.setHeader('content-type', mimeType);
        player.setHeader('cache-control', 'no-store');
        if (_inspection) {
          if (inspectionEtag != null &&
              _inspectionEtag.hasMatch(inspectionEtag)) {
            player.setHeader('etag', inspectionEtag);
          }
          player.setHeader(inspectionScopeHeader, objectScope!);
        }
        for (final name in const [
          'content-length',
          'content-range',
          'accept-ranges',
        ]) {
          final value = resultHeaders.value(name);
          if (value != null) player.setHeader(name, value);
        }
        if (request.method == 'HEAD') {
          await iterator.cancel();
        } else {
          await player.addStream(
            _forward(
              iterator,
              cancel,
              first,
              track == null ? 'combined' : role,
              requestId,
              upstreamRequest,
            ),
          );
        }
        // Forwarding completion is observable; remote consumption is not.
        // Ignore our own response-close callback when recording the outcome.
        if (!cancel.isCancelled) outcome = 'forwarded';
        finishing = true;
        await player.close();
        stage = 'complete';
        return;
      }
    } catch (error) {
      if (stage == 'body' &&
          !_closed &&
          !cancel.isCancelled &&
          _isCurrent() &&
          track != null &&
          trackResources.length > 1 &&
          _retryableFetchFailure(error)) {
        // End this response; only a new player request may use another mirror.
        _dashPreferred[track] = (resourceIndex + 1) % trackResources.length;
      }
      if (!cancel.isCancelled) outcome = 'error';
      final cause = error is DioException ? error.error : error;
      _trace.mark(
        cancel.isCancelled ? 'request_cancelled' : 'request_error',
        request: requestId,
        stage: stage,
        kind: error is DioException
            ? error.type.name
            : error is TimeoutException
            ? 'bodyTimeout'
            : error is SocketException
            ? 'socket'
            : error is TlsException
            ? 'tls'
            : error is HttpException
            ? 'http_transport'
            : error is PluginExecutionException
            ? 'access_or_protocol'
            : 'other',
        cause: cause is SocketException
            ? 'socket'
            : cause is TlsException
            ? 'tls'
            : cause is HttpException
            ? 'http_transport'
            : 'none',
        osCode: cause is SocketException ? cause.osError?.errorCode : null,
      );
      if (cancel.isCancelled) return;
      _onFailure?.call();
      final protocol = _protocolFetchFailure(error);
      final failure = error is PluginExecutionException
          ? error
          : PluginExecutionException(
              _closed
                  ? '播放已关闭'
                  : protocol
                  ? '视频响应协议无效，请重新解析'
                  : '视频网络读取失败，请重试',
              code: _closed
                  ? 'cancelled'
                  : protocol
                  ? 'protocol'
                  : 'network',
            );
      errorCode = failure.code;
      errorMessage = failure.message;
      finishing = true;
      // Never send exceptions containing an upstream URL or credentials.
      try {
        player?.statusCode = failure.code == 'auth_changed' ? 403 : 502;
      } catch (_) {}
      try {
        await player?.close();
      } catch (_) {}
    } finally {
      finishing = true;
      _trace.mark(
        'request_end',
        request: requestId,
        stage: stage,
        kind: _closed && outcome == 'cancelled' ? 'host_closed' : outcome,
      );
      cancel.cancel();
      await bodyIterator?.cancel();
      socket?.destroy();
      _sockets.remove(socket);
      _requests.remove(cancel);
    }
  }

  static bool _retryableFetchFailure(Object error) {
    if (error is DioException) {
      if (error.type == DioExceptionType.cancel) return false;
      if (error.error is HttpException) {
        return _closedHttpConnection(error.error as HttpException);
      }
      if (const {
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.connectionError,
        DioExceptionType.badCertificate,
      }.contains(error.type)) {
        return true;
      }
      error = error.error ?? error;
    }
    return error is SocketException ||
        error is TlsException ||
        error is TimeoutException ||
        error is HttpException && _closedHttpConnection(error);
  }

  // The pinned SDK also uses HttpException for HTTP syntax failures.
  static bool _closedHttpConnection(HttpException error) => const {
    'Connection closed before full header was received',
    'Connection closed before full body was received',
    'Connection closed while receiving data',
  }.contains(error.message);

  static bool _protocolFetchFailure(Object error) {
    if (error is DioException) {
      if (error.type == DioExceptionType.cancel) return false;
      error = error.error ?? error;
    }
    return error is HttpException && !_closedHttpConnection(error);
  }

  // ETags are scoped to the actual authorized resource and representation, not
  // global content hashes. Keep both URI and request headers private in a digest.
  static String _inspectionObjectScope(RequestOptions options) {
    final headers = <String, Object>{};
    for (final entry in options.headers.entries) {
      final key = entry.key.toLowerCase();
      if (const {'range', 'if-range'}.contains(key)) continue;
      final value = entry.value;
      if (headers.containsKey(key) ||
          value is! String &&
              (value is! List ||
                  value.length > 16 ||
                  value.any((v) => v is! String))) {
        throw const PluginExecutionException('保存请求的响应版本无法核验', code: 'protocol');
      }
      headers[key] = value is String ? value : List<String>.from(value as List);
    }
    final keys = headers.keys.toList()..sort();
    return sha256
        .convert(
          utf8.encode(
            jsonEncode({
              'uri': options.uri.toString(),
              'headers': {for (final key in keys) key: headers[key]},
            }),
          ),
        )
        .toString();
  }

  static bool _validRange(String value) {
    final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(value);
    if (match == null || (match[1]!.isEmpty && match[2]!.isEmpty)) {
      return false;
    }
    final start = int.tryParse(match[1]!);
    final end = int.tryParse(match[2]!);
    if (match[1]!.isNotEmpty && start == null ||
        match[2]!.isNotEmpty && end == null) {
      return false;
    }
    return start == null ? end! > 0 : end == null || end >= start;
  }

  static bool _matchesRange(String range, String? returned) {
    final match = RegExp(
      r'^bytes (\d+)-(\d+)/(\d+|\*)$',
    ).firstMatch(returned ?? '');
    if (match == null) return false;
    final start = int.parse(match[1]!), end = int.parse(match[2]!);
    final total = int.tryParse(match[3]!);
    if (end < start || total != null && end >= total) return false;
    final requested = range.substring(6).split('-');
    final from = int.tryParse(requested[0]), to = int.tryParse(requested[1]);
    if (from != null) return start == from && (to == null || end <= to);
    return total != null && start == max(0, total - to!) && end == total - 1;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _trace.mark('close_requests', count: _upstreamRequests);
    _trace.mark('close_bytes', count: transferredBytes);
    _closed = true;
    _closedSignal.complete();
    _wakePreview();
    for (final request in _requests.toList()) {
      request.cancel();
    }
    for (final socket in _sockets.toList()) {
      socket.destroy();
    }
    try {
      await _server.close(force: true);
    } finally {
      await _onClose?.call();
    }
  }
}

/// Only emits a bounded set of validated response headers. Connections close
/// after one request; no chunk encoding, proxy requests or pipelining is exposed.
class _PlaybackOutput {
  _PlaybackOutput(this.socket);
  final Socket socket;
  final Map<String, String> _headers = {};
  int statusCode = 502;
  bool _sent = false;
  void setHeader(String name, String value) {
    if (value.contains('\r') ||
        value.contains('\n') ||
        name == 'content-length' && (int.tryParse(value) ?? -1) < 0) {
      throw const PluginExecutionException('视频响应头不符合协议', code: 'protocol');
    }
    _headers[name] = value;
  }

  void _sendHeaders() {
    if (_sent) return;
    _sent = true;
    socket.write('HTTP/1.1 $statusCode Response\r\nConnection: close\r\n');
    for (final entry in _headers.entries) {
      socket.write('${entry.key}: ${entry.value}\r\n');
    }
    socket.write('\r\n');
  }

  Future<void> addStream(Stream<List<int>> stream) async {
    _sendHeaders();
    await socket.flush();
    await for (final chunk in stream) {
      socket.add(chunk);
      // Flush each bounded upstream chunk: small first segments must not wait
      // for EOF, and the paused stream follows the player's backpressure.
      await socket.flush();
    }
  }

  Future<void> close() async {
    _sendHeaders();
    await socket.flush();
    await socket.close();
  }
}
