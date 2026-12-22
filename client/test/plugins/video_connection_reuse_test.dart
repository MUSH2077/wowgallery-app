import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/playback_session.dart';

void main() {
  test(
    'fully consumed ranges reuse the existing upstream TCP connection',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final ports = <int>[];
      server.listen((request) async {
        ports.add(request.connectionInfo!.remotePort);
        final start = ports.length == 1 ? 0 : 4;
        expect(request.headers.value('range'), 'bytes=$start-${start + 3}');
        request.response
          ..statusCode = 206
          ..headers.set('content-type', 'video/mp4')
          ..headers.set('content-range', 'bytes $start-${start + 3}/8')
          ..contentLength = 4
          ..add(List.generate(4, (i) => start + i));
        await request.response.close();
      });
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      final session = await PlaybackSession.open(
        http: dio,
        resourceUri: Uri.parse('http://127.0.0.1:${server.port}/fixture'),
        mimeType: 'video/mp4',
        headers: const {},
        authorize: () async {},
        isCurrent: () => true,
        checkUri: (_) {},
      );
      addTearDown(session.close);
      final player = HttpClient();
      addTearDown(() => player.close(force: true));
      for (final start in [0, 4]) {
        final request = await player.getUrl(session.uri);
        request.headers.set('range', 'bytes=$start-${start + 3}');
        final response = await request.close();
        expect(response.statusCode, 206);
        expect(
          await response.fold<List<int>>(
            [],
            (all, bytes) => all..addAll(bytes),
          ),
          List.generate(4, (i) => start + i),
        );
      }
      expect(ports, hasLength(2));
      expect(
        ports[1],
        ports[0],
        reason:
            'new loopback requests should keep the completed upstream connection pooled',
      );
    },
  );
}
