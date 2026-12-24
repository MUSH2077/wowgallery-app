import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'host_bridge.dart';
import 'plugin_runtime.dart';
import 'source_instance_directory.dart';

/// A host-only, one-send grant for an already prepared image. The owner retains
/// the file until close completes; scripts receive only [inputHandle].
class SourceImageUploadLease {
  SourceImageUploadLease({
    required PluginManifest manifest,
    required SourceInstance instance,
    required SourceImageSearchDescription description,
    required this.file,
    required String mimeType,
    required int bytes,
    required int width,
    required int height,
    required this.attemptId,
    required this.checkCurrent,
    this.maxResponseBytes = SourceImageSearchLimits.maxResponseBytes,
    this.clock,
    this.scheduleDeadline = Timer.new,
  }) : _manifest = jsonEncode(manifest.toJson()),
       _instance = _binding(instance),
       _description = description,
       _mimeType = mimeType,
       _bytes = bytes {
    SourceInstanceDirectory.requireBinding(manifest, instance);
    if (manifest.role != SourcePluginRole.imageSearch ||
        !manifest.permissions.contains('upload') ||
        !manifest.requiredHostCapabilities.contains('imageUpload.scoped') ||
        !instance.enabled ||
        !description.acceptedMimeTypes.contains(mimeType) ||
        bytes < 1 ||
        bytes > description.maxBytes ||
        width < 1 ||
        width > description.maxWidth ||
        height < 1 ||
        height > description.maxHeight ||
        maxResponseBytes < 1 ||
        maxResponseBytes > SourceImageSearchLimits.maxResponseBytes ||
        !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(attemptId)) {
      _invalid();
    }
    _created = _now;
  }

  static String _binding(SourceInstance instance) => jsonEncode([
    instance.id,
    instance.pluginId,
    instance.role.name,
    instance.enabled,
    instance.config,
  ]);
  static String _handle() {
    final random = Random.secure();
    return base64UrlEncode(
      List.generate(24, (_) => random.nextInt(256)),
    ).replaceAll('=', '');
  }

  final String inputHandle = _handle();
  final String attemptId;
  final String _manifest, _instance, _mimeType;
  final SourceImageSearchDescription _description;
  final File file;
  final int _bytes, maxResponseBytes;
  final void Function() checkCurrent;
  final Duration Function()? clock;
  // Host/test clock seam only; plugin request arguments cannot select a timer.
  final Timer Function(Duration, void Function()) scheduleDeadline;
  final _age = Stopwatch()..start();
  late final Duration _created;
  Duration get _now => clock?.call() ?? _age.elapsed;
  final _cancel = CancelToken();
  Future<void>? _settled;
  Future<void>? _bodySettled;
  bool _used = false, _closed = false, _timedOut = false;

  static Never _invalid() => throw const PluginExecutionException(
    'Image upload grant is invalid or expired',
    code: 'upload_grant',
  );
  static Never _content() => throw const PluginExecutionException(
    'Image search response has an unsupported format or size',
    code: 'content',
  );
  void _check() {
    if (_timedOut) {
      throw const PluginExecutionException(
        'Image search timed out',
        code: 'timeout',
      );
    }
    if (_closed || _cancel.isCancelled) {
      throw const PluginExecutionException(
        'Image search cancelled',
        code: 'cancelled',
      );
    }
    checkCurrent();
    final elapsed = _now - _created;
    if (elapsed < Duration.zero || elapsed > const Duration(minutes: 2)) {
      _invalid();
    }
  }

