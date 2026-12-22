import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/distribution_policy.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';

// Simulate a restart after migration, using only public keys and synthetic
// installation receipts. No private package or external service is involved.
void main() {
  final id = DistributionPolicy.legacySites.first;
  const old = DistributionPolicy.legacy;
  const current = DistributionPolicy.sites;
  const keys = {
    old: 'wO2f9yjZTvnKwSUxaMYo1oteuua8IiWisXelZSwcsTs=',
    current: '8gs4FtmwIY1wrUWSuOd4fEHEC4+V+P+3BW3Kl7RxBfM=',
  };
  late Directory dir;
  late SharedPreferences prefs;
  late Map<String, dynamic> original, site;
  Future<Map<String, dynamic>> receipt(String publisher, String version) async {
    final path = '$id/$version-1';
    final manifest = PluginManifest.fromJson({
      'id': id,
      'name': 'Sample',
      'version': version,
      'sdkMajor': 1,
      'publisher': publisher,
      'permissions': ['http'],
      'domains': ['example.org'],
    });
    final text = jsonEncode(manifest.toJson());
    final target = await Directory('${dir.path}/$path').create(recursive: true);
    await File('${target.path}/manifest.json').writeAsString(text);
    await File('${target.path}/main.dart').writeAsString('sample');
    return {
      'path': path,
      'version': version,
      'publisherKey': keys[publisher],
      'digest': sha256.convert(utf8.encode('$text\nsample')).toString(),
      'enabled': false,
      'authorization': {
        'publisher': publisher,
        'permissions': ['http'],
        'domains': ['example.org'],
      },
    };
  }

  Future<PluginPackages> boot() async {
    await prefs.setString(PluginPackages.installedKey, jsonEncode({id: site}));
    return PluginPackages(dir, prefs, validate: (_) async {});
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      PluginPackages.trustKey: jsonEncode(keys),
    });
    prefs = await SharedPreferences.getInstance();
    dir = await Directory.systemTemp.createTemp('previous-publisher-');
    original = await receipt(old, '1.0.0');
    site = await receipt(current, '1.1.0')
      ..['publisherRecovery'] = original;
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  test(
    'manual restore consumes the exact receipt and preserves disabled state',
    () async {
      final packages = await boot();
      await expectLater(packages.rollback(id), throwsStateError);
      expect(
        await packages.restorePreviousPublisher(
          id,
          confirm: (_) async => false,
        ),
        isFalse,
      );
      expect(packages.installedPublisher(id), current);
      expect(
        await packages.restorePreviousPublisher(
          id,
          confirm: (target) async {
            expect(target.version, '1.0.0');
            expect(target.publisher, old);
            return true;
          },
        ),
        isTrue,
      );
      final reopened = PluginPackages(dir, prefs, validate: (_) async {});
      expect(reopened.installedPublisher(id), old);
      expect(reopened.isEnabled(id), isFalse);
      expect(reopened.hasPublisherRecovery(id), isFalse);
      expect((await reopened.inspect(id))!.manifest.version, '1.0.0');
      await expectLater(reopened.rollback(id), throwsStateError);
    },
  );
  test('a forged ordinary previous pointer cannot change publisher', () async {
    site['previous'] = original['path'];
    site['previousDigest'] = original['digest'];
    final packages = await boot();
    await expectLater(packages.rollback(id), throwsStateError);
    expect(packages.installedPublisher(id), current);
  });
  for (final fault in [
    'domain',
    'permission',
    'publisher',
    'digest',
    'version',
    'missing',
    'revoked',
    'removed',
  ]) {
    test('restore rejects $fault before consent', () async {
      switch (fault) {
        case 'domain':
          site['authorization']['domains'] = [];
        case 'permission':
          original['authorization']['permissions'] = [];
        case 'publisher':
          original['publisherKey'] = keys[current];
        case 'digest':
          original['digest'] = 'not-the-installed-digest';
        case 'version':
          original['version'] = '0.1.0';
        case 'missing':
          original.remove('path');
        case 'revoked':
          await prefs.setString(
            PluginPackages.trustKey,
            jsonEncode({current: keys[current]}),
          );
        case 'removed':
          site['removed'] = true;
      }
      final packages = await boot();
      var asked = false;
      await expectLater(
        packages.restorePreviousPublisher(
          id,
          confirm: (_) async {
            asked = true;
            return true;
          },
        ),
        throwsA(anyOf(isA<StateError>(), isA<FormatException>())),
      );
      expect(asked, isFalse);
      expect(packages.installedPublisher(id), current);
    });
  }
  test('changing state during confirmation invalidates the decision', () async {
    final packages = await boot();
    await expectLater(
      packages.restorePreviousPublisher(
        id,
        confirm: (_) async {
          await packages.setEnabled(id, true);
          return true;
        },
      ),
      throwsStateError,
    );
    expect(packages.installedPublisher(id), current);
    expect(packages.isEnabled(id), isTrue);
    await packages.revokePublisher(old);
    expect(packages.hasPublisherRecovery(id), isFalse);
  });
}
