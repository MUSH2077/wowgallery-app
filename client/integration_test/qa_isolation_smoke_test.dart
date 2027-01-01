import '../test/support/plugin_removal_flow.dart';
import 'dart:io';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:wowgallery/library/creator_update_store.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/creator_update_channel.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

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
      // Feed two synthetic snapshots. Only the third item is new.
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
        if (added != version) {
          debugPrint('QA worker pass $version inserted $added rows');
          return false;
        }
      }
      return (await inbox.pending()).single.work.id == '3';
    } finally {
      await db.close();
      await registry.disposeCache();
    }
  });
  await bridge.invokeMethod<void>('ready');
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('isolated driver connects and completes without production data', (
    tester,
  ) async {
    var count = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, update) {
            return Scaffold(
              appBar: AppBar(title: const Text('WowGallery QA')),
              body: Center(child: Text('QA $count')),
              floatingActionButton: FloatingActionButton(
                onPressed: () => update(() => count++),
                child: const Icon(Icons.add),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byIcon(Icons.add).hitTestable(),
      findsOneWidget,
      reason: 'The isolated QA page must be laid out before its first tap',
    );
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();
    expect(find.text('QA 1'), findsOneWidget);
    final checks = await tester.runAsync(() async {
      // Activate the bundled revision in the isolated foreground app first.
      // The headless engine must not replace an older installation itself.
      const secureStorage = FlutterSecureStorage();
      final registry = await openCreatorRegistry(
        await SharedPreferences.getInstance(),
        secureStorage,
        locale: () => 'en',
        saver: () => false,
        background: false,
      );
      await registry.disposeCache();

      // Verify d4rt stdlib bridging for internal VM types (_SimpleUri,
      // _RegExp/_AllMatchesIterable, _Uint8ArrayView, _CompactLinkedHashMap)
      // used by OAuth/PKCE and cookie/QR login plugins in AOT builds.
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
      final d4rtBridgeOk =
          bridgeOut['host'] == 'example.invalid' &&
          bridgeOut['code'] == 'abc_123' &&
          (bridgeOut['matches'] as List?)?.contains('oauth') == true &&
          bridgeOut['encoded'] == 'YWJjXzEyMzpvaw==';

      // Verify Android Keystore / Tink encrypted storage round-trip in the
      // isolated .qa package (catches R8 stripping of flutter_secure_storage).
      const probeKey = 'qa_smoke_secure_storage_probe';
      const probeVal = 'synthetic_token_ok_v1';
      await secureStorage.write(key: probeKey, value: probeVal);
      final readBack = await secureStorage.read(key: probeKey);
      await secureStorage.delete(key: probeKey);
      final afterDelete = await secureStorage.read(key: probeKey);
      final secureStorageOk = readBack == probeVal && afterDelete == null;

      // Verify WebViewController native bridge instantiation (catches R8
      // stripping of webview_flutter_android Pigeon/ProxyApi classes).
      final webController = WebViewController();
      await webController.setJavaScriptMode(JavaScriptMode.unrestricted);
      final webviewInitOk = true;

      final workerOk = await CreatorUpdateChannel.flag('probe');
      return {
        'worker': workerOk,
        'd4rtBridge': d4rtBridgeOk,
        'secureStorage': secureStorageOk,
        'webviewInit': webviewInitOk,
      };
    });
    final success = checks?['worker'] == true;
    final d4rtBridge = checks?['d4rtBridge'] == true;
    final secureStorageOk = checks?['secureStorage'] == true;
    final webviewInit = checks?['webviewInit'] == true;
    expect(
      d4rtBridge,
      isTrue,
      reason:
          'd4rt runtime must bridge Uri/RegExp/utf8/base64Url in AOT builds',
    );
    expect(
      secureStorageOk,
      isTrue,
      reason:
          'FlutterSecureStorage must round-trip encrypted values in isolated QA',
    );
    expect(
      webviewInit,
      isTrue,
      reason: 'WebViewController native Pigeon bridge must initialize cleanly',
    );
    expect(
      success,
      isTrue,
      reason:
          'WorkManager must load a signed plugin and write an isolated SQLite row',
    );
    await checkPluginRemovalFlow(tester, deleteSettings: false);
    binding.reportData = {
      'suite': 'qa-isolation',
      'pluginRemoval': true,
      'completed': true,
      'creatorWorker': success,
      'd4rtBridge': d4rtBridge,
      'secureStorage': secureStorageOk,
      'webviewInit': webviewInit,
    };
  });
}
