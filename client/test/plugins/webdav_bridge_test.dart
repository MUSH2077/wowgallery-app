import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  test(
    'WebDAV Chinese directories keep decoded references and encode only at HTTP boundaries',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String>[];
      server.listen((request) async {
        requests.add(request.uri.toString());
        request.response.statusCode = 207;
        request.response.headers.contentType = ContentType(
          'application',
          'xml',
        );
        request.response.write(
          '''<d:multistatus xmlns:d="DAV:"><d:response><d:href>/%E5%9B%BE%E5%BA%93/</d:href><d:propstat><d:status>HTTP/1.1 200 OK</d:status><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response><d:response><d:href>/%E5%9B%BE%E5%BA%93/%E5%9B%BE%E7%89%87.gif</d:href><d:propstat><d:status>HTTP/1.1 200 OK</d:status><d:prop><d:resourcetype/><d:getcontentlength>6</d:getcontentlength><d:getcontenttype>application/octet-stream</d:getcontenttype></d:prop></d:propstat></d:response></d:multistatus>''',
        );
        await request.response.close();
      });
      SharedPreferences.setMockInitialValues({});
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (key, value) async {},
          delete: (_) async {},
        ),
      );
      final bridge = PlatformSourceBridge(store);
      final instance = SourceInstance(
        id: 'webdav.test',
        pluginId: 'webdav',
        name: 'DAV',
        config: {
          'baseUrl': 'http://127.0.0.1:${server.port}',
          'rootPath': '/图库',
        },
      );
      final data = jsonMap(
        await bridge.call(instance, 'webdav', {
          'action': 'list',
        }, CancelToken()),
      );
      final item = jsonMaps(data['items']).single;
      expect(item['id'], '/图库/图片.gif');
      expect(jsonMaps(item['assets']).single['mimeType'], 'image/gif');
      expect(requests.single, '/%E5%9B%BE%E5%BA%93/');
      expect(
        guardedWebDavPath('${item['id']}', '/图库'),
        '/%E5%9B%BE%E5%BA%93/%E5%9B%BE%E7%89%87.gif',
      );
      expect(
        () => guardedDirectoryChild('/图库', '../file.gif'),
        throwsException,
      );
    },
  );
}
