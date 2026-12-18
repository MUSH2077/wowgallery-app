import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../../scripts/build_source_plugins.dart';
import '../../../scripts/plugin_release_lock.dart';
import '../../../scripts/release_source_plugins.dart' as release;

void main() {
  late String id;
  late Directory root, plugins, source;
  File file(String name) => File('${source.path}/$name');
  void recipe(Object parts, {Map<String, Object> extra = const {}}) {
    file('build.json').writeAsStringSync(
      jsonEncode({'schema': 1, 'format': 'content', 'parts': parts, ...extra}),
    );
  }

  setUp(() {
    id = 'studio-${Random.secure().nextInt(1 << 30)}';
    root = Directory.systemTemp.createTempSync('approved-build-');
    plugins = Directory('${root.path}/plugins')..createSync();
    source = Directory('${plugins.path}/$id')..createSync();
    Directory('${plugins.path}/sdk').createSync();
    for (final part in ['ui_templates', 'browse_groups']) {
      File(
        '../plugins/sdk/$part.dart',
      ).copySync('${plugins.path}/sdk/$part.dart');
    }
    File('${plugins.path}/catalog.json').writeAsStringSync(jsonEncode([id]));
    file('manifest.json').writeAsStringSync(
      jsonEncode({
        'id': id,
        'name': 'Studio',
        'version': '1.0.0',
        'sdkMajor': 1,
        'sdk': {'min': '1.22.0', 'maxExclusive': '2.0.0'},
        'publisher': 'test',
        'permissions': [],
        'domains': [],
      }),
    );
    final labels = {
      'title': 'Studio',
      'browseQueryGroup': 'Query',
      'browseLoadedGroup': 'Loaded',
    };
    file('i18n.json').writeAsStringSync(
      jsonEncode({
        'defaultLocale': 'en',
        'locales': {'en': labels, 'zh-Hans': labels},
      }),
    );
    recipe(['header.dart', 'source.dart']);
    file('header.dart').writeAsStringSync("const title = 'Studio';");
    file('source.dart').writeAsStringSync(
      "Future sourcePlugin(Map r) async => {'operations':['resolveMedia'], 'name':title,'playback':{'containers':['video/mp4']}};",
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'unknown source builds without host edits and the independent inventory detects tampering',
    () async {
      final main = file('main.dart');
      expect(main.existsSync(), isFalse);
      buildPlugins(root);
      final original = main.readAsStringSync();
      expect(
        original.indexOf('const title'),
        lessThan(original.indexOf('Future _sourcePlugin')),
      );
      main.writeAsStringSync('stale generated output');
      expect(() => buildPlugins(root, check: true), throwsStateError);
      buildPlugins(root);
      expect(main.readAsStringSync(), original);
      buildPlugins(root, check: true);
      final repo = Directory('${plugins.path}/repository');
      final args = [
        '--root',
        plugins.path,
        '--out',
        repo.path,
        '--key',
        '${root.path}/test.key',
      ];
      await release.main([...args, '--generate-key']);
      final lock = File('${plugins.path}/release.lock.json');
      final proposal = await releaseInventory(plugins);
      expect(lock.existsSync(), isFalse);
      lock.writeAsStringSync(jsonEncode(proposal));
      await verifyReleaseLock(plugins);
      final index = await PluginRepositoryIndex.verify(
        jsonMap(jsonDecode(File('${repo.path}/index.json').readAsStringSync())),
      );
      final package = File("${repo.path}/${index.plugins.single['url']}");
      final bytes = package.readAsBytesSync();
      final decoded = SourcePackage.decode(bytes);
      expect(decoded.manifest.id, id);
      expect(decoded.source, original);
      final description = SourceDescription.fromJson(
        jsonMap(
          await const PluginRuntime().execute(
            source: decoded.source,
            request: {'operation': 'describe', 'validateOnly': true},
            host: (_, _) async => throw StateError('unexpected I/O'),
          ),
        ),
      );
      expect(description.playback.supported, isTrue);
      expect(description.playback.danmakuOperation, isNull);
      package.deleteSync();
      await expectLater(verifyReleaseLock(plugins), throwsFormatException);
      package.writeAsBytesSync([...bytes, 0]);
      await expectLater(verifyReleaseLock(plugins), throwsFormatException);
      package.writeAsBytesSync(bytes);
      final catalog = File('${plugins.path}/catalog.json');
      catalog.writeAsStringSync('[]');
      await expectLater(verifyReleaseLock(plugins), throwsFormatException);
      catalog.writeAsStringSync(jsonEncode([id]));
      final manifest =
          jsonDecode(file('manifest.json').readAsStringSync()) as Map;
      manifest['permissions'] = ['download'];
      manifest['version'] = '1.0.1';
      file('manifest.json').writeAsStringSync(jsonEncode(manifest));
      await release.main(args);
      final update = await releaseInventory(plugins);
      expect(((update['plugins'] as Map)[id] as Map)['permissions'], [
        'download',
      ]);
      await expectLater(verifyReleaseLock(plugins), throwsFormatException);
      final changed = jsonDecode(jsonEncode(update)) as Map;
      changed['plugins'][id]['permissions'] = [];
      lock.writeAsStringSync(jsonEncode(changed));
      await expectLater(verifyReleaseLock(plugins), throwsFormatException);
    },
  );
  test('no recursive includes, redirects, generated inputs or commands', () {
    file('main.dart').writeAsStringSync('unchanged');
    for (final path in [
      '../other.dart',
      r'..\other.dart',
      '/tmp/foo.dart',
      'C:/foo.dart',
      'main.dart',
      '@secret',
      'build.json',
      'source.dart;cmd.exe',
      'nested/source.dart',
    ]) {
      recipe([path]);
      expect(() => buildPlugins(root), throwsFormatException, reason: path);
    }
    recipe(['source.dart', 'source.dart']);
    expect(() => buildPlugins(root), throwsFormatException);
    recipe(['source.dart'], extra: {'command': 'arbitrary'});
    expect(() => buildPlugins(root), throwsFormatException);
    recipe(['source.dart']);
    for (final directive in [
      "part 'source.dart';",
      "import 'other.dart';",
      "export '../other.dart';",
    ]) {
      file('source.dart').writeAsStringSync(directive);
      expect(() => buildPlugins(root), throwsFormatException);
    }
    expect(file('main.dart').readAsStringSync(), 'unchanged');
  });
}
