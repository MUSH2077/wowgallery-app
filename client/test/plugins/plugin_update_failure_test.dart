import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';

class FailingPreferences extends InMemorySharedPreferencesStore {
  FailingPreferences() : super.empty();
  bool fail = false;
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (fail && key.endsWith(PluginPackages.installedKey)) {
      return false;
    }
    return super.setValue(type, key, value);
  }
}

void main() {
  test(
    'domain escalation requires consent and failed persistence retains active version',
    () async {
      SharedPreferences.setMockInitialValues({});
      final platform = FailingPreferences();
      SharedPreferencesStorePlatform.instance = platform;
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final root = await Directory.systemTemp.createTemp('plugin_failure_');
      addTearDown(() => root.delete(recursive: true));
      final algorithm = Ed25519();
      final key = await algorithm.newKeyPair();
      final public = await key.extractPublicKey();
      final store = PluginPackages(root, prefs, validate: (package) async {});
      await store.trust('publisher', public.bytes);
      Future<SignedPluginPackage> pack(
        String version,
        List<String> domains, {
        int sdk = 1,
      }) async {
        final archive = Archive()
          ..addFile(
            ArchiveFile.string(
              'manifest.json',
              jsonEncode({
                'id': 'sample',
                'name': 'Sample',
                'version': version,
                'sdkMajor': sdk,
                'publisher': 'publisher',
                'permissions': ['http', 'secrets'],
                'domains': domains,
              }),
            ),
          )
          ..addFile(
            ArchiveFile.string(
              'main.dart',
              'dynamic sourcePlugin(Map request) => {};',
            ),
          );
        final bytes = ZipEncoder().encode(archive);
        return SignedPluginPackage(
          bytes,
          (await algorithm.sign(bytes, keyPair: key)).bytes,
          public.bytes,
        );
      }

      await store.install(await pack('1.0.0', ['one.test']));
      await expectLater(
        store.install(await pack('1.1.0', ['one.test', 'two.test'])),
        throwsA(isA<PluginPermissionRequired>()),
      );
      platform.fail = true;
      await expectLater(
        store.install(await pack('1.1.0', ['one.test'])),
        throwsStateError,
      );
      expect((await store.active('sample'))?.manifest.version, '1.0.0');
      expect(
        (await PluginPackages(
          root,
          prefs,
          validate: (package) async {},
        ).active('sample'))?.manifest.version,
        '1.0.0',
      );
      final other = await algorithm.newKeyPair();
      await expectLater(
        store.trust('publisher', (await other.extractPublicKey()).bytes),
        throwsFormatException,
      );
      await expectLater(
        store.install(await pack('2.0.0', ['one.test'], sdk: 2)),
        throwsFormatException,
      );
    },
  );
}
