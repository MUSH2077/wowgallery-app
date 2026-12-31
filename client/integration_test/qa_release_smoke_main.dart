import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:wowgallery/library/creator_update_store.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/creator_update_channel.dart';
import 'package:wowgallery/plugins/engine/js_plugin_engine.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'support/android_platform_probe.dart';

/// Runs inside a second engine with no Activity or UI plugins attached.
@pragma('vm:entry-point')
Future<void> creatorUpdateProbe() async {
  WidgetsFlutterBinding.ensureInitialized();
  const bridge = CreatorUpdateChannel.bridge;
  bridge.setMethodCallHandler((call) async {
    if (call.method != 'check') return false;
    final registry = await openCreatorRegistry(
      await SharedPreferences.getInstance(),
      const FlutterSecureStorage(),
      locale: () => 'en',
      saver: () => false,
      background: true,
    );
    final directory = await getApplicationSupportDirectory();
    final db = HostDatabase.open(
      File('${directory.path}/creator-probe.sqlite'),
    );
    try {
      final signed = await registry.package('webdav');
      final description = await const PluginRuntime().execute(
        source: signed.source,
        request: {'operation': 'describe', 'parameters': {}, 'config': {}},
        host: (op, args) async => throw StateError('Unexpected host call'),
      );
      if (!(jsonMap(description)['operations'] as List).contains('browse')) {
        return false;
      }
      const target = UpdateTarget(
        instance: 'qa',
        scope: 'synthetic',
        creator: 'artist_one',
        binding: 'qa',
        stream: 'works',
        kind: 'indexed',
      );
      final inbox = CreatorUpdateStore(db);
      await inbox.initialize();
      await inbox.revoke('qa');
      await inbox.setRules([target], {target.rule}, () => true);
      for (var version = 0; version < 2; version++) {
        final result = {
          'items': [
            for (var n = version + 2; n > 0; n--)
              {'id': '$n', 'title': 'Item $n', 'type': 'image'},
          ],
        };
        final added = await inbox.accept(
          [target],
          SourcePage.fromJson('qa', jsonMap(result)),
          version: version,
          batch: version,
          now: DateTime.now(),
          background: true,
          visible: (_) => true,
          current: () => true,
        );
        if (added != version) return false;
      }
      return (await inbox.pending()).single.work.id == '3';
    } finally {
      await db.close();
      await registry.disposeCache();
    }
  });
  await bridge.invokeMethod<void>('ready');
}

