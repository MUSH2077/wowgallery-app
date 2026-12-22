import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/playback_session.dart';

void main() {
  test(
    'revoking access as headers arrive cancels the unconsumed body',
    () async {
      var current = true;
      final adapter = StalledVideoAdapter(() => current = false);
      final session = await PlaybackSession.open(
        http: Dio()..httpClientAdapter = adapter,
        resourceUri: Uri.parse('https://media.example/video'),
        mimeType: 'video/mp4',
        headers: const {},
        authorize: () async {},
        isCurrent: () => current,
        checkUri: (_) {},
      );
      addTearDown(session.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(session.uri)).close();
      await response.drain<void>();
      expect(response.statusCode, 403);
      await adapter.cancelled.future.timeout(const Duration(seconds: 2));
    },
  );
  test(
    'closing during an upstream body stall cancels without another chunk',
    () async {
      final adapter = StalledVideoAdapter();
      final session = await PlaybackSession.open(
        http: Dio(BaseOptions(receiveTimeout: const Duration(seconds: 20)))
          ..httpClientAdapter = adapter,
        resourceUri: Uri.parse('https://media.example/video'),
        mimeType: 'video/mp4',
        headers: const {},
        authorize: () async {},
        isCurrent: () => true,
        checkUri: (_) {},
      );
      addTearDown(session.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(session.uri)).close();
      final first = Completer<void>();
      response.listen((_) {
        if (!first.isCompleted) first.complete();
      }, onError: (Object _) {});
      await first.future.timeout(const Duration(seconds: 2));
      client.close(force: true);
      await adapter.cancelled.future.timeout(const Duration(seconds: 2));
    },
  );
  test('preview backpressure pauses upstream and close cancels it', () async {
    final adapter = PausableVideoAdapter();
    final session =
        await PlaybackSession.open(
            http: Dio()..httpClientAdapter = adapter,
            resourceUri: Uri.parse('https://media.example/video'),
            mimeType: 'video/mp4',
            headers: const {},
            authorize: () async {},
            isCurrent: () => true,
            checkUri: (_) {},
          )
          ..setPreloading(true);
    addTearDown(session.close);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final response = await (await client.getUrl(session.uri)).close();
    final reached = Completer<void>();
    var received = 0;
    response.listen((chunk) {
      received += chunk.length;
      if (received >= PlaybackSession.previewByteLimit &&
          !reached.isCompleted) {
        reached.complete();
      }
    }, onError: (Object _) {});
    await reached.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      adapter.produced,
      lessThanOrEqualTo(PlaybackSession.previewByteLimit + 131072),
    );
    expect(adapter.paused, isTrue);
    await session.close();
    await adapter.cancelled.future.timeout(const Duration(seconds: 2));
  });

  test(
    'preview byte budget holds the stream and play resumes without reopening',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      var requests = 0;
      final total = PlaybackSession.previewByteLimit + 65536;
      upstream.listen((request) async {
        requests++;
        request.response.headers.set('content-type', 'video/mp4');
        request.response.contentLength = total;
        for (var n = 0; n < total ~/ 65536; n++) {
          request.response.add(List.filled(65536, 7));
          await request.response.flush();
        }
        await request.response.close();
      });
      final session =
          await PlaybackSession.open(
              http: Dio(),
              resourceUri: Uri.parse('http://127.0.0.1:${upstream.port}/video'),
              mimeType: 'video/mp4',
              headers: const {},
              authorize: () async {},
              isCurrent: () => true,
              checkUri: (_) {},
            )
            ..setPreloading(true);
      addTearDown(session.close);
      final player = HttpClient();
      addTearDown(() => player.close(force: true));
      final response = await (await player.getUrl(session.uri)).close();
      final reached = Completer<void>(), done = Completer<void>();
      var bytes = 0;
      response.listen((chunk) {
        bytes += chunk.length;
        if (bytes >= PlaybackSession.previewByteLimit && !reached.isCompleted) {
          reached.complete();
        }
      }, onDone: done.complete);
      await reached.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(bytes, PlaybackSession.previewByteLimit);
      expect(done.isCompleted, isFalse);
      session.setPreloading(false);
      await done.future.timeout(const Duration(seconds: 5));
      expect(bytes, total);
      expect(requests, 1);
    },
  );
  test('player receives bytes before the upstream file has finished', () async {
    final tail = Completer<void>();
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    upstream.listen((request) async {
      request.response
        ..headers.set('content-type', 'video/webm')
        ..contentLength = 65536
        ..add(List<int>.filled(32768, 1));
      await request.response.flush();
      await tail.future;
      request.response.add(List<int>.filled(32768, 2));
      await request.response.close();
    });
    final session = await PlaybackSession.open(
      http: Dio(),
      resourceUri: Uri.parse('http://127.0.0.1:${upstream.port}/video'),
      mimeType: 'video/webm',
      headers: const {},
      authorize: () async {},
      isCurrent: () => true,
      checkUri: (_) {},
    );
    addTearDown(session.close);
    final player = HttpClient();
    addTearDown(() => player.close(force: true));
    final response = await (await player.getUrl(session.uri)).close();
    final first = Completer<List<int>>();
    final bytes = <int>[];
    final done = Completer<void>();
    response.listen((chunk) {
      bytes.addAll(chunk);
      if (!first.isCompleted) first.complete(chunk);
    }, onDone: done.complete);
    expect(await first.future.timeout(const Duration(seconds: 2)), isNotEmpty);
    expect(tail.isCompleted, false);
    tail.complete();
    await done.future;
    expect(bytes.length, 65536);
    expect(bytes.first, 1);
    expect(bytes.last, 2);
  });
  test('duplicate Range headers are rejected without an async failure', () async {
    final session = await PlaybackSession.open(
      http: Dio(),
      resourceUri: Uri.parse('http://127.0.0.1:1/video'),
      mimeType: 'video/mp4',
      headers: const {},
      authorize: () async {},
      isCurrent: () => true,
      checkUri: (_) {},
    );
    addTearDown(session.close);
    final player = await Socket.connect('127.0.0.1', session.uri.port);
    player.write(
      'GET ${session.uri.path} HTTP/1.1\r\nHost: localhost\r\nRange: bytes=0-1\r\nRange: bytes=4-5\r\nConnection: close\r\n\r\n',
    );
    final response = await player
        .cast<List<int>>()
        .transform(utf8.decoder)
        .join();
    expect(response, startsWith('HTTP/1.1 416'));
    player.destroy();
  });

  test(
    'redirect checks every target and strips cross-origin credentials',
    () async {
      final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => target.close(force: true));
      addTearDown(() => upstream.close(force: true));
      target.listen((request) async {
        expect(request.headers.value('authorization'), isNull);
        expect(request.headers.value('cookie'), isNull);
        expect(request.headers.value('x-csrf-token'), isNull);
        request.response
          ..headers.set('content-type', 'video/mp4')
          ..contentLength = 1
          ..add([9]);
        await request.response.close();
      });
      upstream.listen((request) async {
        request.response
          ..statusCode = 302
          ..headers.set('location', 'http://127.0.0.1:${target.port}/video');
        await request.response.close();
      });
      final checked = <int>{};
      final session = await PlaybackSession.open(
        http: Dio(),
        resourceUri: Uri.parse('http://127.0.0.1:${upstream.port}/video'),
        mimeType: 'video/mp4',
        headers: const {
          'Authorization': 'synthetic',
          'Cookie': 'synthetic',
          'x-csrf-token': 'synthetic',
        },
        authorize: () async {},
        isCurrent: () => true,
        checkUri: (uri) => checked.add(uri.port),
      );
      addTearDown(session.close);
      final player = HttpClient();
      addTearDown(() => player.close(force: true));
      final response = await (await player.getUrl(session.uri)).close();
      expect(await response.fold<List<int>>([], (a, b) => a..addAll(b)), [9]);
      expect(checked, {upstream.port, target.port});
    },
  );

  test(
    'closing the player while waiting for headers cancels upstream',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      final started = Completer<void>(), cancelled = Completer<void>();
      upstream.listen((request) {
        started.complete();
      });
      final http = Dio();
      http.httpClientAdapter = CancellationAdapter(
        http.httpClientAdapter,
        cancelled,
      );
      final session = await PlaybackSession.open(
        http: http,
        resourceUri: Uri.parse('http://127.0.0.1:${upstream.port}/video'),
        mimeType: 'video/mp4',
        headers: const {},
        authorize: () async {},
        isCurrent: () => true,
        checkUri: (_) {},
      );
      addTearDown(session.close);
      final player = await Socket.connect('127.0.0.1', session.uri.port);
      player.write(
        'GET ${session.uri.path} HTTP/1.1\r\nHost: localhost\r\n\r\n',
      );
      await player.flush();
      await started.future;
      player.destroy();
      await cancelled.future.timeout(const Duration(seconds: 3));
    },
  );

  test(
    'revoked access and arbitrary player methods never reach the source',
    () async {
      var current = true, reads = 0;
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((request) async {
        reads++;
        await request.response.close();
      });
      final session = await PlaybackSession.open(
        http: Dio(),
        resourceUri: Uri.parse('http://127.0.0.1:${upstream.port}/video'),
        mimeType: 'video/mp4',
        headers: const {},
        authorize: () async {},
        isCurrent: () => current,
        checkUri: (_) {},
      );
      addTearDown(session.close);
      final player = HttpClient();
      addTearDown(() => player.close(force: true));
      final post = await player.postUrl(session.uri);
      expect((await post.close()).statusCode, 405);
      final multi = await player.getUrl(session.uri);
      multi.headers.set('range', 'bytes=0-1,4-5');
      expect((await multi.close()).statusCode, 416);
      final unknown = await player.getUrl(
        session.uri.replace(query: 'url=https://example.com'),
      );
      expect((await unknown.close()).statusCode, 404);
      current = false;
      final revoked = await player.getUrl(session.uri);
      expect((await revoked.close()).statusCode, 403);
      expect(session.errorCode, 'auth_changed');
      expect(reads, 0);
    },
  );

  test(
    'source ignoring Range stays a 200 response and cannot claim seeking',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((request) async {
        request.response
          ..headers.set('content-type', 'video/webm')
          ..contentLength = 3
          ..add([1, 2, 3]);
        await request.response.close();
      });
      final session = await PlaybackSession.open(
        http: Dio(),
        resourceUri: Uri.parse('http://127.0.0.1:${upstream.port}/video'),
        mimeType: 'video/webm',
        headers: const {},
        authorize: () async {},
        isCurrent: () => true,
        checkUri: (_) {},
      );
      addTearDown(session.close);
      final player = HttpClient();
      addTearDown(() => player.close(force: true));
      final request = await player.getUrl(session.uri);
      request.headers.set('range', 'bytes=1-2');
      final response = await request.close();
      expect(response.statusCode, 200);
      await response.drain<void>();
      expect(session.seekable, false);
    },
  );

  test(
    'player can read a byte range without downloading the whole video',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((request) async {
        expect(request.headers.value('range'), 'bytes=4-7');
        request.response
          ..statusCode = 206
          ..headers.set('content-type', 'video/mp4')
          ..headers.set('content-range', 'bytes 4-7/12')
          ..contentLength = 4
          ..add([4, 5, 6, 7]);
        await request.response.close();
      });
      final session = await PlaybackSession.open(
        http: Dio(),
        resourceUri: Uri.parse('http://127.0.0.1:${upstream.port}/video'),
        mimeType: 'video/mp4',
        headers: const {},
        authorize: () async {},
        isCurrent: () => true,
        checkUri: (_) {},
      );
      addTearDown(session.close);
      final player = HttpClient();
      addTearDown(() => player.close(force: true));
      final request = await player.getUrl(session.uri);
      request.headers.set('range', 'bytes=4-7');
      final response = await request.close();
      expect(response.statusCode, 206);
      expect(response.headers.value('content-range'), 'bytes 4-7/12');
      expect(
        await response.fold<List<int>>(
          [],
          (bytes, chunk) => bytes..addAll(chunk),
        ),
        [4, 5, 6, 7],
      );
    },
  );
}

