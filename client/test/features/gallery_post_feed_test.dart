import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:wowgallery/shared/widgets/wow_containers.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/gallery_post_card.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/gallery_animation.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/core/host_cache.dart';

import 'source_host_test.dart' show FixtureRegistry, fixture;
import 'gallery_detail_preview_test.dart' show waitForDecodedImage;

Future<void> selectAttachment(WidgetTester tester, int index) async {
  final strip = find.byKey(const Key('post-media-strip')).first;
  final item = find.descendant(
    of: strip,
    matching: find.byKey(ValueKey('post-strip-item:$index')),
  );
  for (var step = 0; item.evaluate().isEmpty && step < 10; step++) {
    await tester.timedDrag(
      strip,
      Offset((index == 0 ? 1 : -1) * tester.getSize(strip).width / 2, 0),
      const Duration(seconds: 1),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(item, findsOneWidget);
  await Scrollable.ensureVisible(tester.element(item), alignment: 0);
  await tester.pump();
}

class PostRegistry extends FixtureRegistry {
  PostRegistry(super.store);
  bool inlineTags = true;
  bool declareInteractionOperations = true;
  final reads = <AssetRef>[];
  final tokens = <CancelToken>[];
  final details = <String>[];
  final gates = <String, Completer<Map<String, dynamic>>>{};
  final cancellations = <PluginCancellation>[];
  File? imageFile;
  Completer<File>? previewImage;
  int leases = 0;
  final writes = <String>[];
  Completer<SourceDescription>? descriptionGate;
  @override
  Future<SourceDescription> describe(SourceInstance instance) =>
      descriptionGate?.future ?? Future.value(cachedDescription(instance.id)!);
  @override
  CacheLease retainMedia(File file) {
    leases++;
    return CacheLease(() => leases--);
  }

  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) {
    reads.add(ref);
    if (cancellation != null) tokens.add(cancellation);
    if (ref.quality == 'medium' && previewImage != null) {
      return previewImage!.future;
    }
    return imageFile == null
        ? Completer<File>().future
        : Future.value(imageFile!);
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    if (operation == 'describe') {
      return Future.value(_declaration);
    }
    if (operation == 'interactionState') {
      calls.add(operation);
      return Future.value({'islike': false, 'isbookmark': false});
    }
    if (operation == 'like' || operation == 'bookmark') {
      writes.add(operation);
      gallery.patch(WorkRef(id, '${parameters['id']}'), {
        'is$operation': parameters['value'],
      });
      return Future.value({
        'confirmed': true,
        'is$operation': parameters['value'],
      });
    }
    if (operation == 'getWork') {
      details.add('$id/${parameters['id']}');
      if (cancellation != null) cancellations.add(cancellation);
      return gates.putIfAbsent('${parameters['id']}', Completer.new).future;
    }
    return super.call(id, operation, parameters, cancellation: cancellation);
  }

  @override
  SourceDescription? cachedDescription(String id) =>
      SourceDescription.fromJson(_declaration);
  Map<String, dynamic> get _declaration => {
    'operations': [
      'search',
      if (declareInteractionOperations) ...[
        'interactionState',
        'like',
        'bookmark',
        'repost',
      ],
    ],
    'search': {'inlineTags': inlineTags},
    'interactions': [
      for (final kind in ['like', 'bookmark', 'repost'])
        {
          'id': kind,
          'label': kind,
          'icon': kind,
          'scope': 'work',
          'read': 'interactionState',
          'operation': kind,
          'stateKey': 'is$kind',
          'countKey': '${kind}s',
          'enabled': kind != 'repost',
          'confirmationRequired': true,
        },
    ],
    'commentEditor': {'read': 'comments'},
  };
}

SourceWork post(
  String id, {
  int pages = 1,
  int loaded = 1,
  bool long = false,
  bool video = false,
  String? body,
}) => SourceWork.fromJson('sample.one', {
  'id': id,
  'title': 'Post $id',
  'description': body,
  'pageUrl': 'https://example.test/$id',
  'creator': {'id': 'creator', 'displayName': 'Author'},
  'pageCount': pages,
  'assets': [
    for (var i = 0; i < loaded; i++)
      {
        'id': '$id-$i',
        'width': 400,
        'height': long ? 8000 : (i.isEven ? 240 : 600),
        if (video) 'mimeType': 'video/mp4',
        if (video) 'thumbnailUrl': 'https://example.test/cover.jpg',
      },
  ],
});

void main() {
  late PostRegistry registry;
  setUp(() async {
    registry = PostRegistry((await fixture()).store);
  });

  Future<void> show(
    WidgetTester tester,
    List<SourceWork> works, {
    bool mixed = true,
    ScrollController? controller,
    VoidCallback? onOpen,
    double scale = 1,
    Size size = const Size(400, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await registry.gallery.setDisplay('sample.one', 'layout', 'post');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: CustomScrollView(
              controller: controller,
              slivers: [
                ListenableBuilder(
                  listenable: registry.gallery,
                  builder: (context, _) => mixed
                      ? SourceWorkSliver.mixed(
                          registry,
                          works,
                          workTap: onOpen == null ? null : (_) => onOpen(),
                          displayOverride: registry.gallery.display(
                            'sample.one',
                          ),
                        )
                      : SourceWorkSliver(
                          registry,
                          'sample.one',
                          works.map((w) => w.data).toList(),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets(
    'cover summary waits for complete media before opening the viewer',
    (tester) async {
      final data = {
        ...post('summary').data,
        'mediaComplete': false,
        'isOriginal': false,
        'repostedBy': {'id': 'reposter', 'name': 'Reposter'},
        'repostText': 'Shared note',
        'repostPageUrl': 'https://example.test/repost',
      }..remove('pageCount');
      final directory = Directory.systemTemp.createTempSync('summary-feed-');
      addTearDown(() => directory.delete(recursive: true));
      final summary = SourceWork.fromJson('sample.one', data);
      final restored = (await tester.runAsync(() async {
        final library = LocalFavoriteStore(directory);
        await library.load();
        await library.add(summary, registry.store.find('sample.one'));
        return SourceWork.fromJson(
          'sample.one',
          library.find(summary.ref)!.snapshot,
        );
      }))!;
      expect(restored.mediaComplete, isFalse);
      // The library retains the original work; list-only repost context belongs
      // to this occurrence rather than the imported original.
      await show(tester, [
        SourceWork.fromJson('sample.one', {
          ...restored.data,
          'isOriginal': false,
          'repostedBy': data['repostedBy'],
          'repostText': data['repostText'],
          'repostPageUrl': data['repostPageUrl'],
        }),
      ]);
      expect(registry.details, isEmpty);
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.pump();
      expect(registry.details, ['sample.one/summary']);
      expect(find.byType(SourceMediaViewer), findsNothing);
      registry.gates['summary']!.complete(
        post('summary', pages: 2, loaded: 2).data,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester
            .widget<SourceMediaViewer>(find.byType(SourceMediaViewer))
            .work
            .assets,
        hasLength(2),
      );
      Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Reposter'), findsOneWidget);
      expect(find.text('Shared note'), findsOneWidget);
    },
  );

  testWidgets(
    'post feed displays reposter and their note without changing the author',
    (tester) async {
      await show(tester, [
        SourceWork.fromJson('sample.one', {
          ...post('original').data,
          'isOriginal': false,
          'repostedBy': {'id': 'reposter', 'name': 'Reposter'},
          'repostText': 'Shared note',
          'repostPageUrl': 'https://example.test/repost',
        }),
      ]);
      expect(find.textContaining('Reposter'), findsOneWidget);
      expect(find.text('Shared note'), findsOneWidget);
      expect(find.text('Author'), findsOneWidget);
      expect(registry.details, isEmpty);
    },
  );

  testWidgets(
    'post long press opens actions and retains the selected attachment',
    (tester) async {
      registry.imageFile = File('test/fixtures/card_preview_two_frames.gif');
      registry.previewImage = Completer<File>();
      addTearDown(registry.disposeCache);
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      await show(tester, [post('continuity', pages: 2, loaded: 2)]);
      await selectAttachment(tester, 1);
      await tester.pump(const Duration(milliseconds: 500));
      final selected = find.descendant(
        of: find.byKey(const ValueKey('post-media:1')),
        matching: find.byType(RawImage),
      );
      final wait = await waitForDecodedImage(
        tester,
        until: () => selected.evaluate().any(
          (e) => (e.widget as RawImage).image != null,
        ),
      );
      expect(selected, findsOneWidget, reason: wait);
      final reads = registry.reads.length;
      await tester.longPress(find.byKey(const ValueKey('post-media:1')));
      await tester.pumpAndSettle();
      expect(find.byType(WowActionSheet), findsOneWidget);
      expect(find.byKey(const Key('card-preview-open')), findsNothing);
      expect(registry.reads, hasLength(reads));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(selected, findsOneWidget);
    },
  );

  testWidgets(
    'post taps route body, whitespace, creator and hashtag independently',
    (tester) async {
      final work = SourceWork.fromJson('sample.one', {
        ...post('routes').data,
        'descriptionHtml':
            '正文 <a href="https://example.test/tag/art" data-search-query="#插画">#插画</a>',
        'creator': {
          'id': 'creator',
          'displayName': 'Author',
          'avatarUrl': 'https://example.test/avatar',
        },
      });
      await registry.gallery.setDisplay('sample.one', 'layout', 'post');
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 400,
                  child: SourceWorkCard(registry, work),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/sources/:instance/works/:id',
            builder: (_, state) =>
                Scaffold(body: Text('DETAIL:${state.pathParameters['id']}')),
          ),
          GoRoute(
            path: '/sources/:instance/creators/:id',
            builder: (_, state) =>
                Scaffold(body: Text('CREATOR:${state.pathParameters['id']}')),
          ),
          GoRoute(
            path: '/sources/:instance/browse/search',
            builder: (_, state) => Scaffold(
              body: Text(
                'SEARCH:${state.pathParameters['instance']}:${state.uri.queryParameters['query']}',
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      await tester.pump();
      Future<void> back() async {
        router.pop();
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }

      await tester.tap(find.text('Author'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('CREATOR:creator'), findsOneWidget);
      await back();
      final avatar = find.byType(ClipOval).first;
      await tester.tap(avatar);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('CREATOR:creator'), findsOneWidget);
      await back();
      // Right of the short username is card background, not a user target.
      final card = tester.getRect(find.byType(GalleryPostCard));
      final author = tester.getRect(find.text('Author'));
      await tester.tapAt(Offset(card.right - 20, author.center.dy));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('DETAIL:routes'), findsOneWidget);
      await back();
      Future<void> tapText(int start, int end) async {
        final finder = find.text('正文 #插画', findRichText: true);
        final paragraph = tester.renderObject<RenderParagraph>(finder);
        final box = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: start, extentOffset: end),
            )
            .first;
        await tester.tapAt(paragraph.localToGlobal(box.toRect().center));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      await tapText(0, 2);
      expect(find.text('DETAIL:routes'), findsOneWidget);
      await back();
      await tapText(3, 6);
      expect(find.text('SEARCH:sample.one:#插画'), findsOneWidget);
      await back();
      expect(registry.details, isEmpty);
      expect(registry.writes, isEmpty);
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.pump();
      await tester.pump();
      expect(find.byType(SourceMediaViewer), findsOneWidget);
      expect(find.text('DETAIL:routes'), findsNothing);
      Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(registry.details, isEmpty);
      await tester.longPress(find.byKey(const ValueKey('post-media:0')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(WowActionSheet), findsOneWidget);
      expect(find.text('DETAIL:routes'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'body-only post links blue hashtags and preserves other source titles',
    (tester) async {
      registry.inlineTags = false;
      final launched = <Map<dynamic, dynamic>>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'launch') launched.add(call.arguments as Map);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await show(tester, [
        SourceWork.fromJson('sample.one', {
          ...post('body', loaded: 0).data,
          'title': '重复标题不应展示',
          'titleIsDescription': true,
          'description': '作品 #插画',
          'descriptionHtml':
              '作品 <a href="https://social.example/hashtag/%E6%8F%92%E7%94%BB" data-search-query="#插画">#插画</a>',
        }),
      ]);
      expect(find.text('重复标题不应展示'), findsNothing);
      final text = tester.widget<RichText>(
        find.text('作品 #插画', findRichText: true),
      );
      final spans = <TextSpan>[];
      text.text.visitChildren((span) {
        if (span is TextSpan && span.text == '#插画') spans.add(span);
        return true;
      });
      expect(spans.single.text, '#插画');
      expect(spans.single.style!.color, Colors.blue);
      (spans.single.recognizer as TapGestureRecognizer).onTap!();
      await tester.pump();
      expect(
        launched.single['url'],
        'https://social.example/hashtag/%E6%8F%92%E7%94%BB',
      );
      expect(registry.details, isEmpty);
      await show(tester, [post('ordinary', loaded: 0, body: '独立正文')]);
      expect(find.text('Post ordinary'), findsOneWidget);
      expect(find.text('独立正文'), findsOneWidget);
    },
  );

  testWidgets(
    'counts accompany matching actions including disabled repost without extra reads',
    (tester) async {
      await show(
        tester,
        [
          SourceWork.fromJson('sample.one', {
            ...post('counts', loaded: 0).data,
            'stats': {
              'likes': 12,
              'bookmarks': 0,
              'reposts': 34,
              'replies': 56,
              'views': '789',
            },
          }),
        ],
        scale: 2,
        size: const Size(320, 800),
      );
      for (final value in ['12', '0', '34', '56', '789']) {
        expect(find.text(value), findsOneWidget);
      }
      expect(
        tester
            .widget<IconButton>(find.widgetWithText(IconButton, '34'))
            .onPressed,
        isNull,
      );
      expect(find.byIcon(Icons.bar_chart_outlined), findsOneWidget);
      expect(find.widgetWithText(IconButton, '56'), findsNothing);
      expect(registry.calls.where((c) => c != 'describe'), isEmpty);
      expect(registry.details, isEmpty);
      expect(tester.takeException(), isNull);
      await show(tester, [post('missing-counts', loaded: 0)]);
      expect(find.byIcon(Icons.bar_chart_outlined), findsNothing);
      expect(find.text('0'), findsNothing);
    },
  );

  for (final kind in ['ugoira', 'frameAnimation']) {
    testWidgets('complete $kind cover hydrates playback only on open', (
      tester,
    ) async {
      final work = SourceWork.fromJson('sample.one', {
        ...post('animation').data,
        'assets': [
          {...post('animation').assets.single, 'kind': kind},
        ],
      });
      await show(tester, [work]);
      expect(registry.details, isEmpty);
      expect(registry.reads.any((ref) => ref.quality == 'animation'), isFalse);
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.pump();
      expect(registry.details, ['sample.one/animation']);
      expect(find.byType(SourceMediaViewer), findsNothing);
      final animation = {
        'resource': {
          'kind': 'http',
          'locator': 'https://example.test/frames.zip',
        },
        'frames': [
          {'file': '0.jpg', 'delayMs': 100},
        ],
      };
      registry.gates['animation']!.complete({
        ...work.data,
        'animation': animation,
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(SourceAnimation), findsOneWidget);
      expect(
        tester
            .widget<SourceMediaViewer>(find.byType(SourceMediaViewer))
            .work
            .data['animation'],
        animation,
      );
      expect(registry.details, hasLength(1));
      expect(registry.reads.any((ref) => ref.quality == 'animation'), isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final outcome in ['known', 'missing', 'stale']) {
    testWidgets('frame animation open handles $outcome playback metadata', (
      tester,
    ) async {
      final animation = {
        'resource': {
          'kind': 'http',
          'locator': 'https://example.test/frames.zip',
        },
        'frames': [
          {'file': '0.jpg', 'delayMs': 100},
        ],
      };
      final work = SourceWork.fromJson('sample.one', {
        ...post('animation').data,
        'assets': [
          {...post('animation').assets.single, 'kind': 'frameAnimation'},
        ],
        if (outcome == 'known') 'animation': animation,
      });
      await show(tester, [work]);
      expect(registry.details, isEmpty);
      expect(registry.reads.any((ref) => ref.quality == 'animation'), isFalse);
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.pump();
      if (outcome == 'known') {
        await tester.pump(const Duration(milliseconds: 400));
        expect(registry.details, isEmpty);
        expect(find.byType(SourceAnimation), findsOneWidget);
      } else {
        expect(registry.details, ['sample.one/animation']);
        expect(find.byType(SourceMediaViewer), findsNothing);
        if (outcome == 'stale') {
          await registry.invalidateAccount('sample.one');
        }
        registry.gates['animation']!.complete({
          ...work.data,
          if (outcome == 'stale') 'animation': animation,
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(SourceMediaViewer), findsNothing);
        expect(
          registry.reads.any((ref) => ref.quality == 'animation'),
          isFalse,
        );
        if (outcome == 'missing') {
          registry.gates['animation'] = Completer();
          await tester.tap(find.byKey(const ValueKey('post-media:0')));
          await tester.pump();
          expect(registry.details, hasLength(2));
          registry.gates['animation']!.complete({
            ...work.data,
            'animation': animation,
          });
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byType(SourceAnimation), findsOneWidget);
        } else {
          expect(registry.cancellations.single.isCancelled, isTrue);
        }
      }
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  }

  for (final mixed in [false, true]) {
    testWidgets(
      'post feed is shared and lazy without detail or interaction reads mixed=$mixed',
      (tester) async {
        await show(
          tester,
          List.generate(100, (i) => post('$i', pages: 4)),
          mixed: mixed,
        );
        expect(find.byType(GalleryPostCard), findsWidgets);
        expect(registry.details, isEmpty);
        expect(registry.calls.where((c) => c != 'describe'), isEmpty);
        expect(registry.reads.length, lessThan(12));
        expect(registry.reads.every((r) => r.quality == 'thumbnail'), isTrue);
        expect(find.text('1/4'), findsWidgets);
        expect(find.byTooltip('like · 状态待确认'), findsWidgets);
        expect(find.byTooltip('bookmark · 状态待确认'), findsWidgets);
        expect(find.byTooltip('repost · 状态待确认'), findsWidgets);
        expect(find.byTooltip('星标'), findsNothing);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
        await tester.pump(const Duration(milliseconds: 300));
        expect(registry.details, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'multi-page swipe hydrates only this post, stays local and preserves height/order',
    (tester) async {
      await show(tester, [post('a', pages: 3), post('b', pages: 8)]);
      final pager = find.byKey(const Key('post-media-strip')).first;
      final height = tester.getSize(pager).height;
      final mediaTop = tester.getTopLeft(pager).dy;
      await tester.timedDrag(
        pager,
        const Offset(-200, 0),
        const Duration(seconds: 1),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(registry.details, ['sample.one/a']);
      expect(find.text('Post b'), findsOneWidget);
      registry.gates['a']!.complete(
        post(
          'a',
          pages: 3,
          loaded: 3,
          body: 'Full detail text must not move the feed',
        ).data,
      );
      await tester.pump();
      await tester.pump();
      expect(
        tester.getSize(find.byKey(const Key('post-media-strip')).first).height,
        height,
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('post-media-strip')).first).dy,
        mediaTop,
      );
      expect(
        find.text('Full detail text must not move the feed'),
        findsNothing,
      );
      expect(find.text('2/3'), findsOneWidget);
      expect(
        registry.reads.where((r) => r.work.id == 'a').map((r) => r.id),
        contains('a-1'),
      );
      final c = tester
          .widget<ListView>(find.byKey(const Key('post-media-strip')).first)
          .controller!;
      for (var i = 0; i < 30 && c.position.isScrollingNotifier.value; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(c.position.isScrollingNotifier.value, isFalse);
      await tester.longPress(find.byKey(const ValueKey('post-media:1')).first);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(WowActionSheet), findsOneWidget);
      expect(find.byKey(const Key('card-preview-open')), findsNothing);
      expect(registry.details, ['sample.one/a']);
      await tester.binding.handlePopRoute();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.text('2/3'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('post-media:1')).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final viewer = tester.widget<SourceMediaViewer>(
        find.byType(SourceMediaViewer),
      );
      expect(viewer.initial, 1);
      expect(viewer.work.assets.map((a) => a['id']), ['a-0', 'a-1', 'a-2']);
      Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(SourceMediaViewer), findsNothing);
      expect(find.text('2/3'), findsOneWidget);
      expect(registry.details, ['sample.one/a']);
      expect(tester.takeException(), isNull);
    },
  );

  for (final fail in [false, true]) {
    testWidgets(
      'opening a cover joins in-flight attachment hydration fail=$fail',
      (tester) async {
        await show(tester, [post('a', pages: 3)]);
        await tester.tap(find.text('加载多图'));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('post-media:0')));
        await tester.tap(find.byKey(const ValueKey('post-media:0')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(registry.details, ['sample.one/a']);
        expect(find.byType(SourceMediaViewer), findsNothing);
        if (fail) {
          registry.gates['a']!.completeError(
            const PluginExecutionException(
              'synthetic failure',
              code: 'network',
            ),
          );
        } else {
          registry.gates['a']!.complete(post('a', pages: 3, loaded: 3).data);
        }
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 400));
        }
        if (fail) {
          expect(find.byType(SourceMediaViewer), findsNothing);
          expect(find.text('重试附件'), findsWidgets);
          expect(find.text('详情'), findsNothing);
          expect(find.byTooltip('作品菜单'), findsOneWidget);
        } else {
          final viewer = tester.widget<SourceMediaViewer>(
            find.byType(SourceMediaViewer),
          );
          expect(
            find.byType(SourceMediaViewer, skipOffstage: false),
            findsOneWidget,
          );
          expect(viewer.initial, 0);
          expect(viewer.work.assets.length, 3);
        }
        expect(registry.details, ['sample.one/a']);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('an attachment round trip cancels the original open intent', (
    tester,
  ) async {
    await show(tester, [post('a', pages: 3)]);
    await tester.tap(find.byKey(const ValueKey('post-media:0')));
    await tester.pump();
    await selectAttachment(tester, 1);
    await selectAttachment(tester, 0);
    registry.gates['a']!.complete(post('a', pages: 3, loaded: 3).data);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.byType(SourceMediaViewer), findsNothing);
    expect(registry.details, ['sample.one/a']);
    await tester.tap(find.byKey(const ValueKey('post-media:0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SourceMediaViewer), findsOneWidget);
  });

  testWidgets('a route round trip cancels the original open intent', (
    tester,
  ) async {
    await show(tester, [post('a', pages: 3)]);
    await tester.tap(find.byKey(const ValueKey('post-media:0')));
    await tester.pump();
    final navigator = Navigator.of(
      tester.element(find.byType(GalleryPostCard)),
    );
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Other page')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    registry.gates['a']!.complete(post('a', pages: 3, loaded: 3).data);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.byType(SourceMediaViewer), findsNothing);
    await tester.tap(find.byKey(const ValueKey('post-media:0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SourceMediaViewer), findsOneWidget);
  });

  testWidgets(
    'same-work refresh updates attachments without remounting the card',
    (tester) async {
      await show(tester, [post('a')]);
      await show(tester, [post('a', pages: 2, loaded: 2)]);
      expect(find.text('1/2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final viewer = tester.widget<SourceMediaViewer>(
        find.byType(SourceMediaViewer),
      );
      expect(viewer.work.assets.map((asset) => asset['id']), ['a-0', 'a-1']);
      expect(registry.details, isEmpty);
    },
  );

  testWidgets(
    'refresh rejects old hydration and keeps the latest media record',
    (tester) async {
      await show(tester, [post('a', pages: 3)]);
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.pump();
      final staleRequest = registry.gates['a']!;
      await show(tester, [post('a', pages: 2, loaded: 2)]);
      expect(registry.cancellations.single.isCancelled, isTrue);
      staleRequest.complete(post('a', pages: 3, loaded: 3).data);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(find.byType(SourceMediaViewer), findsNothing);
      expect(find.text('1/2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester
            .widget<SourceMediaViewer>(find.byType(SourceMediaViewer))
            .work
            .assets
            .length,
        2,
      );
    },
  );

  testWidgets(
    'interaction updates retain hydrated attachments and current page',
    (tester) async {
      await show(tester, [post('a', pages: 3)]);
      await tester.tap(find.text('加载多图'));
      await tester.pump();
      registry.gates['a']!.complete(post('a', pages: 3, loaded: 3).data);
      await tester.pump();
      await tester.pump();
      await selectAttachment(tester, 1);
      registry.gallery.patch(const WorkRef('sample.one', 'a'), {
        'islike': true,
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('2/3'), findsOneWidget);
      expect(find.byKey(const ValueKey('post-media:1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('post-media:1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final viewer = tester.widget<SourceMediaViewer>(
        find.byType(SourceMediaViewer),
      );
      expect(viewer.initial, 1);
      expect(viewer.work.assets.length, 3);
      expect(registry.details, ['sample.one/a']);
    },
  );

  testWidgets('refresh retains a valid page and clamps removed attachments', (
    tester,
  ) async {
    await show(tester, [post('a', pages: 3, loaded: 3)]);
    await selectAttachment(tester, 1);
    await show(tester, [post('a', pages: 4, loaded: 4)]);
    expect(find.text('2/4'), findsOneWidget);
    await selectAttachment(tester, 3);
    await show(tester, [post('a', pages: 2, loaded: 2)]);
    await tester.pump();
    expect(find.text('2/2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('post-media:1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.widget<SourceMediaViewer>(find.byType(SourceMediaViewer)).initial,
      1,
    );
  });

  testWidgets(
    'a stale hydration completion cannot replace a refreshed request',
    (tester) async {
      await show(tester, [post('a', pages: 3)]);
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.pump();
      final stale = registry.gates['a']!;
      await show(tester, [post('a', pages: 2)]);
      final current = registry.gates['a'] = Completer<Map<String, dynamic>>();
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.pump();
      stale.complete(post('a', pages: 3, loaded: 3).data);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('post-media:0')));
      await tester.pump();
      expect(registry.details, ['sample.one/a', 'sample.one/a']);
      expect(find.byType(SourceMediaViewer), findsNothing);
      current.complete(post('a', pages: 2, loaded: 2).data);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(
        tester
            .widget<SourceMediaViewer>(find.byType(SourceMediaViewer))
            .work
            .assets
            .length,
        2,
      );
    },
  );

  for (final rating in ['safe', 'explicit']) {
    for (final refresh in [false, true]) {
      testWidgets(
        'rating $rating retains selected attachment refresh=$refresh',
        (tester) async {
          await registry.gallery.setDisplay(
            'sample.one',
            'restrictedMask',
            true,
          );
          await show(tester, [post('a', pages: 3, loaded: refresh ? 3 : 1)]);
          await selectAttachment(tester, 1);
          await tester.pump(const Duration(milliseconds: 10));
          expect(find.text('2/3'), findsOneWidget);
          final updated = SourceWork.fromJson('sample.one', {
            ...post('a', pages: 3, loaded: 3).data,
            'rating': rating,
          });
          if (refresh) {
            await show(tester, [updated]);
          } else {
            expect(registry.details, ['sample.one/a']);
            registry.gates['a']!.complete(updated.data);
            await tester.pump();
            await tester.pump();
          }
          if (rating == 'explicit') {
            expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
            await tester.tap(find.byIcon(Icons.visibility_off_outlined));
            await tester.pump();
          }
          expect(
            find.byKey(const ValueKey('post-media:1')).hitTestable(),
            findsOneWidget,
          );
          expect(find.text('2/3'), findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('post-media:1')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          final viewer = tester.widget<SourceMediaViewer>(
            find.byType(SourceMediaViewer),
          );
          expect(viewer.initial, 1);
          expect(viewer.work.assets[viewer.initial]['id'], 'a-1');
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final page in [1, 2]) {
    for (final reveal in [false, true]) {
      testWidgets('mask toggle retains attachment $page reveal=$reveal', (
        tester,
      ) async {
        await registry.gallery.setDisplay(
          'sample.one',
          'restrictedMask',
          false,
        );
        await show(tester, [
          SourceWork.fromJson('sample.one', {
            ...post('a', pages: 3, loaded: 3).data,
            'rating': 'explicit',
          }),
        ]);
        await selectAttachment(tester, page);
        expect(find.text('${page + 1}/3'), findsOneWidget);
        await registry.gallery.setDisplay('sample.one', 'restrictedMask', true);
        await tester.pump();
        expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
        if (reveal) {
          await tester.tap(find.byIcon(Icons.visibility_off_outlined));
        } else {
          await registry.gallery.setDisplay(
            'sample.one',
            'restrictedMask',
            false,
          );
        }
        await tester.pump();
        expect(
          find.byKey(ValueKey('post-media:$page')).hitTestable(),
          findsOneWidget,
        );
        expect(find.text('${page + 1}/3'), findsOneWidget);
        await tester.tap(find.byKey(ValueKey('post-media:$page')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final viewer = tester.widget<SourceMediaViewer>(
          find.byType(SourceMediaViewer),
        );
        expect(viewer.initial, page);
        expect(viewer.work.assets[viewer.initial]['id'], 'a-$page');
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('omitted unknown list rating retains a hydrated content mask', (
    tester,
  ) async {
    await registry.gallery.setDisplay('sample.one', 'restrictedMask', true);
    await show(tester, [
      SourceWork.fromJson('sample.one', {
        ...post('a', pages: 3).data,
        'rating': null,
      }),
    ]);
    await tester.tap(find.text('加载多图'));
    await tester.pump();
    registry.gates['a']!.complete({
      ...post('a', pages: 3, loaded: 3).data,
      'rating': 'explicit',
    });
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
    await show(tester, [post('a', pages: 3)]);
    expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
    expect(registry.details, ['sample.one/a']);
  });

  testWidgets('changing attachment cancels a pending viewer open intent', (
    tester,
  ) async {
    await show(tester, [post('a', pages: 3)]);
    await tester.tap(find.byKey(const ValueKey('post-media:0')));
    await tester.pump();
    final pager = find.byKey(const Key('post-media-strip')).first;
    await tester.timedDrag(
      pager,
      const Offset(-200, 0),
      const Duration(seconds: 1),
    );
    final c = tester.widget<ListView>(pager).controller!;
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (!c.position.isScrollingNotifier.value) break;
    }
    expect(find.text('2/3'), findsOneWidget);
    registry.gates['a']!.complete(post('a', pages: 3, loaded: 3).data);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.byType(SourceMediaViewer), findsNothing);
    expect(registry.details, ['sample.one/a']);
    await tester.tap(find.byKey(const ValueKey('post-media:1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.widget<SourceMediaViewer>(find.byType(SourceMediaViewer)).initial,
      1,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a covered feed never opens a late viewer over another route', (
    tester,
  ) async {
    await show(tester, [post('a', pages: 3)]);
    await tester.tap(find.byKey(const ValueKey('post-media:0')));
    await tester.pump();
    final navigator = Navigator.of(
      tester.element(find.byType(GalleryPostCard)),
    );
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Other page')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    registry.gates['a']!.complete(post('a', pages: 3, loaded: 3).data);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.text('Other page'), findsOneWidget);
    expect(find.byType(SourceMediaViewer, skipOffstage: false), findsNothing);
    navigator.pop();
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    await tester.tap(find.byKey(const ValueKey('post-media:0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SourceMediaViewer), findsOneWidget);
    expect(registry.details, ['sample.one/a']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'inline remote action reads on click and preserves its confirmation',
    (tester) async {
      await show(tester, [post('a')]);
      expect(registry.calls, isEmpty);
      expect(registry.writes, isEmpty);
      expect(
        find.descendant(
          of: find.byTooltip('like · 状态待确认'),
          matching: find.byType(Badge),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('like · 状态待确认'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(registry.calls, ['interactionState']);
      expect(registry.writes, isEmpty);
      await tester.tap(find.widgetWithText(ListTile, 'like'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(registry.writes, ['like']);
      expect(find.byTooltip('取消like'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byTooltip('取消like'),
          matching: find.byType(Badge),
        ),
        findsNothing,
      );
      expect(registry.details, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('undeclared post actions never start reads or writes', (
    tester,
  ) async {
    registry.declareInteractionOperations = false;
    await show(tester, [post('a')]);
    await tester.tap(find.byTooltip('like · 状态待确认'));
    for (var n = 0; n < 8; n++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(registry.calls, isEmpty);
    expect(registry.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final changed in [false, true]) {
    testWidgets(
      'post long press action respects original account changed=$changed',
      (tester) async {
        await show(tester, [post('a')]);
        await tester.longPress(find.byKey(const ValueKey('post-media:0')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(WowActionSheet), findsOneWidget);
        expect(find.byKey(const Key('card-preview-open')), findsNothing);
        if (changed) {
          await registry.invalidateAccount('sample.one');
          await tester.pump();
        }
        await tester.tap(find.text('like').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(registry.calls, changed ? isEmpty : ['interactionState']);
        expect(registry.writes, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'account change during action declaration prevents later state reads or writes',
    (tester) async {
      await show(tester, [post('a')]);
      registry.descriptionGate = Completer();
      await tester.tap(find.byTooltip('like · 状态待确认'));
      await tester.pump();
      await registry.invalidateAccount('sample.one');
      registry.descriptionGate!.complete(
        registry.cachedDescription('sample.one')!,
      );
      await tester.pump();
      await tester.pump();
      expect(registry.calls, isEmpty);
      expect(registry.writes, isEmpty);
      expect(find.text('来源上下文已变化，请刷新后继续浏览'), findsOneWidget);
    },
  );

  testWidgets(
    'identical work IDs retain separate instance hydration and invalidation',
    (tester) async {
      final a = post('same', pages: 3);
      final b = SourceWork.fromJson('sample.two', {
        ...a.data,
        'title': 'Other account',
      });
      await show(tester, [a, b]);
      await tester.tap(find.text('加载多图').first);
      await tester.pump();
      await registry.invalidateAccount('sample.two');
      registry.gates['same']!.complete(post('same', pages: 3, loaded: 3).data);
      await tester.pump();
      await tester.pump();
      expect(registry.details, ['sample.one/same']);
      expect(find.text('Post same'), findsOneWidget);
      expect(find.text('Other account'), findsNothing);
      expect(registry.cancellations.last.isCancelled, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'leaving the feed during action preparation rejects the pending intent',
    (tester) async {
      await show(tester, [post('a')]);
      registry.descriptionGate = Completer();
      await tester.tap(find.byTooltip('like · 状态待确认'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      registry.descriptionGate!.complete(
        registry.cachedDescription('sample.one')!,
      );
      await tester.pump();
      expect(registry.calls, isEmpty);
      expect(registry.writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed hydration retries locally and rejects late account results',
    (tester) async {
      await show(tester, [post('a', pages: 3), post('b')]);
      await tester.tap(find.text('加载多图').first);
      await tester.pump();
      registry.gates['a']!.completeError(
        const PluginExecutionException(
          'synthetic network failure',
          code: 'network',
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('重试附件'), findsWidgets);
      expect(find.text('Post b'), findsOneWidget);
      registry.gates['a'] = Completer();
      await tester.tap(find.text('重试附件').first);
      await tester.pump();
      final readCount = registry.reads.length;
      await registry.invalidateAccount('sample.one');
      registry.gates['a']!.complete(post('a', pages: 3, loaded: 3).data);
      await tester.pump();
      await tester.pump();
      expect(registry.cancellations.last.isCancelled, isTrue);
      expect(registry.reads.length, readCount);
      expect(find.text('Post a'), findsNothing);
      expect(find.text('来源上下文已变化，请刷新后继续浏览'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('dispose cancels pending details and all lazy image reads', (
    tester,
  ) async {
    await show(tester, [post('a', pages: 4)]);
    await tester.tap(find.text('加载多图'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    registry.gates['a']!.complete(post('a', pages: 4, loaded: 4).data);
    await tester.pump();
    expect(registry.cancellations.every((c) => c.isCancelled), isTrue);
    expect(registry.tokens.every((c) => c.isCancelled), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'long media keeps full width and ratio without redundant hints at double scale',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final body = List.generate(20, (i) => 'Line $i').join('\n');
      await show(
        tester,
        [
          post('long', long: true, body: body),
          SourceWork.fromJson('sample.one', {'id': 'missing'}),
        ],
        scale: 2,
        size: const Size(360, 800),
      );
      expect(
        tester.getSize(find.byType(PageView).first).height,
        tester.getSize(find.byType(PageView).first).width * 20,
      );
      expect(find.text('点击查看完整图片'), findsNothing);
      expect(find.text('详情'), findsNothing);
      await tester.tap(find.text('展开正文'));
      await tester.pump();
      expect(tester.widget<Text>(find.text(body)).maxLines, isNull);
      expect(registry.details, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'video feed stays a cover without allocating a player or hydrating',
    (tester) async {
      final video = post('video', video: true);
      await show(tester, [
        SourceWork.fromJson(video.instanceId, {
          ...video.data,
          'assets': [
            {...video.assets.single, 'durationMs': 42000},
          ],
        }),
      ]);
      expect(find.byIcon(Icons.play_circle_outline), findsNothing);
      expect(find.text('0:42'), findsOneWidget);
      expect(registry.details, isEmpty);
      expect(registry.calls.where((c) => c != 'describe'), isEmpty);
      expect(registry.reads.single.quality, 'thumbnail');
    },
  );

  testWidgets(
    'animated feed uses a bounded first-frame cover and releases leases',
    (tester) async {
      registry.imageFile = File('test/fixtures/card_preview_two_frames.gif');
      final work = post('gif');
      final animated = SourceWork.fromJson(work.instanceId, {
        ...work.data,
        'assets': [
          {...work.assets.first, 'mimeType': 'image/gif'},
        ],
      });
      await show(tester, [animated]);
      for (var i = 0; i < 30 && find.byType(RawImage).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      final raw = tester.widget<RawImage>(find.byType(RawImage).first);
      expect(raw.image, isNotNull);
      expect(raw.image!.width, lessThanOrEqualTo(400));
      expect(raw.image!.height, lessThanOrEqualTo(520));
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(
        tester.widget<RawImage>(find.byType(RawImage).first).image,
        same(raw.image),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(registry.leases, 0);
      expect(registry.tokens.every((t) => t.isCancelled), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'layout switches retain current work anchor with lazy uneven cards',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final works = List.generate(80, (i) => post('$i', long: i % 5 == 0));
      await show(tester, works, controller: controller);
      controller.jumpTo(6500);
      await tester.pump();
      await tester.pump();
      SourceWorkCard current() => tester
          .widgetList<SourceWorkCard>(find.byType(SourceWorkCard))
          .firstWhere((w) {
            final f = find.byWidget(w);
            final r = tester.getRect(f);
            return r.bottom > 0 && r.top < 600;
          });
      final anchor = current().work.ref;
      final y = tester
          .getTopLeft(find.byWidget(current()))
          .dy
          .clamp(0.0, 752.0);
      for (final mode in ['masonry', 'grid', 'image', 'list']) {
        await registry.gallery.setDisplay('sample.one', 'layout', mode);
        for (var i = 0; i < 24; i++) {
          await tester.pump();
        }
        final target = find.byWidgetPredicate(
          (w) =>
              w is SourceWorkCard &&
              w.work.id == anchor.id &&
              w.work.instanceId == anchor.instanceId,
        );
        expect(target, findsOneWidget);
        expect((tester.getTopLeft(target).dy - y).abs(), lessThan(2));
        await registry.gallery.setDisplay('sample.one', 'layout', 'post');
        for (var i = 0; i < 24; i++) {
          await tester.pump();
        }
        expect(target, findsOneWidget);
        expect((tester.getTopLeft(target).dy - y).abs(), lessThan(2));
      }
      expect(registry.details, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
