import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';

class RedirectAdapter implements HttpClientAdapter {
  RedirectAdapter({this.location = 'https://cdn.example.test/collect'});
  final String location;
  var count = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    count++;
    return ResponseBody.fromString(
      '',
      307,
      headers: {
        'location': [location],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class CookieResponseAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    '{}',
    200,
    headers: {
      'content-type': ['application/json'],
      'set-cookie': [
        'transport=public; Path=/; Secure; HttpOnly',
        'private=secret; Path=/; Secure',
        'foreign=wrong; Domain=other.test; Path=/',
      ],
    },
  );
  @override
  void close({bool force = false}) {}
}

class XmlResponseAdapter implements HttpClientAdapter {
  XmlResponseAdapter(this.bytes, this.encoding);
  final List<int> bytes;
  final String encoding;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromBytes(
    bytes,
    200,
    headers: {
      'content-type': ['application/xml'],
      'content-encoding': [encoding],
      'content-length': ['${bytes.length}'],
    },
  );

  @override
  void close({bool force = false}) {}
}

void main() {
  test('XML reads bound compressed and decoded DEFLATE bodies', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    final manifest = PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'permissions': ['http'],
      'domains': ['xml.example.test'],
      'requiredHostCapabilities': ['http.xmlRecords'],
    });
    const instance = SourceInstance(id: 'a', pluginId: 'sample', name: 'A');
    Future<Object?> read(List<int> bytes, String encoding, int limit) {
      final bridge = SourceHostBridge(
        store,
        http: Dio()..httpClientAdapter = XmlResponseAdapter(bytes, encoding),
        platformCall: (_, __, ___, ____) async => null,
      );
      return bridge.call(manifest, instance, 'http', {
        'url': 'https://xml.example.test/records',
        'responseType': 'xmlRecords',
        'maxBytes': limit,
      }, CancelToken());
    }

    final plain = utf8.encode('<i><d>弹幕 &amp; 时钟</d></i>');
    final wrapped = ZLibEncoder().convert(plain);
    for (final (bytes, encoding) in [
      (plain, 'identity'),
      (wrapped, 'DEFLATE'),
    ]) {
      final response = await read(bytes, encoding, 256) as Map;
      expect(response['data'], {
        'root': 'i',
        'elements': [
          {'name': 'd', 'attributes': <String, String>{}, 'text': '弹幕 & 时钟'},
        ],
      });
    }

