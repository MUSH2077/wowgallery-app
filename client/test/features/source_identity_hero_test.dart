import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_identity_icon.dart';

void main() {
  testWidgets('SourceIdentityIcon Hero matches across 3-step push/pop chain', (
    tester,
  ) async {
    final tag = sourceIdentityHeroTag('pixiv-1');
    expect(tag, 'wow-source-identity:pixiv-1');
    final branding = SourceBranding.fromJson({'color': '#0096FA'});

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    PageRouteBuilder<void>(
                      transitionDuration: const Duration(milliseconds: 220),
                      pageBuilder: (context, _, _) => Scaffold(
                        body: Center(
                          child: ElevatedButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                PageRouteBuilder<void>(
                                  transitionDuration: const Duration(
                                    milliseconds: 220,
                                  ),
                                  pageBuilder: (_, _, _) => Scaffold(
                                    body: Center(
                                      child: SourceIdentityIcon.branding(
                                        branding,
                                        size: 68,
                                        heroTag: tag,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                            child: SourceIdentityIcon.branding(
                              branding,
                              size: 44,
                              heroTag: tag,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: SourceIdentityIcon.branding(
                  branding,
                  size: 28,
                  heroTag: tag,
                ),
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
    expect(
      find.descendant(
        of: find.byType(Overlay),
        matching: find.byType(ClipRRect),
      ),
      findsWidgets,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(ElevatedButton).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();

    Navigator.of(tester.element(find.byType(SourceIdentityIcon).last)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
  });

  testWidgets('duplicate instanceId on same route only mounts one Hero', (
    tester,
  ) async {
    final tag = sourceIdentityHeroTag('bilibili-1');
    final branding = SourceBranding.fromJson({'color': '#FB7299'});

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SourceIdentityIcon.branding(branding, size: 28, heroTag: tag),
                SourceIdentityIcon.branding(branding, size: 28, heroTag: tag),
              ],
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(Hero), findsOneWidget);
    expect(find.byType(SourceIdentityIcon), findsNWidgets(2));
  });

  testWidgets('disableAnimations turns off SourceIdentityIcon Hero', (
    tester,
  ) async {
    final tag = sourceIdentityHeroTag('danbooru-1');
    final branding = SourceBranding.fromJson({'color': '#1D9BF0'});

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: SourceIdentityIcon.branding(
                branding,
                size: 40,
                heroTag: tag,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Hero), findsNothing);
    expect(find.byType(SourceIdentityIcon), findsOneWidget);
  });
}
