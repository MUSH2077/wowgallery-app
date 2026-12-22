import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_native_process_identity.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.wowgallery.wowgallery/local_storage');
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('reads only the fixed host method with no arguments', () async {
    final calls = <MethodCall>[];
    final stamp = 'a1' * 32;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return {'schema': 1, 'stamp': stamp};
        });
    expect((await HostNativeProcessIdentity.read()).stamp, stamp);
    expect(calls.single.method, 'getHostProcessIdentity');
    expect(calls.single.arguments, isNull);
  });

  test('does not cache a Dart or FlutterEngine identity', () async {
    var reads = 0;
    final replies = ['ab' * 32, 'ab' * 32, 'cd' * 32];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (_) async => {'schema': 1, 'stamp': replies[reads++]},
        );
    expect((await HostNativeProcessIdentity.read()).stamp, replies[0]);
    expect((await HostNativeProcessIdentity.read()).stamp, replies[1]);
    expect((await HostNativeProcessIdentity.read()).stamp, replies[2]);
    expect(reads, 3);
  });

  for (final raw in <Object?>[
    null,
    'stamp',
    <String, Object?>{},
    {'schema': 2, 'stamp': 'a' * 64},
    {'schema': 1.0, 'stamp': 'a' * 64},
    {'schema': 1, 'stamp': 'a' * 64, 'pid': 10},
    {'schema': 1, 'stamp': null},
    {'schema': 1, 'stamp': 42},
    {'schema': 1, 'stamp': 'a' * 63},
    {'schema': 1, 'stamp': 'a' * 65},
    {'schema': 1, 'stamp': 'A' * 64},
    {'schema': 1, 'stamp': 'g' * 64},
    {'schema': 1, 'stamp': '${'a' * 64}\n'},
  ].indexed) {
    test('rejects malformed process envelope ${raw.$1}', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => raw.$2);
      await expectLater(
        HostNativeProcessIdentity.read(),
        throwsA(
          isA<HostNativeProcessIdentityException>().having(
            (error) => error.code,
            'code',
            'protocol',
          ),
        ),
      );
    });
  }

  for (final unavailable in [false, true]) {
    test(
      'missing or lost native identity stays unknown, unavailable=$unavailable',
      () async {
        var calls = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async {
              calls++;
              if (unavailable) throw PlatformException(code: 'channel_lost');
              throw MissingPluginException();
            });
        await expectLater(
          HostNativeProcessIdentity.read(),
          throwsA(
            isA<HostNativeProcessIdentityException>().having(
              (error) => error.code,
              'code',
              unavailable ? 'unavailable' : 'unsupported',
            ),
          ),
        );
        expect(calls, 1);
      },
    );
  }

  test(
    'source SDK operations cannot forward host process identity reads',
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
      var forwarded = 0;
      final bridge = SourceHostBridge(
        store,
        platformCall: (_, __, ___, ____) async {
          forwarded++;
          return null;
        },
      );
      final manifest = PluginManifest.fromJson({
        'id': 'sample',
        'name': 'Sample',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': ['http', 'auth', 'media', 'documents'],
        'domains': <String>[],
      });
      const instance = SourceInstance(id: 'a', pluginId: 'sample', name: 'A');
      for (final operation in [
        'getHostProcessIdentity',
        'local_storage',
        'platform',
      ]) {
        await expectLater(
          bridge.call(manifest, instance, operation, {}, CancelToken()),
          throwsA(
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'permission',
            ),
          ),
        );
      }
      expect(forwarded, 0);
    },
  );

  for (final source in {
    'native method channel': '''
import 'package:flutter/services.dart';
Future<dynamic> sourcePlugin(Map request) async =>
  await MethodChannel('io.wowgallery.wowgallery/local_storage')
    .invokeMethod('getHostProcessIdentity');
''',
    'host identity bridge': '''
import 'package:wowgallery/plugins/host_native_process_identity.dart';
Future<dynamic> sourcePlugin(Map request) async =>
  (await HostNativeProcessIdentity.read()).stamp;
''',
  }.entries) {
    test('interpreted plugins cannot import ${source.key}', () async {
      var nativeReads = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            nativeReads++;
            return {'schema': 1, 'stamp': 'a' * 64};
          });
      await expectLater(
        const PluginRuntime(deadline: Duration(seconds: 3)).execute(
          source: source.value,
          request: {},
          host: (_, __) async => throw StateError('No host forwarding'),
        ),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(nativeReads, 0);
    });
  }
}
