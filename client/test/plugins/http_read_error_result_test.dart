import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';

class FailedReadAdapter implements HttpClientAdapter {
  FailedReadAdapter({this.httpStatus});
  final int? httpStatus;
  int requests = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    if (httpStatus != null) {
      return ResponseBody.fromString(
        '{}',
        httpStatus!,
        headers: {
          'content-type': ['application/json'],
        },
      );
    }
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.connectionError,
      error: 'sensitive URL/token must not leave the transport',
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'opted-in failed reads return a sanitized failure to the interpreter',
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
      final adapter = FailedReadAdapter();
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
        'domains': ['example.test'],
        'requiredHostCapabilities': ['http.readErrorResult'],
      });
      const instance = SourceInstance(id: 'a', pluginId: 'sample', name: 'A');
      final result = await const PluginRuntime().execute(
        source:
            "Future<dynamic> sourcePlugin(Map request) async => await hostCall('http', {'url':'https://example.test/read', 'readErrorAsResult':true});",
        request: {},
        host: (op, args) =>
            bridge.call(manifest, instance, op, args, CancelToken()),
      );
      expect(result, {
        'status': 0,
        'readError': {'code': 'network'},
      });
      expect(adapter.requests, 1);
      expect('$result', isNot(contains('sensitive')));
      await expectLater(
        bridge.call(manifest, instance, 'http', {
          'url': 'https://example.test/write',
          'method': 'POST',
          'readErrorAsResult': true,
        }, CancelToken()),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(
        adapter.requests,
        1,
        reason: 'A write cannot opt into a read-only failure result',
      );
      final deniedBridge = SourceHostBridge(
        store,
        http: Dio()..httpClientAdapter = FailedReadAdapter(httpStatus: 403),
        platformCall: (_, __, ___, ____) async => null,
      );
      Future<dynamic> denied(
        bool allowHttpErrors,
      ) => const PluginRuntime().execute(
        source:
            "Future<dynamic> sourcePlugin(Map request) async => await hostCall('http', {'url':'https://example.test/read', 'readErrorAsResult':true, 'allowHttpErrors':request['allow']});",
        request: {'allow': allowHttpErrors},
        host: (op, args) =>
            deniedBridge.call(manifest, instance, op, args, CancelToken()),
      );
      await expectLater(
        denied(false),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'permission',
          ),
        ),
      );
      expect((await denied(true) as Map)['status'], 403);
      await expectLater(
        bridge.call(manifest, instance, 'http', {
          'url': 'https://example.test/read',
          'data': {},
          'readErrorAsResult': true,
        }, CancelToken()),
        throwsA(isA<PluginExecutionException>()),
      );
      final legacy = manifest.toJson()..remove('requiredHostCapabilities');
      await expectLater(
        bridge.call(PluginManifest.fromJson(legacy), instance, 'http', {
          'url': 'https://example.test/read',
          'readErrorAsResult': true,
        }, CancelToken()),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(adapter.requests, 1);
      expect(
        await bridge.call(manifest, instance, 'http', {
          'url': 'https://not-granted.test/private',
          'readErrorAsResult': true,
        }, CancelToken()),
        {
          'status': 0,
          'readError': {'code': 'permission'},
        },
      );
      expect(adapter.requests, 1);
      await expectLater(
        bridge.call(manifest, instance, 'http', {
          'url': 'https://example.test/read',
        }, CancelToken()),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'network',
          ),
        ),
      );
      final cancelled = CancelToken()..cancel();
      await expectLater(
        bridge.call(manifest, instance, 'http', {
          'url': 'https://example.test/read',
          'readErrorAsResult': true,
        }, cancelled),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'cancelled',
          ),
        ),
      );
    },
  );
}
