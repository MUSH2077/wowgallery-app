import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import '../features/source_host_test.dart' show fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'SAF cover checks its directory grant independently of photo permission',
    () async {
      final registry = await fixture();
      final instance = registry.store
          .find('sample.one')
          .copyWith(config: {'directoryUri': 'content://fixture/tree/photos'});
      final manifest = PluginManifest.fromJson({
        'id': 'sample',
        'name': 'Sample',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'fixture',
        'permissions': ['documents', 'media'],
      });
      final calls = <MethodCall>[];
      var granted = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(sourcePlatformChannel, (call) async {
            calls.add(call);
            if (!granted) throw PlatformException(code: 'document_permission');
            return {'id': 'content://fixture/tree/photos/document/a'};
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(sourcePlatformChannel, null),
      );
      const ref = WorkRef(
        'sample.one',
        'content://fixture/tree/photos/document/a',
      );
      expect(
        await registry.platform.canReadCachedMedia(
          manifest,
          instance,
          ref,
          'document',
        ),
        true,
      );
      expect(calls.single.method, 'documentInfo');
      expect(calls.single.arguments, {
        'root': instance.config['directoryUri'],
        'uri': ref.id,
      });
      granted = false;
      await expectLater(
        registry.platform.canReadCachedMedia(
          manifest,
          instance,
          ref,
          'document',
        ),
        throwsA(isA<PlatformException>()),
      );
    },
  );
}
