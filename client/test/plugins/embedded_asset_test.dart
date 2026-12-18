import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';

import '../../../scripts/plugin_release_lock.dart';

void main() {
  test('both signed base generations match the reviewed lock', () async {
    final bundle = Directory('../plugins/bundled');
    await verifyBundledRelease(bundle);
    final tmp = Directory.systemTemp.createTempSync('base-lock-');
    addTearDown(() => tmp.delete(recursive: true));
    for (final f in bundle.listSync(recursive: true).whereType<File>()) {
      final copy = File('${tmp.path}${f.path.substring(bundle.path.length)}');
      copy.parent.createSync(recursive: true);
      f.copySync(copy.path);
    }
    final rollback = File('${tmp.path}/rollback-index.json');
    File('${tmp.path}/index.json').copySync(rollback.path);
    await expectLater(verifyBundledRelease(tmp), throwsFormatException);
    File('${bundle.path}/rollback-index.json').copySync(rollback.path);
    await verifyBundledRelease(tmp);
    File('${tmp.path}/release.lock.json').writeAsStringSync('{}');
    await expectLater(verifyBundledRelease(tmp), throwsFormatException);
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'embedded fallback index keeps the main baseline without relationship writes',
    () async {
      final previous = await PluginRepositoryIndex.verify(
        jsonMap(
          jsonDecode(
            await File('../plugins/bundled/rollback-index.json').readAsString(),
          ),
        ),
      );
      final active = await PluginRepositoryIndex.verify(
        jsonMap(
          jsonDecode(
            await rootBundle.loadString(
              'assets/source_plugins/rollback-index.json',
            ),
          ),
        ),
      );
      expect(active.publicKey, previous.publicKey);
      expect(active.publisher, previous.publisher);
      expect(
        active.plugins.map((entry) => entry['id']),
        isNot(contains('bilibili')),
      );
      expect(active.plugins, previous.plugins);
    },
  );
  test(
    'Flutter assets contain the signed distributions used at first launch',
    () async {
      final index = await PluginRepositoryIndex.verify(
        jsonMap(
          jsonDecode(
            await rootBundle.loadString('assets/source_plugins/index.json'),
          ),
        ),
      );
      expect(
        index.plugins.map((p) => p['id']),
        unorderedEquals(['device', 'webdav', 'smb']),
      );
      for (final item in index.plugins) {
        final data = await rootBundle.load(
          'assets/source_plugins/${item['url']}',
        );
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        expect(sha256.convert(bytes).toString(), item['sha256']);
        final source = SourcePackage.decode(bytes);
        expect(source.manifest.id, item['id']);
        expect(
          source.source,
          (await File(
            '../plugins/${item['id']}/main.dart',
          ).readAsString()).replaceAll('\r\n', '\n'),
        );
      }
    },
  );
}
