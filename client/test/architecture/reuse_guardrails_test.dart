import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lib never bypasses SourceImage via Image.network or NetworkImage', () {
    final root = Directory('lib');
    expect(root.existsSync(), isTrue);
    final violations = <String>[];
    for (final entity in root.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final content = entity.readAsStringSync();
      if (content.contains('Image.network(') ||
          content.contains('NetworkImage(')) {
        final relative = entity.path
            .replaceAll('\\', '/')
            .split('/client/')
            .last;
        violations.add(relative);
      }
    }
    expect(
      violations,
      isEmpty,
      reason: 'Use SourceRegistry + SourceImage instead of: $violations',
    );
  });

  test(
    'creator route passes preview and CreatorAvatarHero uses transparent Material shuttle',
    () {
      final router = File('lib/core/router.dart').readAsStringSync();
      expect(router, contains('CreatorRoutePreview'));
      expect(router, contains('preview: preview'));

      final creatorTile = File(
        'lib/features/source_host/wow_creator_tile.dart',
      ).readAsStringSync();
      expect(creatorTile, contains('MaterialType.transparency'));
      expect(creatorTile, contains('shuttleChild'));
      expect(creatorTile, contains('creatorAvatarDecodeWidth'));
    },
  );

  test(
    'declarative surface binds SourceImage and paginated feeds reuse shared helpers',
    () {
      final surfaceHost = File(
        'lib/features/source_host/surface/source_surface_host.dart',
      ).readAsStringSync();
      expect(surfaceHost, contains('imageBuilder:'));
      expect(surfaceHost, contains('SourceImage('));

      final cacheExtentPattern = RegExp(
        r'ScrollCacheExtent\.viewport\(\s*0\.45\s*,?\s*\)',
      );
      final surfaceRenderer = File(
        'lib/features/source_host/surface/surface_renderer.dart',
      ).readAsStringSync();
      expect(surfaceRenderer, contains('shouldPrefetchNextPage'));
      expect(cacheExtentPattern.hasMatch(surfaceRenderer), isTrue);

      final browser = File(
        'lib/features/source_host/source_browser.dart',
      ).readAsStringSync();
      expect(cacheExtentPattern.hasMatch(browser), isTrue);

      final detail = File(
        'lib/features/source_host/source_detail.dart',
      ).readAsStringSync();
      expect(detail, contains('PagedMediaFeedController'));
    },
  );

  test('architecture docs do not hardcode exact SDK patch version', () {
    const docs = [
      '../AGENTS.md',
      '../docs/architecture/HOST_UI_COMPONENT_CATALOG.md',
      '../docs/architecture/HOST_CAPABILITY_AND_DECLARATIVE_SPEC.md',
    ];
    final versionPattern = RegExp(r'\b1\.25\.0\b');
    for (final path in docs) {
      final content = File(path).readAsStringSync();
      expect(
        versionPattern.hasMatch(content),
        isFalse,
        reason: '$path must not hardcode exact SDK patch version',
      );
    }
  });
}
