import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'package:dio/dio.dart';

/// Feeds the existing authorized loopback session from a bounded random reader.
/// Native decoders never receive a file URI, share path or upstream credentials.
class ByteRangeTransport implements HttpClientAdapter {
  ByteRangeTransport({
    required this.size,
    required this.mimeType,
    required this.read,
    required this.isCurrent,
  });
  final int size;
  final String mimeType;
  final Future<Uint8List> Function(int offset, int length) read;
  final bool Function() isCurrent;
  bool _closed = false;
  void _check() {
    if (_closed || !isCurrent()) throw StateError('Media access revoked');
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    _check();
    var cancelled = false;
    unawaited(cancelFuture?.then((_) => cancelled = true));
    final range = options.headers.entries
        .where((e) => e.key.toLowerCase() == 'range')
        .firstOrNull
        ?.value;
    final headers = {
      'content-type': [mimeType],
      'accept-ranges': ['bytes'],
    };
    var start = 0, end = size - 1;
    if (range != null) {
      final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch('$range');
      if (match == null || (match[1]!.isEmpty && match[2]!.isEmpty)) {
        return ResponseBody.fromString(
          '',
          416,
          headers: {
            ...headers,
            'content-range': ['bytes */$size'],
          },
        );
      }
      final from = int.tryParse(match[1]!), to = int.tryParse(match[2]!);
      if ((match[1]!.isNotEmpty && from == null) ||
          (match[2]!.isNotEmpty && to == null)) {
        return ResponseBody.fromString(
          '',
          416,
          headers: {
            ...headers,
            'content-range': ['bytes */$size'],
          },
        );
      }
      if (from == null) {
        start = max(0, size - (to ?? 0));
      } else {
        start = from;
        end = min(end, to ?? end);
      }
      if (start < 0 || start >= size || end < start) {
        return ResponseBody.fromString(
          '',
          416,
          headers: {
            ...headers,
            'content-range': ['bytes */$size'],
          },
        );
      }
      headers['content-range'] = ['bytes $start-$end/$size'];
    }
    headers['content-length'] = ['${max(0, end - start + 1)}'];
    Stream<Uint8List> stream() async* {
      for (var position = start; position <= end;) {
        _check();
        if (cancelled) return;
        final length = min(64 * 1024, end - position + 1);
        final bytes = await read(position, length);
        _check();
        if (cancelled) return;
        if (bytes.isEmpty || bytes.length > length) {
          throw const FormatException('Invalid media byte range');
        }
        position += bytes.length;
        yield bytes;
      }
    }

    return ResponseBody(
      options.method == 'HEAD' ? const Stream.empty() : stream(),
      range == null ? 200 : 206,
      headers: headers,
    );
  }

  @override
  void close({bool force = false}) {
    _closed = true;
  }
}

class PlatformPlaybackTransport {
  PlatformPlaybackTransport(this.http, this.closeBackend);
  final Dio http;
  final Future<void> Function() closeBackend;
  static final resourceUri = Uri.parse('https://resource.invalid/media');
  void checkUri(Uri uri) {
    if (uri != resourceUri) {
      throw StateError('Platform media redirects are not allowed');
    }
  }

  Future<void> close() async {
    try {
      await closeBackend();
    } finally {
      http.close(force: true);
    }
  }
}
