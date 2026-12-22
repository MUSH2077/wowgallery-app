import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Diagnostic observer only. No body/header/URL/error text is recorded, and the
/// original options, cancellation future and response owner pass through.
class ImageSearchTransportTiming implements HttpClientAdapter {
  ImageSearchTransportTiming(this.inner);
  final HttpClientAdapter inner;
  final _clock = Stopwatch();
  final _events = <String, Object>{};

  Map<String, Object> get snapshot => Map.unmodifiable(_events);

  void _error(String phase, Object error) {
    _events['${phase}ErrorMs'] = _clock.elapsedMilliseconds;
    _events['${phase}Error'] = switch (error) {
      DioException() => error.type.name,
      HandshakeException() => 'tls',
      SocketException() => 'socket',
      HttpException() => 'http',
      _ => 'transport',
    };
    if (error is SocketException && error.osError != null) {
      _events['${phase}OsErrorCode'] = error.osError!.errorCode;
    }
  }

  Stream<Uint8List> _watch(Stream<Uint8List> stream, String phase) =>
      stream.transform(
        StreamTransformer<Uint8List, Uint8List>.fromHandlers(
          handleData: (bytes, sink) {
            _events.putIfAbsent(
              '${phase}FirstMs',
              () => _clock.elapsedMilliseconds,
            );
            _events['${phase}LastMs'] = _clock.elapsedMilliseconds;
            _events['${phase}Bytes'] =
                (_events['${phase}Bytes'] as int? ?? 0) + bytes.length;
            _events['${phase}Chunks'] =
                (_events['${phase}Chunks'] as int? ?? 0) + 1;
            sink.add(bytes);
          },
          handleError: (Object error, StackTrace stack, sink) {
            _error(phase, error);
            sink.addError(error, stack);
          },
          handleDone: (sink) {
            _events['${phase}DoneMs'] = _clock.elapsedMilliseconds;
            sink.close();
          },
        ),
      );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    _clock.start();
    _events['fetchMs'] = _clock.elapsedMilliseconds;
    _events['connectTimeoutMs'] = options.connectTimeout?.inMilliseconds ?? 0;
    _events['sendTimeoutMs'] = options.sendTimeout?.inMilliseconds ?? 0;
    _events['receiveTimeoutMs'] = options.receiveTimeout?.inMilliseconds ?? 0;
    cancelFuture?.then((_) {
      _events['cancelMs'] = _clock.elapsedMilliseconds;
    });
    try {
      final response = await inner.fetch(
        options,
        requestStream == null ? null : _watch(requestStream, 'request'),
        cancelFuture,
      );
      _events['headersMs'] = _clock.elapsedMilliseconds;
      _events['status'] = response.statusCode;
      // Preserve response identity, onClose, headers, extras and redirect data.
      response.stream = _watch(response.stream, 'body');
      return response;
    } catch (error) {
      _error('fetch', error);
      rethrow;
    }
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}
