import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/playback_session.dart';
import 'package:wowgallery/plugins/video_playback_trace.dart';

class TimeoutThenBody implements HttpClientAdapter {
  TimeoutThenBody(this.kind);
  final String kind;
  int calls = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (++calls == 1) {
      throw switch (kind) {
        'connectionTimeout' => DioException.connectionTimeout(
          timeout: const Duration(seconds: 8),
          requestOptions: options,
        ),
        'socket' => const SocketException(
          'do-not-log',
          osError: OSError('do-not-log', 104),
        ),
        'http_transport' => const HttpException('do-not-log private.invalid'),
        'tls' => const HandshakeException('do-not-log private.invalid'),
        _ => DioException.receiveTimeout(
          timeout: const Duration(seconds: 20),
          requestOptions: options,
        ),
      };
    }
    return ResponseBody.fromBytes(
      [4, 5],
      206,
      headers: {
        'content-type': ['video/mp4'],
        'content-range': ['bytes 4-5/12'],
        'content-length': ['2'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  for (final kind in [
    'receiveTimeout',
    'connectionTimeout',
    'socket',
    'http_transport',
    'tls',
  ]) {
    test(
      'failed headers identify $kind before a repeated range succeeds',
      () async {
        final messages = <String>[];
        final original = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) messages.add(message);
        };
        addTearDown(() => debugPrint = original);
        final adapter = TimeoutThenBody(kind);
        final session = await PlaybackSession.open(
          http: Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 20),
            ),
          )..httpClientAdapter = adapter,
          resourceUri: Uri.parse(
            'https://private.invalid/private-video?secret=do-not-log',
          ),
          mimeType: 'video/mp4',
          headers: const {'Authorization': 'do-not-log-token'},
          authorize: () async {},
          isCurrent: () => true,
          checkUri: (_) {},
        );
        addTearDown(session.close);
        final player = HttpClient();
        addTearDown(() => player.close(force: true));
        for (final expectedStatus in [502, 206]) {
          final request = await player.getUrl(session.uri);
          request.headers.set('range', 'bytes=4-5');
          final response = await request.close();
          expect(response.statusCode, expectedStatus);
          await response.drain<void>();
        }
        expect(adapter.calls, 2);
        if (VideoPlaybackTrace.enabled) {
          expect(
            messages.any(
              (line) =>
                  line.contains('phase=request_error') &&
                  line.contains('kind=$kind') &&
                  line.contains('stage=headers') &&
                  line.contains('request=1'),
            ),
            isTrue,
          );
          expect(
            messages.any(
              (line) =>
                  line.contains('phase=range_from') &&
                  line.contains('kind=bytes') &&
                  line.contains('rangeTo=5') &&
                  line.contains('request=1'),
            ),
            isTrue,
          );
          if (kind == 'socket') {
            expect(
              messages.any(
                (line) =>
                    line.contains('osCode=104') &&
                    line.contains('cause=socket'),
              ),
              isTrue,
            );
          }
          expect(
            messages.any(
              (line) =>
                  line.contains('phase=request') &&
                  line.contains('connectMs=8000') &&
                  line.contains('receiveMs=20000'),
            ),
            isTrue,
          );
          expect(
            messages.any(
              (line) =>
                  line.contains('phase=headers') &&
                  line.contains('status=206') &&
                  line.contains('request=2'),
            ),
            isTrue,
          );
          // Wait for the server's response-close continuation, not just EOF.
          await Future<void>.delayed(Duration.zero);
          expect(
            messages
                .where(
                  (line) =>
                      line.contains('phase=request_end') &&
                      line.contains('request=2'),
                )
                .single,
            contains('kind=forwarded'),
          );
          expect(
            messages
                .where(
                  (line) =>
                      line.contains('phase=request_end') &&
                      line.contains('request=1'),
                )
                .single,
            contains('kind=error'),
          );
        } else {
          expect(
            messages.where((line) => line.contains('[VideoProfile]')),
            isEmpty,
          );
        }
        expect(messages.join('\n'), isNot(contains('private.invalid')));
        expect(messages.join('\n'), isNot(contains('do-not-log')));
        expect(messages.join('\n'), isNot(contains(session.uri.path)));
      },
    );
  }
  for (final hostCloses in [true, false]) {
    test(
      'pending headers distinguish host close=$hostCloses from peer close',
      () async {
        final messages = <String>[];
        final original = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) messages.add(message);
        };
        addTearDown(() => debugPrint = original);
        final adapter = PendingHeaders();
        final session = await PlaybackSession.open(
          http: Dio()..httpClientAdapter = adapter,
          resourceUri: Uri.parse('https://private.invalid/video'),
          mimeType: 'video/mp4',
          headers: const {},
          authorize: () async {},
          isCurrent: () => true,
          checkUri: (_) {},
        );
        addTearDown(session.close);
        final socket = await Socket.connect('127.0.0.1', session.uri.port);
        addTearDown(socket.destroy);
        socket.listen((_) {}, onError: (Object _) {});
        socket.write(
          'GET ${session.uri.path} HTTP/1.1\r\nHost: localhost\r\n\r\n',
        );
        await adapter.started.future.timeout(const Duration(seconds: 2));
        if (hostCloses) {
          await session.close();
        } else {
          socket.destroy();
        }
        await adapter.cancelled.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(Duration.zero);
        if (VideoPlaybackTrace.enabled) {
          final reason = hostCloses ? 'host_closed' : 'peer_closed';
          expect(
            messages.where((line) => line.contains('phase=request_end')).single,
            allOf(contains('kind=$reason'), contains('stage=headers')),
          );
          if (hostCloses) {
            expect(
              messages.where((line) => line.contains('phase=peer_closed')),
              isEmpty,
            );
          }
        } else {
          expect(messages, isEmpty);
        }
      },
    );
  }
}

class PendingHeaders implements HttpClientAdapter {
  final started = Completer<void>();
  final cancelled = Completer<void>();
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    started.complete();
    return cancelFuture!.then((_) {
      cancelled.complete();
      throw DioException.requestCancelled(
        requestOptions: options,
        reason: 'test',
      );
    });
  }

  @override
  void close({bool force = false}) {}
}
