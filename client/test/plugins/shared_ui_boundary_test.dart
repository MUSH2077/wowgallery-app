import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // Legacy public identity formatting cannot authorize an operation. The
  // existing settings form alone owns credential input, save and removal.
  final reviewed = <String, List<String>>{
    'source_host/gallery_creator_display.dart': [
      "namespace.startsWith('x.') ||",
      "namespace.startsWith('twitter.') ||",
      "sourceHint.contains('x.com') ||",
      "sourceHint.contains('twitter.com') ||",
      "(pluginId ?? '').toLowerCase() == 'x' ||",
      "(pluginId ?? '').toLowerCase().endsWith('.x') ||",
      "(instanceId ?? '').toLowerCase() == 'x' ||",
      "(instanceId ?? '').toLowerCase().startsWith('x.');",
      "namespace.startsWith('pixiv.') ||",
      "sourceHint.contains('pixiv') ||",
      "pageUrl.contains('pixiv.net');",
      "namespace.startsWith('bilibili.') ||",
      "sourceHint.contains('bilibili') ||",
      "pageUrl.contains('bilibili.com');",
    ],
    'source_host/source_settings.dart': [
      '? await registry.store.secrets.read(instance.id, key)',
      'final old = await registry.store.secrets.read(instance.id, key);',
      'await registry.store.secrets.delete(instance.id, entry.key);',
      'await registry.store.secrets.write(',
      'await _registry!.store.secrets.delete(widget.instanceId, field);',
    ],
  };
  final branch = RegExp(
    r'''(?:\b(?:pluginId|instanceId|namespace|sourceHint|pageUrl|host|label|translated|fieldName)\b(?:\s*\?\?\s*['"]['"]\))?(?:\.toLowerCase\(\))?\s*(?:[!=]=\s*|\.(?:startsWith|endsWith|contains)\(\s*)['"][A-Za-z0-9_.-]+['"]|\.packages\.bundled\b|\.secrets\.(?:read|delete|write)\()''',
  );
  test(
    'new shared UI paths cannot select sites, inspect bundled packages or infer grants from text',
    () {
      for (final input in [
        "pluginId == 'new-source'",
        "host.endsWith('example.test')",
        'registry.packages.bundled[key]',
        'store.secrets.read(id,key)',
        "label == 'Favorite'",
      ]) {
        expect(branch.hasMatch(input), isTrue);
      }
      final root = Directory('lib/features');
      final unexpected = <String>[];
      for (final file
          in root
              .listSync(recursive: true, followLinks: false)
              .whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final path = file.path
            .substring(root.path.length + 1)
            .replaceAll('\\', '/');
        final remaining = [...?reviewed[path]];
        final lines = file.readAsLinesSync();
        for (final (index, line) in lines.indexed) {
          final value = line.trim();
          if (!value.startsWith('//') &&
              branch.hasMatch(value) &&
              !remaining.remove(value)) {
            unexpected.add('$path:${index + 1} $value');
          }
        }
      }
      expect(unexpected, isEmpty, reason: unexpected.join('\n'));
    },
  );
}
