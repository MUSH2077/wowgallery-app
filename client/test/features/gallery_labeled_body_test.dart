import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_regions.dart';
import 'package:wowgallery/features/source_host/gallery_detail_info.dart';
import 'package:wowgallery/features/source_host/gallery_creator_header.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'gallery_preview_settings_test.dart' show PreviewRegistry, app;
import 'source_host_test.dart' show fixture;

class EmptyStatsRegistry extends PreviewRegistry {
  EmptyStatsRegistry(super.store, super.file);
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'creator') {
      return {'id': 'artist', 'name': 'artist', 'statistics': []};
    }
    if (operation == 'creatorWorks') return {'items': []};
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'describe') {
      result['operations'] = ['creator', 'creatorWorks'];
      result['actions'] = [];
    }
    return result;
  }
}

void main() {
  testWidgets(
    'an explicitly empty creator statistics list reserves no text row',
    (tester) async {
      final registry = EmptyStatsRegistry(
        (await fixture()).store,
        File('unused'),
      );
      await tester.pumpWidget(
        app(registry, const SourceCreator(CreatorRef('sample.one', 'artist'))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('资料'));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate((widget) => widget is Text && widget.data == ''),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'creator header without supplied images does not reserve an avatar placeholder',
    (tester) async {
      final registry = PreviewRegistry((await fixture()).store, File('unused'));
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryCreatorHeader(
              registry,
              const CreatorRef('sample.one', 'artist'),
              {'name': 'artist'},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.person_outline), findsNothing);
      expect(tester.getSize(find.byType(GalleryCreatorHeader)).height, 0);
    },
  );

  testWidgets(
    'a supplied cover or avatar uses the unified with-cover header geometry',
    (tester) async {
      final registry = PreviewRegistry((await fixture()).store, File('unused'));
      for (final kind in ['background', 'avatar']) {
        await tester.pumpWidget(
          app(
            registry,
            Scaffold(
              body: GalleryCreatorHeader(
                registry,
                const CreatorRef('sample.one', 'artist'),
                {'name': 'artist', '${kind}Url': 'https://example.test/image'},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SourceImage), findsOneWidget);
        expect(find.byIcon(Icons.person_outline), findsNothing);
        expect(
          tester.getSize(find.byType(GalleryCreatorHeader)).height,
          kind == 'background' ? 204 : 236,
        );
        if (kind == 'avatar') {
          // Avatar always lands on the left (16dp inset), never centered.
          final avatarHeroRect = tester.getRect(find.byType(Hero));
          expect(avatarHeroRect.left, closeTo(20, 1));
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'creator editing and failure states retain an image target without media',
    (tester) async {
      final registry = PreviewRegistry((await fixture()).store, File('unused'));
      var selected = false;
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryCreatorHeader(
              registry,
              const CreatorRef('sample.one', 'artist'),
              {'name': 'artist'},
              onAvatarLongPress: () => selected = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.person_outline), findsOneWidget);
      await tester.longPress(find.byIcon(Icons.person_outline));
      expect(selected, isTrue);

      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryCreatorHeader(
              registry,
              const CreatorRef('sample.one', 'artist'),
              {'name': 'artist'},
              headerImage: const GalleryCreatorImage(
                null,
                {},
                status: 'Read failed',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Read failed'), findsWidgets);
      expect(find.byIcon(Icons.person_outline), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'body labels distinguish original and translation and hide empty sections',
    (tester) async {
      final registry = PreviewRegistry((await fixture()).store, File('unused'));
      final description = SourceDescription.fromJson({
        'presentation': {
          'work.information': {
            'blocks': [
              {
                'id': 'original',
                'type': 'body',
                'label': 'Original',
                'dataKey': 'commentary.original',
              },
              {
                'id': 'translation',
                'type': 'body',
                'label': 'Translation',
                'dataKey': 'commentary.translated',
              },
              {
                'id': 'empty',
                'type': 'body',
                'label': 'Empty translation',
                'dataKey': 'commentary.empty',
              },
            ],
          },
        },
      });
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SingleChildScrollView(
              child: GalleryRegion(
                registry,
                description,
                const WorkRef('sample.one', '42'),
                name: 'work.information',
                entity: {
                  'commentary': {
                    'original': 'Original &lt;dialogue&gt;<br>Second line',
                    'translated':
                        'The sea at night<br><br>A translated description',
                    'empty': '  ',
                  },
                },
              ),
            ),
          ),
          scale: 2,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Original'), findsOneWidget);
      expect(find.text('Translation'), findsOneWidget);
      expect(find.text('Empty translation'), findsNothing);
      expect(
        find.textContaining('Original <dialogue>', findRichText: true),
        findsOneWidget,
      );
      expect(find.byType(GalleryWorkBody), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );
}