class StalledVideoAdapter implements HttpClientAdapter {
  StalledVideoAdapter([this.onHeaders]);
  final void Function()? onHeaders;
  final cancelled = Completer<void>();
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    late StreamController<Uint8List> source;
    source = StreamController<Uint8List>(
      onListen: () => source.add(Uint8List(65536)),
      onCancel: () {
        if (!cancelled.isCompleted) cancelled.complete();
      },
    );
    onHeaders?.call();
    return ResponseBody(
      source.stream,
      200,
      headers: {
        'content-type': ['video/mp4'],
        'content-length': ['33554432'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class PausableVideoAdapter implements HttpClientAdapter {
  int produced = 0;
  bool paused = false;
  final cancelled = Completer<void>();
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    Timer? timer;
    late StreamController<Uint8List> source;
    void run() {
      paused = false;
      timer = Timer.periodic(const Duration(microseconds: 1), (_) {
        produced += 65536;
        source.add(Uint8List(65536));
        if (produced >= 32 * 1024 * 1024) {
          timer?.cancel();
          source.close();
        }
      });
    }

    source = StreamController<Uint8List>(
      onListen: run,
      onPause: () {
        paused = true;
        timer?.cancel();
      },
      onResume: run,
      onCancel: () {
        timer?.cancel();
        if (!cancelled.isCompleted) cancelled.complete();
      },
    );
    return ResponseBody(
      source.stream,
      200,
      headers: {
        'content-type': ['video/mp4'],
        'content-length': ['33554432'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class CancellationAdapter implements HttpClientAdapter {
  CancellationAdapter(this.delegate, this.cancelled);
  final HttpClientAdapter delegate;
  final Completer<void> cancelled;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) {
    cancelFuture?.then((_) {
      if (!cancelled.isCompleted) cancelled.complete();
    });
    return delegate.fetch(options, stream, cancelFuture);
  }

  @override
  void close({bool force = false}) => delegate.close(force: force);
}
