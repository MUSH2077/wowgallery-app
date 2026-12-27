import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/creator_library_actions.dart';
import 'package:wowgallery/features/source_host/gallery_catalog.dart';
import 'package:wowgallery/features/source_host/gallery_detail_layout.dart';
import 'package:wowgallery/features/source_host/wow_creator_tile.dart';
import 'package:wowgallery/features/source_host/gallery_detail_preview.dart';
import 'package:wowgallery/features/source_host/gallery_preview_origin.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'gallery_preview_settings_test.dart' show PreviewRegistry, app;
import 'source_host_test.dart' show fixture;

class DeclaredBodyRegistry extends PreviewRegistry {
  DeclaredBodyRegistry(super.store, super.file);

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'describe') {
      result['presentation'] = {
        'work.information': {
          'blocks': [
            {
              'id': 'body',
              'type': 'body',
              'label': 'Declared body',
              'dataKey': 'description',
            },
          ],
        },
      };
    }
    return result;
  }
}

void main() {
  testWidgets(
    'video detail renders when the feed cover ID is absent from fresh media',
    (tester) async {
      final registry = PreviewRegistry((await fixture()).store, File('unused'));
      final feed = SourceWork.fromJson('sample.one', {
        'id': 'video',
        'type': 'video',
        'title': 'Feed video',
        'assets': [
          {'id': 'cover', 'mimeType': 'image/jpeg'},
        ],
      });
      registry.customWork = SourceWork.fromJson(feed.instanceId, {
        'id': feed.id,
        'type': 'video',
        'title': 'Fresh video detail',
        'assets': [
          {'id': '43208608065', 'mimeType': 'video/mp4', 'formatCatalog': true},
        ],
      });
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(32, 18);
      picture.dispose();
      final data = GalleryDetailRouteData.fromCard(
        registry,
        feed,
        preview: GalleryDetailPreview.capture(
          registry,
          feed,
          registry.browseSessionContext(feed.instanceId),
        ),
        origin: GalleryPreviewOrigin(
          const Rect.fromLTWH(10, 10, 64, 36),
          image,
          1,
        ),
      );
      expect(data.transition, isNotNull);
      addTearDown(data.transition!.dispose);
      await tester.pumpWidget(
        app(
          registry,
          SourceWorkDetail(
            feed.ref,
            preview: data.preview,
            transition: data.transition,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Fresh video detail'), findsOneWidget);
      expect(data.transition!.current, isFalse);
    },
  );

  testWidgets(
    'video header stays expanded while playing and keeps its child when paused',
    (tester) async {
      final scroll = ScrollController();
      final playing = ValueNotifier(true);
      addTearDown(scroll.dispose);
      addTearDown(playing.dispose);
      const video = ValueKey('video surface');
      const details = ValueKey('video details');
      final work = SourceWork.fromJson('sample.one', {
        'id': 'ugc',
        'title': 'Pinned video',
      });
      Future<void> openHeader() => scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryDetailLayout(
              work: work,
              media: const ColoredBox(key: video, color: Colors.black),
              information: const [],
              mediaScrollController: scroll,
              videoHeader: (
                title: work.title,
                aspectRatio: 16 / 9,
                playback: playing,
                isPlaying: () => playing.value,
                thumbnail: const SizedBox(),
                expand: openHeader,
                play: () {},
              ),
              panel: ListView.builder(
                key: details,
                primary: true,
                itemExtent: 50,
                itemCount: 35,
                itemBuilder: (_, index) => Text('Comment $index'),
              ),
            ),
          ),
        ),
      );
      final media = tester.element(find.byKey(video));
      await tester.drag(find.byKey(details), const Offset(0, -450));
      await tester.pumpAndSettle();
      expect(scroll.offset, 0);
      expect(find.text('Pinned video'), findsNothing);
      playing.value = false;
      await tester.pump();
      await tester.drag(find.byKey(details), const Offset(0, -450));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(find.text('Pinned video'), findsOneWidget);
      expect(
        tester.element(find.byKey(video, skipOffstage: false)),
        same(media),
      );
      await tester.tap(find.text('Pinned video'));
      await tester.pumpAndSettle();
      expect(scroll.offset, 0);
      expect(playing.value, isFalse);
      expect(tester.element(find.byKey(video)), same(media));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'a post author name remains visible without a navigable identity',
    (tester) async {
      final registry = PreviewRegistry((await fixture()).store, File('unused'));
      registry.customWork = SourceWork.fromJson('sample.one', {
        'id': 'name-only',
        'type': 'post',
        'title': 'Post title',
        'creator': {'displayName': 'Author without ID'},
      });
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Author without ID'), findsOneWidget);
      final tile = find.ancestor(
        of: find.text('Author without ID'),
        matching: find.byType(WowCreatorTile),
      );
      expect(tile, findsOneWidget);
      for (final ink in tester.widgetList<InkWell>(
        find.descendant(of: tile, matching: find.byType(InkWell)),
      )) {
        expect(ink.onTap, isNull);
      }
      expect(
        find.descendant(of: tile, matching: find.byType(AuthorLibraryButton)),
        findsNothing,
      );
      expect(
        find.descendant(of: tile, matching: find.byType(GalleryFollowButton)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'post details retain one creator and the original media-first layout',
    (tester) async {
      final registry = PreviewRegistry((await fixture()).store, File('unused'));
      registry.customWork = SourceWork.fromJson('sample.one', {
        'id': 'post',
        'type': 'post',
        'title': 'Original title',
        'description': 'https://s.test/sample',
        'creator': {'id': 'author', 'name': 'NORIO'},
        'assets': [
          {'id': 'image', 'width': 800, 'height': 200},
        ],
      });
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref)),
      );
      await tester.pumpAndSettle();

      expect(find.text('NORIO'), findsOneWidget);
      expect(
        find.textContaining('https://s.test/sample', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('阅读方式'), findsNothing);
      expect(find.text('开始或继续阅读'), findsNothing);
      expect(
        tester.getTopLeft(find.byType(SourceImage).first).dy,
        lessThan(tester.getTopLeft(find.text('Original title')).dy),
      );
      expect(registry.work.type, 'post');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'basic details keep own body once and ignore withdrawn quote cards',
    (tester) async {
      for (final kind in ['post', 'unknown']) {
        final registry = DeclaredBodyRegistry(
          (await fixture()).store,
          File('unused'),
        );
        registry.customWork = SourceWork.fromJson('sample.one', {
          'id': kind,
          'contentKind': kind,
          'title': 'Original title',
          'description': 'Original body',
          'creator': {'id': 'author', 'name': 'Author'},
          'assets': [
            {'id': 'image', 'width': 800, 'height': 100},
          ],
          'references': [
            {
              'id': 'quote',
              'description': 'Quoted body',
              'creator': {'name': 'Quoted author'},
              'assets': [
                {'id': 'quoted-image', 'width': 800, 'height': 100},
              ],
            },
          ],
        });
        await tester.pumpWidget(
          app(registry, SourceWorkDetail(registry.work.ref)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Declared body'), findsOneWidget);
        expect(
          find.textContaining('Original body', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining('Quoted body', findRichText: true),
          findsNothing,
        );
        expect(find.text('Author'), findsOneWidget);
        expect(find.text('Quoted author'), findsNothing);
        expect(find.byType(SourceImage), findsOneWidget);
        expect(registry.work.data['contentKind'], kind);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'returning from an attachment preserves the post scroll position after rebuilding',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, set) => Scaffold(
              body: GalleryDetailLayout(
                work: SourceWork.fromJson('one', {
                  'id': 'post',
                  'contentKind': 'post',
                  'title': 'Post',
                  'description': 'Original body',
                }),
                information: const [],
                media: Column(
                  children: [
                    for (var i = 0; i < 15; i++)
                      SizedBox(height: 40, child: Text('Before $i')),
                    TextButton(
                      onPressed: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (context) => Scaffold(
                              body: TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('Close image'),
                              ),
                            ),
                          ),
                        );
                        set(() {});
                      },
                      child: const Text('Open image'),
                    ),
                    for (var i = 0; i < 15; i++)
                      SizedBox(height: 40, child: Text('After $i')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      await tester.ensureVisible(find.text('Open image'));
      await tester.pumpAndSettle();
      final before = position.pixels;
      await tester.tap(find.text('Open image'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close image'));
      await tester.pumpAndSettle();
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels,
        before,
      );
    },
  );
  testWidgets('legacy semantic hints do not alter the basic detail layout', (
    tester,
  ) async {
    for (final kind in ['post', 'unknown', 'illustration', 'comic']) {
      final work = SourceWork.fromJson('one', {
        'id': 'p',
        'title': 'Title',
        'contentKind': kind,
        'description': 'Original body',
        'creator': {'name': 'Author'},
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryDetailLayout(
              work: work,
              media: const Column(children: [Text('Image'), Text('Video')]),
              information: const [
                Text('Author'),
                Text('Original body'),
                Text('Metadata'),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Author'), findsOneWidget);
      expect(find.textContaining('Original body'), findsOneWidget);
      expect(
        tester.getTopLeft(find.textContaining('Original body')).dy,
        greaterThan(tester.getTopLeft(find.text('Video')).dy),
      );
      expect(find.text('Video'), findsOneWidget);
      expect(work.data['contentKind'], kind);
    }
  });
}