  Map<String, String> _strings(Object? value, {required bool headers}) {
    if (value == null) return {};
    if (value is! Map || value.length > (headers ? 8 : 32)) _invalid();
    final result = <String, String>{}, names = <String>{};
    var bytes = 0;
    for (final entry in value.entries) {
      final key = entry.key, text = entry.value;
      if (key is! String ||
          text is! String ||
          !RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,63}$').hasMatch(key) ||
          utf8.encode(text).length > 4096) {
        _invalid();
      }
      final lower = key.toLowerCase();
      if (headers &&
          (!names.add(lower) ||
              !({'authorization', 'accept'}.contains(lower) ||
                  lower.startsWith('x-')) ||
              RegExp(r'[\x00-\x1f\x7f]').hasMatch(text))) {
        _invalid();
      }
      bytes += utf8.encode(key).length + utf8.encode(text).length;
      if (bytes > (headers ? 8192 : 16384)) _invalid();
      result[key] = text;
    }
    return result;
  }

  /// The executor invokes this only from its current imageSearch host callback.
  /// Authentication fields/headers belong to this service, never the input's
  /// source. Redirects, body replay and script-selected files are unsupported.
  Future<Map<String, dynamic>> send(
    SourceHostBridge bridge,
    PluginManifest manifest,
    SourceInstance instance,
    Map<String, dynamic> arguments,
    CancelToken executionCancel,
  ) async {
    if (_used) _invalid();
    _check();
    if (_manifest != jsonEncode(manifest.toJson()) ||
        _instance != _binding(instance) ||
        arguments['inputHandle'] != inputHandle ||
        arguments['attemptId'] != attemptId ||
        arguments.keys.any(
          (key) => !const {
            'inputHandle',
            'attemptId',
            'url',
            'fileField',
            'fields',
            'headers',
            'responseType',
            'encoding',
          }.contains(key),
        )) {
      _invalid();
    }
    SourceInstanceDirectory.requireBinding(manifest, instance);
    final raw = arguments['url'];
    final uri =
        raw is String &&
            raw.length <= 4096 &&
            !raw.split('?').first.contains('%')
        ? Uri.tryParse(raw)
        : null;
    if (uri == null ||
        !_description.uploadTargets.any((target) => target.accepts(uri))) {
      _invalid();
    }
    bridge.checkUri(manifest, instance, uri, allowUserSlots: false);
    final fileField = arguments['fileField'] ?? 'file';
    if (fileField is! String ||
        !RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,63}$').hasMatch(fileField)) {
      _invalid();
    }
    final encoding = arguments['encoding'] ?? 'multipart';
    if (!_description.uploadModes.contains(encoding)) _invalid();
    final jsonImage = encoding == 'jsonBase64';
    final encodedImage = encoding != 'multipart';
    final fields = jsonImage
        ? _jsonFields(arguments['fields'])
        : _strings(arguments['fields'], headers: false);
    final headers = _strings(arguments['headers'], headers: true);
    if (fields.containsKey(fileField)) _invalid();
    final responseType = arguments['responseType'] ?? 'json';
    if (!const {'json', 'text'}.contains(responseType)) _invalid();
    if (executionCancel.isCancelled) {
      throw const PluginExecutionException(
        'Image search cancelled',
        code: 'cancelled',
      );
    }
    // Claim before the first await, including parallel calls with the same grant.
    _used = true;
    final done = Completer<void>();
    _settled = done.future;
    unawaited(
      executionCancel.whenCancel.then((_) {
        if (!done.isCompleted) _cancel.cancel();
      }),
    );
    final responseBudget =
        manifest.requiredHostCapabilities.contains('imageUpload.queuedResponse')
        ? const Duration(seconds: 90)
        : const Duration(seconds: 45);
    final deadline = scheduleDeadline(responseBudget, () {
      _timedOut = true;
      _cancel.cancel();
    });
    // A fresh client has no other source's defaults, cookie/auth interceptors,
    // retry policy or response cache. Reuse only the host-configured transport
    // (including its system proxy); it is never exposed to the script.
    final transport = _UploadTransport(
      bridge.http.httpClientAdapter,
      maxResponseBytes,
      _check,
    );
    final client = Dio(BaseOptions(connectTimeout: const Duration(seconds: 8)))
      ..httpClientAdapter = transport;
    try {
      if (await file.length() != _bytes) _invalid();
      _check();
      // Keep the complete producer in one cancellable stream. FormData.finalize
      // starts a separate file consumer which request cancellation cannot await.
      // This boundary is independent of the handle visible to the script.
      final boundary = 'wowgallery_${_handle()}';
      final jsonFields = jsonEncode(fields);
      final prefix = jsonImage
          ? utf8.encode(
              '${jsonFields.substring(0, jsonFields.length - 1)}'
              '${fields.isEmpty ? '' : ','}${jsonEncode(fileField)}:"',
            )
          : utf8.encode(
              [
                for (final entry in fields.entries)
                  '--$boundary\r\ncontent-disposition: form-data; name="${entry.key}"\r\n\r\n${entry.value}\r\n',
                encodedImage
                    ? '--$boundary\r\ncontent-disposition: form-data; name="$fileField"\r\n\r\n'
                    : '--$boundary\r\ncontent-disposition: form-data; name="$fileField"; filename="${_mimeType == 'image/png' ? 'image.png' : 'image.jpg'}"\r\ncontent-type: $_mimeType\r\n\r\n',
              ].join(),
            );
      final suffix = utf8.encode(jsonImage ? '"}' : '\r\n--$boundary--\r\n');
      final imageBytes = encodedImage ? ((_bytes + 2) ~/ 3) * 4 : _bytes;
      _check();
      final response = await client.requestUri<ResponseBody>(
        uri,
        data: _body(prefix, suffix, encoded: encodedImage),
        options: Options(
          method: 'POST',
          responseType: ResponseType.stream,
          headers: {
            ...headers,
            Headers.contentLengthHeader:
                '${prefix.length + imageBytes + suffix.length}',
          },
          contentType: jsonImage
              ? 'application/json'
              : '${Headers.multipartFormDataContentType}; boundary=$boundary',
          followRedirects: false,
          maxRedirects: 0,
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 20),
          validateStatus: (status) => status != null && status < 600,
        ),
        cancelToken: _cancel,
      );
      final body = response.data;
      if (body == null) _content();
      // Always acquire/cancel the stream, including rejected status or headers.
      final reader = _UploadReader(body.stream, _cancel);
      final iterator = reader.iterator;
      try {
        _check();
        final status = response.statusCode ?? 500;
        if (status >= 300 && status < 400) {
          final location = response.headers.value('location');
          final target =
              location != null &&
                  location.length <= 4096 &&
                  !RegExp(r'[\x00-\x20\x7f]').hasMatch(location)
              ? uri.resolve(location)
              : null;
          if ((status == 302 || status == 303) &&
              responseType == 'text' &&
              manifest.requiredHostCapabilities.contains(
                'imageUpload.resultRedirect',
              ) &&
              target != null &&
              _description.resultTargets.any(
                (allowed) => allowed.accepts(target),
              )) {
            bridge.checkUri(manifest, instance, target);
            await reader.close();
            await transport.finish();
            await _bodySettled;
            _check();
            return await _readResult(bridge, manifest, instance, target);
          }
          throw const PluginExecutionException(
            'Upload redirects are not allowed',
            code: 'redirect',
          );
        }
        if (status >= 400) {
          // Preserve small machine-readable service errors without parsing
          // challenge HTML or letting a rejected request consume the full budget.
          final mime = response.headers
              .value('content-type')
              ?.split(';')
              .first
              .trim()
              .toLowerCase();
          Object? data;
          if (mime == 'application/json' ||
              mime?.endsWith('+json') == true ||
              mime == 'text/plain') {
            final bytes = <int>[];
            var bounded = true;
            while (await iterator.moveNext()) {
              _check();
              if (bytes.length + iterator.current.length > 16384) {
                bounded = false;
                break;
              }
              bytes.addAll(iterator.current);
            }
            if (bounded) {
              try {
                final text = utf8.decode(bytes);
                data = mime == 'text/plain' ? text : jsonDecode(text);
              } on FormatException {
                data = null;
              }
            }
          }
          _check();
          return {
            'status': status,
            'data': data,
            'headers': _responseHeaders(response.headers),
          };
        }
        final mime = response.headers
            .value('content-type')
            ?.split(';')
            .first
            .trim()
            .toLowerCase();
        final json = responseType == 'json';
        if (!(json
                ? mime == 'application/json' || mime?.endsWith('+json') == true
                : const {
                    'text/html',
                    'text/plain',
                    'application/xhtml+xml',
                  }.contains(mime)) ||
            (int.tryParse(response.headers.value('content-length') ?? '') ??
                    0) >
                maxResponseBytes) {
          _content();
        }
        final bytes = <int>[];
        while (await iterator.moveNext()) {
          _check();
          final chunk = iterator.current;
          if (bytes.length + chunk.length > maxResponseBytes) _content();
          bytes.addAll(chunk);
        }
        _check();
        final text = utf8.decode(bytes);
        final data = json ? jsonDecode(text) : text;
        _check();
        return {
          'status': status,
          'data': data,
          'headers': _responseHeaders(response.headers),
        };
      } finally {
        await reader.close();
      }
    } on DioException catch (error) {
      _check();
      if (error.error is PluginExecutionException) throw error.error!;
      throw const PluginExecutionException(
        'Image search request failed',
        code: 'network',
      );
    } on FormatException {
      _content();
    } on FileSystemException {
      _invalid();
    } finally {
      deadline.cancel();
      _cancel.cancel();
      try {
        await transport.finish();
        await _bodySettled;
        client.close();
      } finally {
        done.complete();
      }
    }
  }

  Map<String, String?> _responseHeaders(Headers headers) {
    final value = headers.value('retry-after');
    return {
      'retry-after':
          value != null &&
              value.length <= 128 &&
              !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)
          ? value
          : null,
    };
  }

  /// The only follow-up to an admitted upload: one declared, bodyless GET.
  /// It carries no upload fields, authorization headers or temporary cookies.
  Future<Map<String, dynamic>> _readResult(
    SourceHostBridge bridge,
    PluginManifest manifest,
    SourceInstance instance,
    Uri target,
  ) async {
    _check();
    bridge.checkUri(manifest, instance, target);
    final transport = _UploadTransport(
      bridge.http.httpClientAdapter,
      maxResponseBytes,
      _check,
    );
    final client = Dio(BaseOptions(connectTimeout: const Duration(seconds: 8)))
      ..httpClientAdapter = transport;
    try {
      final response = await client.getUri<ResponseBody>(
        target,
        cancelToken: _cancel,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          maxRedirects: 0,
          receiveTimeout: const Duration(seconds: 20),
          validateStatus: (_) => true,
        ),
      );
      final body = response.data;
      if (body == null) _content();
      final reader = _UploadReader(body.stream, _cancel);
      try {
        _check();
        final status = response.statusCode ?? 500;
        if (status >= 300 && status < 400) {
          throw const PluginExecutionException(
            'Result redirect refused',
            code: 'redirect',
          );
        }
        if (status != 200) {
          return {
            'status': status,
            'data': null,
            'headers': _responseHeaders(response.headers),
          };
        }
        final mime = response.headers
            .value('content-type')
            ?.split(';')
            .first
            .trim()
            .toLowerCase();
        if (!const {
          'text/html',
          'application/xhtml+xml',
          'text/plain',
        }.contains(mime)) {
          _content();
        }
        final bytes = BytesBuilder(copy: false);
        while (await reader.iterator.moveNext()) {
          _check();
          bytes.add(reader.iterator.current);
          if (bytes.length > maxResponseBytes) _content();
        }
        _check();
        return {
          'status': status,
          'data': utf8.decode(bytes.takeBytes()),
          'headers': _responseHeaders(response.headers),
        };
      } finally {
        await reader.close();
      }
    } finally {
      await transport.finish();
      client.close();
    }
  }

  Map<String, Object> _jsonFields(Object? value) {
    if (value == null) return {};
    if (value is! Map || value.length > 32) _invalid();
    final fields = <String, Object>{};
    for (final entry in value.entries) {
      final key = entry.key, item = entry.value;
      if (key is! String ||
          !RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,63}$').hasMatch(key) ||
          !(item is String && utf8.encode(item).length <= 4096 ||
              item is bool ||
              item is num && item.isFinite)) {
        _invalid();
      }
      fields[key] = item as Object;
    }
    if (utf8.encode(jsonEncode(fields)).length > 16384) _invalid();
    return fields;
  }

  Stream<Uint8List> _body(
    List<int> prefix,
    List<int> suffix, {
    bool encoded = false,
  }) async* {
    final done = Completer<void>();
    _bodySettled = done.future;
    _UploadReader? reader;
    try {
      if (_cancel.isCancelled) return;
      _check();
      yield Uint8List.fromList(prefix);
      if (_cancel.isCancelled) return;
      _check();
      var read = 0;
      final source = file.openRead().map((chunk) {
        _check();
        read += chunk.length;
        if (read > _bytes) _invalid();
        return chunk;
      });
      final stream = encoded
          ? source.transform(base64.encoder).map(utf8.encode)
          : source;
      reader = _UploadReader(stream, _cancel);
      while (await reader.iterator.moveNext()) {
        if (_cancel.isCancelled) return;
        _check();
        final chunk = reader.iterator.current;
        yield chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      }
      if (_cancel.isCancelled) return;
      _check();
      if (read != _bytes) _invalid();
      yield Uint8List.fromList(suffix);
    } finally {
      try {
        await reader?.close();
      } finally {
        done.complete();
      }
    }
  }

  Future<void> close() async {
    _closed = true;
    _cancel.cancel();
    await _settled;
  }
}

