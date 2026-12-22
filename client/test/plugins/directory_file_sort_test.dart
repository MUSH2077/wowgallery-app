import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/source_store.dart';

Future<(PlatformSourceBridge, SourceInstance)> directory(
  List<String> names,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    expect(request.method, 'PROPFIND');
    request.response.statusCode = 207;
    request.response.headers.contentType = ContentType('application', 'xml');
    request.response.write('''<d:multistatus xmlns:d="DAV:">
      <d:response><d:href>/</d:href><d:propstat><d:status>HTTP/1.1 200 OK</d:status><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
      ${names.map((name) => '<d:response><d:href>/${Uri.encodeComponent(name)}</d:href><d:propstat><d:status>HTTP/1.1 200 OK</d:status><d:prop><d:resourcetype/><d:getcontenttype>image/jpeg</d:getcontenttype></d:prop></d:propstat></d:response>').join()}
    </d:multistatus>''');
    await request.response.close();
  });
  SharedPreferences.setMockInitialValues({});
  final store = SourceStore(
    await SharedPreferences.getInstance(),
    SourceSecrets(
      read: (_) async => null,
      write: (_, __) async {},
      delete: (_) async {},
    ),
  );
  return (
    PlatformSourceBridge(store),
    SourceInstance(
      id: 'dav.sort',
      pluginId: 'webdav',
      name: 'Test files',
      config: {'baseUrl': 'http://127.0.0.1:${server.port}', 'rootPath': '/'},
    ),
  );
}

void main() {
  test('natural directory order compares numeric filename fragments', () async {
    final (bridge, source) = await directory(['10.jpg', '2.jpg', '1.jpg']);
    final page = jsonMap(
      await bridge.call(source, 'webdav', {
        'action': 'list',
        'sort': 'natural',
      }, CancelToken()),
    );
    expect(jsonMaps(page['items']).map((item) => item['title']), [
      '1.jpg',
      '2.jpg',
      '10.jpg',
    ]);
  });

  test('existing name order stays the default', () async {
    final (bridge, source) = await directory(['10.jpg', '2.jpg', '1.jpg']);
    final page = jsonMap(
      await bridge.call(source, 'webdav', {'action': 'list'}, CancelToken()),
    );
    expect(jsonMaps(page['items']).map((item) => item['title']), [
      '1.jpg',
      '10.jpg',
      '2.jpg',
    ]);
  });

  test(
    'natural search pages have no gaps and do not read file contents',
    () async {
      final (bridge, source) = await directory([
        for (var i = 125; i > 0; i--) '图$i.jpg',
        'excluded.txt',
        'other.jpg',
      ]);
      final titles = <String>[];
      Object? cursor;
      var pages = 0;
      do {
        final page = jsonMap(
          await bridge.call(source, 'webdav', {
            'query': '图',
            'sort': 'natural',
            if (cursor != null) 'cursor': cursor,
          }, CancelToken()),
        );
        titles.addAll(
          jsonMaps(page['items']).map((item) => '${item['title']}'),
        );
        cursor = page['cursor'];
        expect(++pages, lessThanOrEqualTo(3));
      } while (cursor != null);
      expect(titles, [for (var i = 1; i <= 125; i++) '图$i.jpg']);
      expect(titles.toSet(), hasLength(125));
    },
  );

  test('natural descending sorts the whole directory before paging', () async {
    final (bridge, source) = await directory(
      List.generate(65, (i) => '${i + 1}.jpg'),
    );
    Future<Map<String, dynamic>> read([Object? cursor]) async => jsonMap(
      await bridge.call(source, 'webdav', {
        'action': 'list',
        'sort': 'natural_desc',
        if (cursor != null) 'cursor': cursor,
      }, CancelToken()),
    );
    final first = await read();
    expect(jsonMaps(first['items']).map((item) => item['title']), [
      for (var i = 65; i >= 6; i--) '$i.jpg',
    ]);
    final last = await read(first['cursor']);
    expect(jsonMaps(last['items']).map((item) => item['title']), [
      '5.jpg',
      '4.jpg',
      '3.jpg',
      '2.jpg',
      '1.jpg',
    ]);
    expect(last['cursor'], isNull);
  });
}
