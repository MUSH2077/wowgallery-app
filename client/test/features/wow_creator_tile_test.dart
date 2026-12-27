import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_catalog.dart';
import 'package:wowgallery/features/source_host/source_branding.dart';
import 'package:wowgallery/features/source_host/wow_creator_tile.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/source_store.dart';

import 'source_host_test.dart' show FixtureRegistry;

Future<FixtureRegistry> _createRegistry() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = SourceStore(
    prefs,
    SourceSecrets(
      read: (_) async => null,
      write: (_, __) async {},
      delete: (_) async {},
    ),
  );
  await store.save(
    const SourceInstance(id: 'pixiv.1', pluginId: 'pixiv', name: 'Pixiv'),
  );
  return FixtureRegistry(store);
}

Widget _wrap(Widget child) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('zh'),
    home: Scaffold(body: Center(child: child)),
  ),
);

Map<String, dynamic> _sampleCreator() => {
  'id': '123456',
  'name': '白雪画师',
  'account': 'shirayuki_art',
  'description': '日常绘制奇幻风景插画',
  'totalWorks': 48,
  'totalFollowers': 12500,
};

void main() {
  group('WowCreatorTile canonical component', () {
    testWidgets(
      'card variant renders display name, SourceIdentityTag, metrics, and respects canFollow',
      (tester) async {
        final registry = await _createRegistry();
        final creator = _sampleCreator();

        // GalleryCreatorCard delegates directly to WowCreatorTile(variant: card).
        await tester.pumpWidget(
          _wrap(
            SizedBox(
              width: 420,
              child: GalleryCreatorCard(
                registry,
                'pixiv.1',
                creator,
                canFollow: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(WowCreatorTile), findsOneWidget);
        expect(
          find.byKey(const ValueKey('wow-creator-card:123456')),
          findsOneWidget,
        );
        expect(find.text('白雪画师'), findsOneWidget);
        expect(find.byType(SourceIdentityTag), findsOneWidget);
        expect(
          find.byKey(const ValueKey('creator-card-identity')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('creator-card-metrics')),
          findsOneWidget,
        );
        expect(find.text('48'), findsOneWidget);
        expect(find.text('作品'), findsOneWidget);
        expect(find.byType(GalleryFollowButton), findsNothing);

        // Enabling canFollow surfaces GalleryFollowButton.
        await tester.pumpWidget(
          _wrap(
            SizedBox(
              width: 420,
              child: WowCreatorTile(
                registry: registry,
                instanceId: 'pixiv.1',
                creator: creator,
                variant: WowCreatorTileVariant.card,
                canFollow: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(GalleryFollowButton), findsOneWidget);
      },
    );

    testWidgets(
      'detailRow variant shares identity tag, metrics, and capability-aware follow button',
      (tester) async {
        final registry = await _createRegistry();
        final creator = _sampleCreator();
        var tapped = false;

        await tester.pumpWidget(
          _wrap(
            SizedBox(
              width: 400,
              child: WowCreatorTile(
                registry: registry,
                instanceId: 'pixiv.1',
                creator: creator,
                workRef: const WorkRef('pixiv.1', 'w-1'),
                variant: WowCreatorTileVariant.detailRow,
                canFollow: true,
                onTap: () => tapped = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('wow-creator-detail-row')),
          findsOneWidget,
        );
        expect(find.text('白雪画师'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('creator-detail-identity')),
          findsOneWidget,
        );
        expect(find.text('48'), findsOneWidget);
        expect(find.byType(GalleryFollowButton), findsOneWidget);

        await tester.tap(find.text('白雪画师'));
        await tester.pump();
        expect(tapped, isTrue);
      },
    );

    testWidgets(
      'detailRow variant safely renders snapshot placeholder when registry is null',
      (tester) async {
        final creator = _sampleCreator();

        await tester.pumpWidget(
          _wrap(
            SizedBox(
              width: 400,
              child: WowCreatorTile(
                registry: null,
                instanceId: 'pixiv.1',
                creator: creator,
                variant: WowCreatorTileVariant.detailRow,
                canFollow: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('wow-creator-detail-row')),
          findsOneWidget,
        );
        expect(find.text('白雪画师'), findsOneWidget);
        expect(find.byType(WowCreatorAvatar), findsOneWidget);
        // No crash and action buttons are suppressed while snapshot has no registry.
        expect(find.byType(GalleryFollowButton), findsNothing);
      },
    );

    testWidgets(
      'compactCard variant renders centered avatar, identity tag, and compact metric',
      (tester) async {
        final registry = await _createRegistry();
        final creator = _sampleCreator();

        await tester.pumpWidget(
          _wrap(
            SizedBox(
              width: 140,
              child: WowCreatorTile(
                registry: registry,
                instanceId: 'pixiv.1',
                creator: creator,
                variant: WowCreatorTileVariant.compactCard,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('wow-creator-compact:123456')),
          findsOneWidget,
        );
        expect(find.text('白雪画师'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('creator-compact-identity')),
          findsOneWidget,
        );
        expect(find.text('1.3万 粉丝'), findsOneWidget);
      },
    );
  });
}
