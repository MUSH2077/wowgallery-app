import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/source_store.dart';

class WasmTransport implements HttpClientAdapter {
  final bytes = [0, 97, 115, 109, 1, 0, 0, 0];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async => ResponseBody.fromBytes(
    bytes,
    200,
    headers: {
      'content-type': ['application/wasm'],
    },
  );
  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'compute verifies module digest and passes only bounded computation data',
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
      const instance = SourceInstance(
        id: 'one',
        pluginId: 'sample',
        name: 'One',
      );
      final transport = WasmTransport();
      var executed = false;
      final bridge = SourceHostBridge(
        store,
        http: Dio()..httpClientAdapter = transport,
        platformCall: (_, op, args, __) async {
          executed = true;
          expect(op, 'compute');
          expect(base64Decode(args['moduleBase64'] as String), transport.bytes);
          expect(args.containsKey('credentials'), false);
          return {'result': 42, 'userAgent': 'Test Browser'};
        },
      );
      final manifest = PluginManifest.fromJson({
        'id': 'sample',
        'name': 'Sample',
        'version': '1.0.0',
        'publisher': 'test',
        'sdkMajor': 1,
        'permissions': ['http', 'compute'],
        'domains': ['static.example.test'],
      });
      final args = {
        'kind': 'wasm',
        'url': 'https://static.example.test/module.wasm',
        'sha256': sha256.convert(transport.bytes).toString(),
        'adapter': 'async function(bytes, env, input) { return 42; }',
        'environment': <String, dynamic>{},
        'input': <String, dynamic>{},
      };
      expect(
        await bridge.call(manifest, instance, 'compute', args, CancelToken()),
        {'result': 42, 'userAgent': 'Test Browser'},
      );
      executed = false;
      await expectLater(
        bridge.call(manifest, instance, 'compute', {
          ...args,
          'sha256': '0' * 64,
        }, CancelToken()),
        throwsA(isA<Exception>()),
      );
      expect(executed, false);
      await expectLater(
        bridge.call(manifest, instance, 'compute', {
          ...args,
          'url': 'https://other.example.test/module.wasm',
        }, CancelToken()),
        throwsA(isA<Exception>()),
      );
    },
  );
}
