import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/source_script_cache.dart';

class ScriptAdapter implements HttpClientAdapter {
  ScriptAdapter({
    this.control = 'public, max-age=3600',
    this.type = 'application/javascript',
    this.age = '0',
    this.cookie = false,
    this.vary,
  });
  final String control, type, age;
  final bool cookie;
  final String? vary;
  int count = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    count++;
    return ResponseBody.fromString(
      'const publicBundle = 1;',
      200,
      headers: {
        'content-type': [type],
        'cache-control': [control],
        'age': [age],
        if (cookie) 'set-cookie': ['fixture=1'],
        if (vary != null) 'vary': [vary!],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class RevalidationAdapter implements HttpClientAdapter {
  RevalidationAdapter({this.vary = '*', this.cookie = false, this.control});
  final String? vary, control;
  final bool cookie;
  int count = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    count++;
    return ResponseBody.fromString(
      count == 3 ? 'fresh' : 'original',
      count == 2 ? 304 : 200,
      headers: {
        'content-type': ['application/javascript'],
        'cache-control': [
          count == 2 && control != null
              ? control!
              : 'public, max-age=${count == 1 ? 0 : 3600}',
        ],
        'etag': ['"bundle"'],
        if (count == 2 && vary != null) 'vary': [vary!],
        if (count == 2 && cookie) 'set-cookie': ['fixture=1'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'anonymous immutable scripts without public are reused while fresh',
    () async {
      final adapter = ScriptAdapter(
        control: 'max-age=31536000, immutable',
        vary: 'origin, Accept-Encoding',
      );
      final dio = Dio()..httpClientAdapter = adapter;
      dio.interceptors.add(SourceScriptCache());
      for (var n = 0; n < 2; n++) {
        final response = await dio.get<String>(
          'https://cdn.example.test/main.js',
          options: Options(
            responseType: ResponseType.plain,
            extra: {SourceScriptCache.scopeKey: 'instance'},
          ),
        );
        expect(response.data, 'const publicBundle = 1;');
      }
      expect(
        adapter.count,
        1,
        reason: 'current CDN max-age authorizes anonymous reuse',
      );
    },
  );
  for (final adapter in [
    RevalidationAdapter(),
    RevalidationAdapter(vary: 'Cookie'),
    RevalidationAdapter(vary: null, cookie: true),
    RevalidationAdapter(vary: null, control: 'private, max-age=3600'),
  ]) {
    test(
      'unsafe revalidation is not renewed: ${adapter.vary}/${adapter.cookie}/${adapter.control}',
      () async {
        final dio = Dio()..httpClientAdapter = adapter;
        dio.interceptors.add(SourceScriptCache());
        Future<Response<String>> read() => dio.get<String>(
          'https://cdn.example.test/main.js',
          options: Options(
            responseType: ResponseType.plain,
            validateStatus: (status) => status == 200 || status == 304,
            extra: {SourceScriptCache.scopeKey: 'instance'},
          ),
        );
        await read();
        await read();
        final third = await read();
        expect(adapter.count, 3);
        expect(third.data, 'fresh');
      },
    );
  }
  test('a safe 304 renews only the public script', () async {
    final adapter = RevalidationAdapter(vary: 'Origin, Accept-Encoding');
    final dio = Dio()..httpClientAdapter = adapter;
    dio.interceptors.add(SourceScriptCache());
    for (var n = 0; n < 3; n++) {
      final response = await dio.get<String>(
        'https://cdn.example.test/main.js',
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (status) => status == 200 || status == 304,
          extra: {SourceScriptCache.scopeKey: 'instance'},
        ),
      );
      expect(response.data, 'original');
    }
    expect(adapter.count, 2);
  });
  test(
    'fresh public scripts are reused, but permissions and instance scope remain checked',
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
      // Matches the public bundle headers observed on the device.
      final adapter = ScriptAdapter(
        control: 'public, max-age=31536000',
        age: '24019',
        vary: 'origin, accept-encoding',
      );
      final bridge = SourceHostBridge(
        store,
        http: Dio()..httpClientAdapter = adapter,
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
            'domains': ['cdn.example.test'],
          });
      const a = SourceInstance(id: 'a', pluginId: 'sample', name: 'A');
      Future<Object?> read(
        SourceInstance instance, [
        Map<String, dynamic> extra = const {},
      ]) => bridge.call(manifest(['http']), instance, 'http', {
        'url': 'https://cdn.example.test/main.abc.js',
        ...extra,
      }, CancelToken());
      expect(await read(a), await read(a));
      expect(
        adapter.count,
        1,
        reason:
            'a warm public bundle must not delay playback with a repeat download',
      );
      await read(
        a.copyWith(navigation: {'destination': 'following', 'offset': 300.0}),
      );
      expect(
        adapter.count,
        1,
        reason: 'column switching must not discard a fresh public bundle',
      );
      await expectLater(
        bridge.call(manifest([]), a, 'http', {
          'url': 'https://cdn.example.test/main.abc.js',
        }, CancelToken()),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'permission',
          ),
        ),
      );
      await read(const SourceInstance(id: 'b', pluginId: 'sample', name: 'B'));
      await read(a.copyWith(config: {'baseUrl': 'https://other.example.test'}));
      expect(adapter.count, 3);
      await read(a, {
        'headers': {'Cookie': 'fixture'},
      });
      await read(a, {
        'headers': {'Cookie': 'fixture'},
      });
      await read(a, {
        'method': 'POST',
        'data': {'write': true},
      });
      expect(
        adapter.count,
        6,
        reason: 'authenticated reads and writes are always live',
      );
      final cancelled = CancelToken()..cancel();
      await expectLater(
        bridge.call(manifest(['http']), a, 'http', {
          'url': 'https://cdn.example.test/main.abc.js',
        }, cancelled),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'cancelled',
          ),
        ),
      );
      expect(adapter.count, 6);
    },
  );
  for (final adapter in [
    ScriptAdapter(control: 'private, max-age=3600'),
    ScriptAdapter(control: 'private="set-cookie", max-age=3600, immutable'),
    ScriptAdapter(control: 'immutable'),
    ScriptAdapter(control: 'public, max-age=3600, no-store'),
    ScriptAdapter(control: 'public, max-age=3600, no-cache'),
    ScriptAdapter(control: 'public, max-age=0'),
    ScriptAdapter(age: '7200'),
    ScriptAdapter(type: 'text/html'),
    ScriptAdapter(cookie: true),
    ScriptAdapter(vary: '*'),
    ScriptAdapter(vary: 'Cookie'),
    ScriptAdapter(vary: 'Accept-Language'),
  ]) {
    test(
      'unsafe or stale script remains live: ${adapter.control}/${adapter.type}/${adapter.age}/${adapter.cookie}/${adapter.vary}',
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
          'domains': ['cdn.example.test'],
        });
        for (var n = 0; n < 2; n++) {
          await bridge.call(
            manifest,
            const SourceInstance(id: 'a', pluginId: 'sample', name: 'A'),
            'http',
            {'url': 'https://cdn.example.test/main.abc.js'},
            CancelToken(),
          );
        }
        expect(adapter.count, 2);
      },
    );
  }
}
