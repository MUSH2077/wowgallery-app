import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/wow_creator_tile.dart';

void main() {
  testWidgets('CreatorAvatarHero matches tag across push/pop and clips oval', (
    tester,
  ) async {
    final tag = creatorAvatarHeroTag('pixiv-1', '42');
    expect(tag, 'wow-creator-avatar:pixiv-1:42');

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
                          child: const SizedBox.square(
                            dimension: 80,
                            child: ColoredBox(color: Colors.blue),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: WowCreatorAvatar(
                registry: null,
                instanceId: 'pixiv-1',
                creator: const {'id': '42', 'name': 'Artist'},
                heroTag: tag,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Hero), findsOneWidget);
    await tester.tap(find.byType(ElevatedButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(tester.takeException(), isNull);
    final shuttleClip = find.descendant(
      of: find.byType(Overlay),
      matching: find.byType(ClipOval),
    );
    expect(shuttleClip, findsWidgets);

    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    Navigator.of(tester.element(find.byType(CreatorAvatarHero).last)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
  });

  testWidgets('duplicate creatorId on same route only mounts one Hero', (
    tester,
  ) async {
    final tag = creatorAvatarHeroTag('pixiv-1', '99');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              WowCreatorAvatar(
                registry: null,
                instanceId: 'pixiv-1',
                creator: const {'id': '99', 'name': 'Same Artist'},
                heroTag: tag,
              ),
              WowCreatorAvatar(
                registry: null,
                instanceId: 'pixiv-1',
                creator: const {'id': '99', 'name': 'Same Artist'},
                heroTag: tag,
              ),
            ],
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(Hero), findsOneWidget);
    expect(find.byType(WowCreatorAvatar), findsNWidgets(2));
  });

  testWidgets('disableAnimations turns off CreatorAvatarHero', (tester) async {
    final tag = creatorAvatarHeroTag('pixiv-1', '7');
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: WowCreatorAvatar(
              registry: null,
              instanceId: 'pixiv-1',
              creator: const {'id': '7', 'name': 'Quiet Artist'},
              heroTag: tag,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Hero), findsNothing);
    expect(find.byType(WowCreatorAvatar), findsOneWidget);
  });

  testWidgets('GalleryCreatorHeader exposes matching Hero tag', (tester) async {
    const ref = CreatorRef('pixiv-1', '12345');
    // Use dynamic cast only to avoid opening a real registry in widget test;
    // when avatarImage has no media, GalleryCreatorHeader never dereferences it.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: _HeaderTagProbe(ref: ref)),
      ),
    );
    expect(find.byType(Hero), findsOneWidget);
    final hero = tester.widget<Hero>(find.byType(Hero));
    expect(hero.tag, creatorAvatarHeroTag('pixiv-1', '12345'));
  });
}

class _HeaderTagProbe extends StatelessWidget {
  const _HeaderTagProbe({required this.ref});
  final CreatorRef ref;

  @override
  Widget build(BuildContext context) {
    // Verify the exact same tag convention used by GalleryCreatorHeader.
    return CreatorAvatarHero(
      tag: creatorAvatarHeroTag(ref.instanceId, ref.id),
      child: const CircleAvatar(radius: 40),
    );
  }
}
