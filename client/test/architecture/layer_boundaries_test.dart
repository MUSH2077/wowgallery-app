import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final importPattern = RegExp(
    r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );

  List<String> scanViolations(
    Directory root,
    List<String> forbiddenSubstrings,
  ) {
    final violations = <String>[];
    for (final entity in root.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final content = entity.readAsStringSync();
      for (final match in importPattern.allMatches(content)) {
        final uri = match.group(1)!;
        for (final forbidden in forbiddenSubstrings) {
          if (uri.contains(forbidden)) {
            final relative = entity.path
                .replaceAll('\\', '/')
                .split('/client/')
                .last;
            violations.add('$relative -> $uri');
          }
        }
      }
    }
    return violations;
  }

  test('shared layer never depends on plugins or features', () {
    final root = Directory('lib/shared');
    expect(root.existsSync(), isTrue);
    final violations = scanViolations(root, const [
      'plugins/',
      'features/',
      'package:wowgallery/plugins/',
      'package:wowgallery/features/',
    ]);
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('plugins layer never depends on shared or features', () {
    final root = Directory('lib/plugins');
    expect(root.existsSync(), isTrue);
    final violations = scanViolations(root, const [
      'shared/',
      'features/',
      'package:wowgallery/shared/',
      'package:wowgallery/features/',
    ]);
    expect(violations, isEmpty, reason: violations.join('\n'));
  });
}