/// True Release R8 AOT smoke entrypoint for isolated `io.wowgallery.wowgallery.qa`.
/// Verifies production-equivalent R8 + Dart AOT behavior for d4rt stdlib bridging,
/// FlutterSecureStorage (Android Keystore/Tink), WebViewController Pigeon bridge,
/// and WorkManager background isolate execution.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('WowGallery Release QA Smoke'))),
    ),
  );
  final result = <String, Object?>{
    'suite': 'release-smoke',
    'completed': false,
    'd4rtBridge': false,
    'secureStorage': false,
    'webviewInit': false,
    'creatorWorker': false,
    'quickJsBridge': false,
  };
  try {
    const secureStorage = FlutterSecureStorage();
    final registry = await openCreatorRegistry(
      await SharedPreferences.getInstance(),
      secureStorage,
      locale: () => 'en',
      saver: () => false,
      background: false,
    );
    await registry.disposeCache();

    // 1. Verify d4rt stdlib bridging for Dart VM internal classes in Release AOT.
    const loginBridgeProbe = r'''
import 'dart:convert';
Future<dynamic> sourcePlugin(Map request) async {
  final uri = Uri.parse('https://example.invalid/oauth?code=abc_123&state=ok');
  final query = uri.queryParameters;
  final matches = RegExp(r'[a-z0-9_]+').allMatches(uri.path).map((m) => m.group(0)).toList();
  final encoded = base64Url.encode(utf8.encode('${query['code']}:${query['state']}'));
  return {
    'host': uri.host,
    'code': query['code'],
    'matches': matches,
    'encoded': encoded,
  };
}
''';
    final bridgeOut = jsonMap(
      await const PluginRuntime().execute(
        source: loginBridgeProbe,
        request: {'operation': 'probe', 'parameters': {}, 'config': {}},
        host: (op, args) async => throw StateError('Unexpected host call'),
      ),
    );
    result['d4rtBridge'] =
        bridgeOut['host'] == 'example.invalid' &&
        bridgeOut['code'] == 'abc_123' &&
        (bridgeOut['matches'] as List?)?.contains('oauth') == true &&
        bridgeOut['encoded'] == 'YWJjXzEyMzpvaw==';

    // 2. Verify FlutterSecureStorage (Android Keystore + Tink) under R8 shrinking.
    const probeKey = 'qa_release_smoke_secure_storage_probe';
    const probeVal = 'synthetic_token_ok_r8_v1';
    await secureStorage.write(key: probeKey, value: probeVal);
    final readBack = await secureStorage.read(key: probeKey);
    await secureStorage.delete(key: probeKey);
    final afterDelete = await secureStorage.read(key: probeKey);
    result['secureStorage'] = readBack == probeVal && afterDelete == null;

    // 3. Verify WebViewController Pigeon/ProxyApi native bridge under R8 shrinking.
    final webController = WebViewController();
    await webController.setJavaScriptMode(JavaScriptMode.unrestricted);
    result['webviewInit'] = true;

    // 4. Verify WorkManager background isolate under R8 shrinking.
    result['creatorWorker'] = await CreatorUpdateChannel.flag('probe');

    // 5. Verify native QuickJS (libwowgallery_js.so) FFI, async Promise host RPC,
    // and hard deadline timeout enforcement under R8 shrinking.
    final jsTransport = NativeFfiJsTransport();
    var quickJsOk = false;
    if (jsTransport.isAvailable) {
      final probe = jsTransport.evalExpression(
        'JSON.stringify({sum: 20 + 22})',
      );
      final asyncOut = jsonMap(
        await const PluginRuntime(deadline: Duration(seconds: 5)).execute(
          runtime: 'js-0.1',
          source: r'''
export default function createPlugin(host) {
  return {
    async probe() {
      const pair = await Promise.all([
        host.crypto.md5Batch(['a', 'b']),
        hostCall('echo', { v: 7 }),
      ]);
      return { digests: pair[0], echo: pair[1] };
    },
  };
}
''',
          request: {'operation': 'probe'},
          host: (op, args) async {
            if (op == 'crypto' && args['kind'] == 'md5Batch') {
              return {
                'values': [
                  '0cc175b9c0f1b6a831c399e269772661',
                  '92eb5ffee6ae2fec3ad71c777531578f',
                ],
              };
            }
            if (op == 'echo') return {'v': args['v']};
            throw StateError('Unexpected op: $op');
          },
        ),
      );
      var timedOut = false;
      try {
        jsTransport.evalExpression(
          'while (true) {}',
          deadline: const Duration(milliseconds: 250),
        );
      } on PluginExecutionException catch (e) {
        timedOut = e.code == 'timeout';
      }
      quickJsOk =
          probe.hasQuickJs &&
          probe.output == '{"sum":42}' &&
          (asyncOut['digests'] as List?)?.length == 2 &&
          jsonMap(asyncOut['echo'])['v'] == 7 &&
          timedOut;
    }
    result['quickJsBridge'] = quickJsOk;

    result['androidPlatform'] = await checkAndroidPlatform();
    result['completed'] =
        result['d4rtBridge'] == true &&
        result['secureStorage'] == true &&
        result['webviewInit'] == true &&
        result['creatorWorker'] == true &&
        result['quickJsBridge'] == true;
  } catch (error) {
    result['error'] = '${error.runtimeType}: $error';
  }
  // Emit a single deterministic sentinel line on Android logcat tag `flutter:I`.
  // ignore: avoid_print
  print('WOWGALLERY_RELEASE_SMOKE_RESULT:${jsonEncode(result)}');
}
