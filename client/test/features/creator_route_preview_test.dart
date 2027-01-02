import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/creator_route_preview.dart';
import 'package:wowgallery/features/source_host/wow_creator_tile.dart';

void main() {
  test('CreatorRoutePreview captures detached fields and checks match', () {
    final resource = {'kind': 'http', 'locator': 'https://example.test/a.png'};
    final creator = {
      'id': '42',
      'displayName': 'Alice',
      'avatarUrl': 'https://example.test/a.png',
      'avatarResource': resource,
      'backgroundUrl': 'https://example.test/bg.png',
    };
    final preview = CreatorRoutePreview.capture(
      registry: null,
      ref: const CreatorRef('pixiv-1', '42'),
      creator: creator,
    );

    // Mutate source map to prove preview is detached.
    resource['locator'] = 'https://mutated.test/other.png';
    expect(preview.displayName, 'Alice');
    expect(preview.avatarUrl, 'https://example.test/a.png');
    expect(preview.avatarResource?['locator'], 'https://example.test/a.png');
    expect(preview.hasAvatar, isTrue);
    expect(preview.hasBackground, isTrue);
    expect(preview.matches(const CreatorRef('pixiv-1', '42')), isTrue);
    expect(preview.matches(const CreatorRef('pixiv-1', '99')), isFalse);
    expect(preview.matches(const CreatorRef('pixiv-2', '42')), isFalse);

    final scoped = CreatorRoutePreview(
      ref: const CreatorRef('pixiv-1', '42'),
      sessionContext: 'session-a',
      cachedAvatarFile: File('does-not-matter'),
    );
    expect(
      scoped.matches(
        const CreatorRef('pixiv-1', '42'),
        currentSessionContext: 'session-a',
      ),
      isTrue,
    );
    expect(
      scoped.matches(
        const CreatorRef('pixiv-1', '42'),
        currentSessionContext: 'session-b',
      ),
      isFalse,
    );
  });

  testWidgets('creatorAvatarDecodeWidth stays bounded well below 600', (
    tester,
  ) async {
    late int width;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 3.0),
          child: Builder(
            builder: (context) {
              width = creatorAvatarDecodeWidth(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(width, 240);
    expect(width, lessThan(600));
  });

  testWidgets(
    'CreatorAvatarHero shuttle uses pure shuttleChild inside transparent Material',
    (tester) async {
      final tag = creatorAvatarHeroTag('pixiv-1', '77');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    PageRouteBuilder<void>(
                      transitionDuration: const Duration(milliseconds: 240),
                      pageBuilder: (_, _, _) => Scaffold(
                        body: Center(
                          child: CreatorAvatarHero(
                            tag: tag,
                            shuttleChild: const ColoredBox(
                              key: ValueKey('pure-shuttle'),
                              color: Colors.green,
                            ),
                            child: Tooltip(
                              message: 'Avatar',
                              child: InkWell(
                                onTap: () {},
                                child: const SizedBox.square(dimension: 80),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: CreatorAvatarHero(
                  tag: tag,
                  shuttleChild: const ColoredBox(
                    key: ValueKey('pure-from-shuttle'),
                    color: Colors.blue,
                  ),
                  child: const SizedBox.square(dimension: 48),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(ElevatedButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      final overlay = find.byType(Overlay);
      final pureShuttle = find.descendant(
        of: overlay,
        matching: find.byKey(const ValueKey('pure-shuttle')),
      );
      expect(pureShuttle, findsOneWidget);
      final shuttleMaterial = find
          .ancestor(of: pureShuttle, matching: find.byType(Material))
          .first;
      expect(
        find.descendant(of: shuttleMaterial, matching: find.byType(InkWell)),
        findsNothing,
      );
      expect(
        find.descendant(of: shuttleMaterial, matching: find.byType(Tooltip)),
        findsNothing,
      );
      final material = tester.widget<Material>(shuttleMaterial);
      expect(material.type, MaterialType.transparency);
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
    },
  );
}