/// One cancellation listener per stream. The observer prevents a background
/// cancellation error from escaping; the owner still awaits the same close
/// future and receives that error during its mandatory cleanup.
class _UploadReader {
  _UploadReader(Stream<List<int>> stream, CancelToken cancel)
    : iterator = StreamIterator<List<int>>(stream) {
    unawaited(
      cancel.whenCancel
          .then((_) => close())
          .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
    );
  }
  final StreamIterator<List<int>> iterator;
  Future<void>? _closing;
  Future<void> close() => _closing ??= iterator.cancel();
}

/// Dio's stream wrapper cancels its upstream without awaiting that cancellation.
/// Track the owned upstream so lease close can wait before its file is released.
/// This adapter borrows the host's transport; it never closes the shared client.
class _UploadTransport implements HttpClientAdapter {
  _UploadTransport(this.delegate, this.maxBytes, this.checkCurrent);
  final HttpClientAdapter delegate;
  final int maxBytes;
  final void Function() checkCurrent;
  final _fetchDone = Completer<void>();
  StreamSubscription<Uint8List>? _subscription;
  StreamSubscription<Uint8List>? _requestSubscription;
  StreamController<Uint8List>? _requestController;
  Stream<Uint8List>? _source;
  Timer? _flushTimer;
  Future<void>? _cancelling, _cancellingRequest, _finishing;
  bool _started = false, _closing = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (_started || _closing) SourceImageUploadLease._invalid();
    _started = true;
    try {
      final response = await delegate.fetch(
        options,
        requestStream == null ? null : _trackRequest(requestStream),
        cancelFuture,
      );
      final source = _source = response.stream;
      late StreamController<Uint8List> controller;
      var received = 0, failed = false;
      var buffer = Uint8List(8192), buffered = 0;
      void flush() {
        _flushTimer?.cancel();
        _flushTimer = null;
        if (!failed && !_closing && !controller.isClosed && buffered > 0) {
          controller.add(Uint8List.sublistView(buffer, 0, buffered));
          buffer = Uint8List(8192);
          buffered = 0;
        }
      }

      controller = StreamController<Uint8List>(
        onListen: () {
          if (_closing) {
            unawaited(_cancelSource().whenComplete(controller.close));
          } else {
            _subscription = source.listen(
              (chunk) {
                if (failed) return;
                try {
                  checkCurrent();
                  received += chunk.length;
                  if (received > maxBytes) SourceImageUploadLease._content();
                  // Bound queued event overhead too when a peer sends many
                  // tiny chunks, before Dio's response wrapper can buffer them.
                  var offset = 0;
                  while (offset < chunk.length) {
                    final count = min(
                      buffer.length - buffered,
                      chunk.length - offset,
                    );
                    buffer.setRange(buffered, buffered + count, chunk, offset);
                    buffered += count;
                    offset += count;
                    if (buffered == buffer.length) {
                      controller.add(buffer);
                      buffer = Uint8List(8192);
                      buffered = 0;
                    }
                  }
                  // Do not hide a live slow response from Dio's idle timeout.
                  if (buffered > 0) {
                    _flushTimer ??= Timer(
                      const Duration(milliseconds: 100),
                      flush,
                    );
                  }
                } catch (error, stack) {
                  failed = true;
                  controller.addError(error, stack);
                  unawaited(_cancelSource().whenComplete(controller.close));
                }
              },
              onError: controller.addError,
              onDone: () {
                flush();
                unawaited(controller.close());
              },
            );
          }
        },
        onPause: () => _subscription?.pause(),
        onResume: () => _subscription?.resume(),
        onCancel: _cancelSource,
      );
      response.stream = controller.stream;
      return response;
    } finally {
      _fetchDone.complete();
    }
  }

  Future<void> _cancelSource() => _cancelling ??= () async {
    _flushTimer?.cancel();
    _flushTimer = null;
    // Cancellation of the actual response subscription releases its socket;
    // do not use Dio's package-internal ResponseBody.close helper.
    await (_subscription ?? _source?.listen((_) {}))?.cancel();
  }();

  Stream<Uint8List> _trackRequest(Stream<Uint8List> stream) {
    late StreamController<Uint8List> controller;
    controller = _requestController = StreamController<Uint8List>(
      onListen: () {
        if (_closing) {
          unawaited(controller.close());
        } else {
          _requestSubscription = stream.listen(
            controller.add,
            onError: controller.addError,
            onDone: controller.close,
          );
        }
      },
      onPause: () => _requestSubscription?.pause(),
      onResume: () => _requestSubscription?.resume(),
      onCancel: _cancelRequest,
    );
    return controller.stream;
  }

  Future<void> _cancelRequest() => _cancellingRequest ??= () async {
    await _requestSubscription?.cancel();
    final controller = _requestController;
    if (controller != null && !controller.isClosed) {
      unawaited(controller.close());
    }
  }();

  Future<void> finish() => _finishing ??= () async {
    _closing = true;
    await _cancelRequest();
    if (_started) await _fetchDone.future;
    await _cancelSource();
  }();

  @override
  void close({bool force = false}) {
    unawaited(finish());
  }
}
