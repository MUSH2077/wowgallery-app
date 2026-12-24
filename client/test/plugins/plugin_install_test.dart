import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';

void main() {
  test(
    'trusted signed update activates atomically and failed load retains previous version',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final root = await Directory.systemTemp.createTemp('wowgallery_plugins_');
      addTearDown(() => root.delete(recursive: true));
      final signer = Ed25519();
      final key = await signer.newKeyPair();
      final publicKey = await key.extractPublicKey();
      final store = PluginPackages(
        root,
        prefs,
        validate: (package) async {
          if (package.source == 'broken') {
            throw StateError('load failed');
          }
        },
      );
      Future<SignedPluginPackage> package(
        String version,
        String source, {
        List<String> domains = const [],
        List<String> capabilities = const [],
        String minimum = '1.0.0',
        String publisher = 'test',
      }) async {
        final manifest = jsonEncode({
          'id': 'example',
          'name': 'Example',
          'version': version,
          'sdkMajor': 1,
          'publisher': publisher,
          'sdk': {'min': minimum, 'maxExclusive': '2.0.0'},
          'requiredHostCapabilities': capabilities,
          'permissions': [],
          'domains': domains,
        });
        final archive = Archive()
          ..addFile(ArchiveFile.string('manifest.json', manifest))
          ..addFile(ArchiveFile.string('main.dart', source));
        final bytes = ZipEncoder().encode(archive);
        final signature = await signer.sign(bytes, keyPair: key);
        return SignedPluginPackage(bytes, signature.bytes, publicKey.bytes);
      }

      await expectLater(
        store.install(await package('1.0.0', 'good')),
        throwsA(isA<PluginTrustRequired>()),
      );
      await store.trust('test', publicKey.bytes);
      await store.install(await package('1.0.0', 'good'));
      // A valid signature alone cannot extend the installed host's API,
      // transfer ownership or widen an instance's grants.
      final candidate = await package('1.1.0', 'next');
      final damaged = SignedPluginPackage(
        [...candidate.bytes, 0],
        candidate.signature,
        candidate.publicKey,
      );
      final sdkParts = pluginSdkVersion.split('.').map(int.parse).toList();
      final futureSdkMinimum =
          '${sdkParts[0]}.${sdkParts[1]}.${sdkParts[2] + 1}';
      for (final rejected in [
        damaged,
        await package('1.1.0', 'future', minimum: futureSdkMinimum),
        await package('1.1.0', 'unknown', capabilities: ['fixture.future']),
      ]) {
        await expectLater(store.install(rejected), throwsFormatException);
        expect((await store.active('example'))?.source, 'good');
      }
      await expectLater(
        store.install(await package('1.1.0', 'foreign', publisher: 'foreign')),
        throwsA(isA<PluginTrustRequired>()),
      );
      await expectLater(
        store.install(await package('1.1.0', 'wider', domains: ['other.test'])),
        throwsA(isA<PluginPermissionRequired>()),
      );
      expect((await store.active('example'))?.source, 'good');
      for (final version in ['0.9.0', '1.0.0']) {
        await expectLater(
          store.install(
            await package(version, 'swapped'),
            fromRepository: true,
            allowNewPermissions: true,
          ),
          throwsFormatException,
        );
      }
      expect((await store.active('example'))!.source, 'good');
      await store.revokePublisher('test');
      expect(await store.active('example'), isNull);
      expect(store.isEnabled('example'), isFalse);
      await store.trust('test', publicKey.bytes);
      await store.setEnabled('example', true);
      expect((await store.active('example'))?.manifest.version, '1.0.0');
      await expectLater(
        store.install(await package('1.1.0', 'broken')),
        throwsStateError,
      );
      expect((await store.active('example'))?.manifest.version, '1.0.0');
      Map<String, dynamic> receipt() =>
          jsonDecode(prefs.getString(PluginPackages.installedKey)!)['example'];
      final firstReceipt = receipt();
      await store.install(await package('1.1.0', 'better'));
      final secondReceipt = receipt();
      expect((await store.active('example'))?.source, 'better');
      await store.rollback('example');
      expect((await store.active('example'))?.source, 'good');
      void checkHistory(
        Map<String, dynamic> current,
        Map<String, dynamic> previous,
      ) {
        final installed = receipt();
        for (final key in ['path', 'digest', 'version', 'packageSha256']) {
          expect(installed[key], current[key], reason: key);
        }
        expect(installed['previous'], previous['path']);
        expect(installed['previousDigest'], previous['digest']);
        expect(installed['previousVersion'], previous['version']);
        expect(installed['previousPackageSha256'], previous['packageSha256']);
      }

      checkHistory(firstReceipt, secondReceipt);
      await store.rollback('example');
      checkHistory(secondReceipt, firstReceipt);
      await store.rollback('example');
      checkHistory(firstReceipt, secondReceipt);
      await store.seedBundled(await package('1.1.0', 'shipped'));
      expect((await store.active('example'))?.source, 'shipped');
      await store.seedBundled(await package('1.2.0', 'broken'));
      expect((await store.active('example'))?.source, 'shipped');
      expect(store.updateFailures['example'], contains('更新失败'));
      await store.seedBundled(await package('1.0.0', 'older'));
      expect((await store.active('example'))?.source, 'shipped');
      final valid = await package('1.2.0', 'tampered');
      await expectLater(
        store.install(
          SignedPluginPackage(valid.bytes, List.filled(64, 0), publicKey.bytes),
        ),
        throwsFormatException,
      );
      SharedPreferences.setMockInitialValues({});
      final newPrefs = await SharedPreferences.getInstance();
      final original = await package('1.0.0', 'original');
      final firstApp = PluginPackages(
        root,
        newPrefs,
        validate: (_) async {},
        bundled: {'example': SourcePackage.decode(original.bytes)},
      );
      await firstApp.trust('test', publicKey.bytes);
      await firstApp.seedBundled(original);
      await firstApp.rollback('example');
      final wider = await package('1.1.0', 'wider', domains: ['two.test']);
      final newApp = PluginPackages(
        root,
        newPrefs,
        validate: (_) async {},
        bundled: {'example': SourcePackage.decode(wider.bytes)},
      );
      expect((await newApp.active('example'))?.source, 'original');
      await newApp.seedBundled(wider);
      expect(newApp.pendingBundled['example'], isNotNull);
      expect((await newApp.active('example'))?.source, 'original');
      await expectLater(
        newApp.install(wider),
        throwsA(isA<PluginPermissionRequired>()),
      );
      await newApp.install(wider, allowNewPermissions: true);
      expect(newApp.pendingBundled, isEmpty);
      expect((await newApp.active('example'))?.source, 'wider');
      await newApp.install(wider);
      final installed =
          jsonDecode(newPrefs.getString(PluginPackages.installedKey)!) as Map;
      final record = installed['example'] as Map;
      await File(
        '${root.path}/${record['path']}/main.dart',
      ).writeAsString('corrupted');
      await File(
        '${root.path}/${record['previous']}/main.dart',
      ).writeAsString('also corrupted');
      final recovering = PluginPackages(
        root,
        newPrefs,
        validate: (_) async {},
        bundled: {'example': SourcePackage.decode(wider.bytes)},
      );
      await recovering.seedBundled(wider);
      expect((await recovering.active('example'))?.source, 'wider');
      expect(recovering.updateFailures, isEmpty);
      final repaired =
          jsonDecode(newPrefs.getString(PluginPackages.installedKey)!) as Map;
      final repairedPath = (repaired['example'] as Map)['path'];
      expect(
        await File('${root.path}/$repairedPath/main.dart').readAsString(),
        'wider',
      );
    },
  );
}
