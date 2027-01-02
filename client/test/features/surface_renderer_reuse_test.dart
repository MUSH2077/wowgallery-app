import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/gallery_preview_origin.dart';
import 'package:wowgallery/features/source_host/surface/surface_controller.dart';
import 'package:wowgallery/features/source_host/surface/surface_renderer.dart';
import 'package:wowgallery/features/source_host/surface/surface_spec.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';

void main() {
  testWidgets(
    'SurfaceRenderer reuses WowSearchHero, Hero header, and GalleryPreviewAnchor',
    (tester) async {
      final actions = <SurfaceActionSpec>[];
      final mediaActions = <(SurfaceActionSpec, GalleryPreviewOrigin?)>[];
      final controller = SurfaceController(
        surfaceId: 'discover',
        loader:
            ({
              required surfaceId,
              required params,
              required state,
              required cancellation,
            }) async => {
              'schemaVersion': 1,
              'surfaceId': 'discover',
              'title': 'Discover',
              'layout': {
                'header': {
                  'id': 'search',
                  'type': 'search_header',
                  'stateKey': 'q',
                  'placeholder': 'Search items',
                  'onSubmit': {
                    'type': 'dispatch',
                    'event': 'search',
                    'payload': {},
                  },
                },
                'body': [
                  {
                    'id': 'hero',
                    'type': 'hero_header',
                    'title': 'Featured Artist',
                    'subtitle': 'Weekly pick',
                    'primaryAction': {
                      'label': 'Follow',
                      'action': {'type': 'toast', 'message': 'Followed'},
                    },
                  },
                  {
                    'id': 'grid',
                    'type': 'grid',
                    'columns': 2,
                    'items': [
                      {
                        'itemId': 'work-1',
                        'title': 'Sunrise',
                        'onTap': {'type': 'open_detail', 'itemId': 'work-1'},
                      },
                    ],
                  },
                ],
              },
            },
        actionInvoker:
            ({
              required surfaceId,
              required event,
              required payload,
              required state,
              required cancellation,
            }) async => {},
      );
      addTearDown(controller.dispose);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SurfaceRenderer(
              controller: controller,
              onAction: (action) async => actions.add(action),
              onMediaAction: (action, origin) async {
                mediaActions.add((action, origin));
                origin?.dispose();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // search_header reuses WowSearchHero + WowSearchBar
      expect(find.byType(WowSearchHero), findsOneWidget);
      expect(find.byType(WowSearchBar), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'cat');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(
        actions.any((a) => a.type == 'dispatch' && a.event == 'search'),
        isTrue,
      );

      // hero_header has Hero and >=48dp button
      final heroes = tester.widgetList<Hero>(find.byType(Hero)).toList();
      expect(
        heroes.any((h) => h.tag == 'wow-surface-hero:discover:hero'),
        isTrue,
      );
      final buttonSize = tester.getSize(find.byType(FilledButton));
      expect(buttonSize.height, greaterThanOrEqualTo(48));

      // media_card wraps GalleryPreviewAnchor and triggers onMediaAction
      expect(find.byType(GalleryPreviewAnchor), findsOneWidget);
      await tester.ensureVisible(find.text('Sunrise'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sunrise'));
      await tester.pump();
      expect(mediaActions.length, 1);
      expect(mediaActions.first.$1.type, 'open_detail');
      expect(mediaActions.first.$1.itemId, 'work-1');
    },
  );

  testWidgets('SurfaceRenderer delegates cover and avatar to imageBuilder', (
    tester,
  ) async {
    final requested = <String>[];
    final controller = SurfaceController(
      surfaceId: 'feed',
      loader:
          ({
            required surfaceId,
            required params,
            required state,
            required cancellation,
          }) async => {
            'schemaVersion': 1,
            'surfaceId': 'feed',
            'title': 'Feed',
            'layout': {
              'body': [
                {
                  'id': 'artist',
                  'type': 'hero_header',
                  'title': 'Painter',
                  'avatar': {'url': 'https://example.test/artist.png'},
                },
                {
                  'id': 'grid',
                  'type': 'grid',
                  'columns': 2,
                  'items': [
                    {
                      'itemId': 'w-1',
                      'title': 'Sunset',
                      'cover': {
                        'url': 'https://example.test/sunset.png',
                        'aspectRatio': 1.0,
                      },
                    },
                  ],
                },
              ],
            },
          },
      actionInvoker:
          ({
            required surfaceId,
            required event,
            required payload,
            required state,
            required cancellation,
          }) async => {},
    );
    addTearDown(controller.dispose);
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SurfaceRenderer(
            controller: controller,
            onAction: (_) async {},
            imageBuilder:
                (
                  context,
                  image, {
                  itemId,
                  fit = BoxFit.cover,
                  isAvatar = false,
                }) {
                  requested.add(
                    '${isAvatar ? 'avatar' : 'cover'}:${image.url}',
                  );
                  return ColoredBox(
                    key: ValueKey(
                      'img:$itemId:${isAvatar ? 'avatar' : 'cover'}',
                    ),
                    color: isAvatar ? Colors.purple : Colors.orange,
                  );
                },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(requested, contains('avatar:https://example.test/artist.png'));
    expect(requested, contains('cover:https://example.test/sunset.png'));
    expect(find.byKey(const ValueKey('img:artist:avatar')), findsOneWidget);
    expect(find.byKey(const ValueKey('img:w-1:cover')), findsOneWidget);
    expect(find.byIcon(Icons.photo_outlined), findsNothing);
  });
}