    final rejectContent = throwsA(
      isA<PluginExecutionException>().having(
        (error) => error.code,
        'code',
        'content',
      ),
    );
    await expectLater(
      read(wrapped, 'deflate', wrapped.length - 1),
      rejectContent,
    );
    await expectLater(read([1, 2, 3, 4], 'deflate', 256), rejectContent);
    for (final raw in [true, false]) {
      final compressed = ZLibEncoder(
        raw: raw,
      ).convert(utf8.encode('<i><d>${'x' * 10000}</d></i>'));
      expect(compressed.length, lessThan(256));
      await expectLater(
        read(compressed, 'deflate', 256),
        throwsA(
          isA<PluginExecutionException>().having(
            (error) => error.message,
            'message',
            '网页超过读取大小限制',
          ),
        ),
      );
    }
  });

  test(
    'HTTP cookie capture is opt-in, permission checked and origin bound',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      );
      final bridge = SourceHostBridge(
        store,
        http: Dio()..httpClientAdapter = CookieResponseAdapter(),
        platformCall: (_, __, ___, ____) async => null,
      );
      PluginManifest manifest(List<String> permissions) =>
          PluginManifest.fromJson({
            'id': 'sample',
            'name': 'Sample',
            'version': '1.0.0',
            'sdkMajor': 1,
            'publisher': 'test',
            'permissions': permissions,
            'domains': ['auth.example.test'],
          });
      const instance = SourceInstance(id: 'a', pluginId: 'sample', name: 'A');
      const plain = {
        'url': 'https://auth.example.test/',
        'redirectPolicy': 'reject',
      };
      final requested = {
        ...plain,
        'responseCookieNames': ['transport', 'foreign'],
      };
      final normal =
          await bridge.call(
                manifest(['http']),
                instance,
                'http',
                plain,
                CancelToken(),
              )
              as Map;
      expect(normal.containsKey('cookies'), false);
      await expectLater(
        bridge.call(
          manifest(['http']),
          instance,
          'http',
          requested,
          CancelToken(),
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'permission',
          ),
        ),
      );
      final result =
          await bridge.call(
                manifest(['http', 'auth']),
                instance,
                'http',
                requested,
                CancelToken(),
              )
              as Map;
      expect(result['cookies'], {'transport': 'public'});
      await expectLater(
        bridge.call(manifest(['http', 'auth']), instance, 'http', {
          ...requested,
          'redirectPolicy': 'follow',
        }, CancelToken()),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'query',
          ),
        ),
      );
    },
  );
  test(
    'a mutation refuses same-origin redirects without a second request',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      );
      final adapter = RedirectAdapter(
        location: 'https://auth.example.test/again',
      );
      final bridge = SourceHostBridge(
        store,
        http: Dio()..httpClientAdapter = adapter,
        platformCall: (_, __, ___, ____) async => null,
      );
      final manifest = PluginManifest.fromJson({
        'id': 'sample',
        'name': 'Sample',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': ['http'],
        'domains': ['auth.example.test'],
      });
      await expectLater(
        bridge.call(
          manifest,
          const SourceInstance(id: 'a', pluginId: 'sample', name: 'A'),
          'http',
          {
            'url': 'https://auth.example.test/write',
            'method': 'POST',
            'data': {'id': '3'},
            'redirectPolicy': 'reject',
          },
          CancelToken(),
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'redirect',
          ),
        ),
      );
      expect(adapter.count, 1);
    },
  );
  test('sha256 helper checks permission and bounds input', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    final bridge = SourceHostBridge(
      store,
      platformCall: (_, __, ___, ____) async => null,
    );
    PluginManifest manifest(List<String> permissions) =>
        PluginManifest.fromJson({
          'id': 'sample',
          'name': 'Sample',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': permissions,
        });
    const instance = SourceInstance(id: 'a', pluginId: 'sample', name: 'A');
    expect(
      await bridge.call(manifest(['auth']), instance, 'crypto', {
        'kind': 'sha256',
        'text': 'abc',
      }, CancelToken()),
      {
        'value':
            'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      },
    );
    await expectLater(
      bridge.call(manifest([]), instance, 'crypto', {
        'kind': 'sha256',
        'text': 'abc',
      }, CancelToken()),
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'permission',
        ),
      ),
    );
    await expectLater(
      bridge.call(manifest(['auth']), instance, 'crypto', {
        'kind': 'sha256',
        'text': List.filled(6000, '界').join(),
      }, CancelToken()),
      throwsA(isA<PluginExecutionException>()),
    );
  });
  test(
    'host isolates secrets and refuses credential bodies across origins',
    () async {
      SharedPreferences.setMockInitialValues({});
      final values = <String, String>{};
      final prefs = await SharedPreferences.getInstance();
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (key) async => values[key],
          write: (key, value) async => values[key] = value,
          delete: (key) async => values.remove(key),
        ),
      );
      await store.secrets.write('a', 'accessToken', 'only-a');
      await store.secrets.write('b', 'accessToken', 'only-b');
      final adapter = RedirectAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final bridge = SourceHostBridge(
        store,
        http: dio,
        platformCall: (instance, op, args, cancel) async => null,
      );
      final manifest = PluginManifest.fromJson({
        'id': 'sample',
        'name': 'Sample',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': ['http', 'secrets'],
        'domains': ['auth.example.test', 'cdn.example.test'],
      });
      const instance = SourceInstance(id: 'a', pluginId: 'sample', name: 'A');
      expect(
        await bridge.call(manifest, instance, 'credentials', {}, CancelToken()),
        {'accessToken': 'only-a'},
      );
      await expectLater(
        bridge.request(manifest, instance, {
          'url': 'https://auth.example.test/token',
          'method': 'POST',
          'data': {'refresh_token': 'fixture'},
        }, CancelToken()),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(adapter.count, 1);
      expect(
        () =>
            bridge.checkUri(manifest, instance, Uri.parse('https://evil.test')),
        throwsA(isA<PluginExecutionException>()),
      );
    },
  );

  test(
    'crypto supports md5Batch, hmacSha256 RFC 4231 vector and randomHex',
    () async {
      SharedPreferences.setMockInitialValues({});
      final values = <String, String>{};
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (key) async => values[key],
          write: (key, value) async => values[key] = value,
          delete: (key) async => values.remove(key),
        ),
      );
      final bridge = SourceHostBridge(
        store,
        http: Dio(),
        platformCall: (instance, op, args, cancel) async => null,
      );
      final manifest = PluginManifest.fromJson({
        'id': 'sample',
        'name': 'Sample',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': ['auth'],
        'domains': [],
      });
      const instance = SourceInstance(id: 'a', pluginId: 'sample', name: 'A');

      // RFC 4231 test case 2: key="Jefe", data="what do ya want for nothing?"
      final mac =
          await bridge.call(manifest, instance, 'crypto', {
                'kind': 'hmacSha256',
                'key': 'Jefe',
                'message': 'what do ya want for nothing?',
              }, CancelToken())
              as Map;
      expect(
        mac['value'],
        '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
      );

      final batch =
          await bridge.call(manifest, instance, 'crypto', {
                'kind': 'md5Batch',
                'texts': ['a', 'b', 'abc'],
              }, CancelToken())
              as Map;
      expect(batch['values'], [
        '0cc175b9c0f1b6a831c399e269772661',
        '92eb5ffee6ae2fec3ad71c777531578f',
        '900150983cd24fb0d6963f7d28e17f72',
      ]);

      await expectLater(
        bridge.call(manifest, instance, 'crypto', {
          'kind': 'md5Batch',
          'texts': List.filled(1001, 'x'),
        }, CancelToken()),
        throwsA(isA<PluginExecutionException>()),
      );

      final r1 =
          await bridge.call(manifest, instance, 'crypto', {
                'kind': 'randomHex',
                'bytes': 16,
              }, CancelToken())
              as Map;
      final r2 =
          await bridge.call(manifest, instance, 'crypto', {
                'kind': 'randomHex',
                'bytes': 16,
              }, CancelToken())
              as Map;
      expect(r1['value'], matches(r'^[0-9a-f]{32}$'));
      expect(r1['value'], isNot(r2['value']));

      // Invalid key length must not echo key contents.
      await expectLater(
        bridge.call(manifest, instance, 'crypto', {
          'kind': 'hmacSha256',
          'key': 'S' * 4097,
          'message': 'm',
        }, CancelToken()),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.message,
            'message',
            isNot(contains('SSSS')),
          ),
        ),
      );
    },
  );
}
