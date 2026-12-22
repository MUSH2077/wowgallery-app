import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:wowgallery/shared/widgets/wow_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:image/image.dart' as img;
import 'package:photo_view/photo_view_gallery.dart';
import 'package:photo_view/photo_view.dart';
import 'package:wowgallery/features/source_host/gallery_post_card.dart';
import 'package:wowgallery/features/source_host/gallery_preview_origin.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'gallery_preview_settings_test.dart' show PreviewRegistry, app;
import 'source_host_test.dart' show fixture;
import '../support/native_image_frames.dart';
import 'gallery_detail_preview_test.dart' show waitForDecodedImage;

class _ContinuityRegistry extends PreviewRegistry {
  _ContinuityRegistry(super.store, super.file);
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'notes') {
      return {
        'annotations': [
          {
            'assetId': 'one',
            'x': 0,
            'y': 0,
            'width': 1,
            'height': 1,
            'body': 'Note',
          },
        ],
      };
    }
    final result = await super.call(id, op, args, cancellation: cancellation);
    if (op == 'describe') {
      result['presentation'] = {
        'viewer': {
          'blocks': [
            {
              'id': 'annotations',
              'type': 'media',
              'role': 'annotations',
              'operation': 'notes',
            },
          ],
        },
      };
    }
    return result;
  }
}

class _SummaryRegistry extends PreviewRegistry {
  _SummaryRegistry(super.store, super.file);
  final pending = Completer<SourceWork>();
  @override
  Future<SourceWork> getWork(WorkRef ref, {PluginCancellation? cancellation}) =>
      pending.future;
}

void main() {
  late Directory directory;
  late PreviewRegistry registry;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('viewer-continuity-');
    final file = await File(
      '${directory.path}/image.png',
    ).writeAsBytes(img.encodePng(img.Image(width: 40, height: 80)));
    registry = _ContinuityRegistry((await fixture()).store, file);
  });
  tearDown(() async => directory.delete(recursive: true));

  for (final detached in [false, true]) {
    testWidgets('failed summary releases viewer pixels: detached=$detached', (
      tester,
    ) async {
      final summaryRegistry = _SummaryRegistry(registry.store, registry.file);
      final summary = SourceWork.fromJson('sample.one', {
        ...registry.work.data,
        'mediaComplete': false,
      });
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 8, 8), Paint());
      final picture = recorder.endRecording();
      final origin = GalleryPreviewOrigin(
        const Rect.fromLTWH(0, 0, 8, 8),
        picture.toImageSync(8, 8),
        1,
      );
      picture.dispose();
      Future<void>? opening;
      await tester.pumpWidget(
        app(
          summaryRegistry,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => opening = openGalleryViewer(
                  context,
                  summaryRegistry,
                  summary,
                  0,
                  origin: origin,
                ),
                child: const Text('Open summary'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open summary'));
      await tester.pump();
      expect(origin.image, isNotNull);
      if (detached) await tester.pumpWidget(const SizedBox());
      summaryRegistry.pending.completeError(
        const PluginExecutionException('Summary failed', code: 'network'),
      );
      await opening;
      await tester.pump();
      expect(origin.image, isNull);
      expect(find.byType(SourceMediaViewer), findsNothing);
      expect(find.byType(WowToast), detached ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  Future<void> enter(
    WidgetTester tester, {
    bool post = false,
    bool reducedMotion = false,
    int initial = 0,
    VoidCallback? beforeOpen,
    ValueNotifier<SourceWork>? postUpdates,
  }) async {
    if (post) {
      registry.customWork = SourceWork.fromJson('sample.one', {
        ...registry.work.data,
        'assets': [
          for (final asset in registry.work.assets)
            {
              ...asset,
              'thumbnailUrl': 'https://fixture.test/${asset['id']}.png',
            },
        ],
      });
      if (postUpdates != null) postUpdates.value = registry.work;
    }
    await registry.gallery.setDisplay(
      'sample.one',
      'fullscreenQuality',
      'original',
    );
    await tester.pumpWidget(app(registry, const Scaffold()));
    await tester.runAsync(
      () => precacheImage(
        FileImage(registry.file),
        tester.element(find.byType(Scaffold)),
      ),
    );
    Widget postCard(SourceWork work) => GalleryPostCard(
      registry: registry,
      work: work,
      settings: registry.gallery.display('sample.one'),
      sourceBadge: const SizedBox(),
      actions: const [],
      onAction: (_) {},
      onMore: () {},
      onDetail: () {},
      onLongPress: () {},
    );
    final content = post
        ? Scaffold(
            body: SingleChildScrollView(
              child: postUpdates == null
                  ? postCard(registry.work)
                  : ValueListenableBuilder<SourceWork>(
                      valueListenable: postUpdates,
                      builder: (_, work, _) => postCard(work),
                    ),
            ),
          )
        : SourceWorkDetail(registry.work.ref);
    await tester.pumpWidget(
      app(
        registry,
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: reducedMotion),
            child: content,
          ),
        ),
      ),
    );
    if (post) expect(await waitForDecodedImage(tester), isNull);
    await settleNativeImageFrames(tester, registry.file);
    registry.original = Completer<File>();
    beforeOpen?.call();
    if (!post && initial != 0) {
      final pager = find.byType(PageView);
      final bounds = tester.getRect(pager);
      await tester.flingFrom(
        Offset(bounds.left + bounds.width * .75, bounds.top + 100),
        Offset(-bounds.width * .55, 0),
        1200,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<PageView>(pager).controller!.page, initial);
    }
    final image = tester.getRect(
      post
          ? find.byKey(const ValueKey('post-media:0'))
          : find.byWidgetPredicate(
              (widget) =>
                  widget is SourceImage &&
                  widget.ref.id == registry.work.assets[initial]['id'],
            ),
    );
    await tester.tapAt(Offset(image.center.dx, image.top + 40));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
  }

  for (final count in [1, 2]) {
    for (final replace in [false, true]) {
      testWidgets(
        'post return binds opened asset: count=$count replace=$replace',
        (tester) async {
          registry.customWork = SourceWork.fromJson('sample.one', {
            ...registry.work.data,
            'pageCount': count,
            'assets': registry.work.assets.take(count).toList(),
          });
          final updates = ValueNotifier(registry.work);
          addTearDown(updates.dispose);
          await enter(tester, post: true, postUpdates: updates);
          registry.original!.complete(registry.file);
          await settleNativeImageFrames(tester, registry.file);
          await tester.pump(const Duration(milliseconds: 400));
          updates.value = SourceWork.fromJson('sample.one', {
            ...updates.value.data,
            'title': 'Updated list metadata',
            'assets': [
              for (var i = 0; i < updates.value.assets.length; i++)
                if (replace && i == 0)
                  {
                    ...updates.value.assets[i],
                    'id': 'replacement',
                    'thumbnailUrl': 'https://fixture.test/replacement.png',
                  }
                else
                  updates.value.assets[i],
            ],
          });
          await tester.pump();
          await settleNativeImageFrames(tester, registry.file);
          Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 40));
          expect(
            find.byKey(const Key('viewer-return-flight')),
            replace ? findsNothing : findsOneWidget,
          );
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pumpWidget(const SizedBox());
          await settleNativeImageFrames(tester, registry.file);
        },
      );
    }
  }

  testWidgets('post image click uses the same held-pixel viewer entry', (
    tester,
  ) async {
    await enter(tester, post: true);
    expect(find.byType(SourceMediaViewer), findsOneWidget);
    expect(find.byKey(const Key('viewer-held-pixels')), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    registry.original!.complete(registry.file);
    await settleNativeImageFrames(tester, registry.file);
  });

  for (final annotations in [false, true]) {
    testWidgets(
      'cold file arrival keeps old pixels until the target first frame${annotations ? " with annotations" : ""}',
      (tester) async {
        await enter(tester);
        await tester.pump(const Duration(milliseconds: 400));
        if (annotations) {
          await tester.tapAt(tester.getCenter(find.byType(SourceMediaViewer)));
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.byTooltip('查看图片注释'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byTooltip('隐藏图片注释'), findsOneWidget);
        }
        final bytes = img.encodePng(img.Image(width: 120, height: 240));
        final target = (await tester.runAsync(
          () => File('${directory.path}/cold.png').writeAsBytes(bytes),
        ))!;
        final info = await tester.runAsync(() async {
          final codec = await ui.instantiateImageCodec(bytes);
          try {
            return ImageInfo(image: (await codec.getNextFrame()).image);
          } finally {
            codec.dispose();
          }
        });
        final firstFrame = Completer<ImageInfo>();
        final provider = FileImage(target);
        PaintingBinding.instance.imageCache.putIfAbsent(
          provider,
          () => OneFrameImageStreamCompleter(firstFrame.future),
        );
        addTearDown(() async {
          if (!firstFrame.isCompleted) firstFrame.complete(info!);
          await provider.evict();
        });
        registry.original!.complete(target);
        expect(
          await waitForDecodedImage(
            tester,
            until: () => annotations
                ? tester
                      .widgetList<Image>(find.byType(Image))
                      .any(
                        (view) =>
                            view.image is FileImage &&
                            (view.image as FileImage).file.path == target.path,
                      )
                : tester
                      .widgetList<PhotoView>(find.byType(PhotoView))
                      .any(
                        (view) =>
                            view.imageProvider is FileImage &&
                            (view.imageProvider as FileImage).file.path ==
                                target.path,
                      ),
          ),
          isNull,
        );
        expect(find.byKey(const Key('viewer-held-pixels')), findsWidgets);
        firstFrame.complete(info!);
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('viewer-held-pixels')), findsNothing);
        expect(
          tester
              .widgetList<RawImage>(find.byType(RawImage))
              .where((image) => image.image?.width == 120),
          isNotEmpty,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('uncached target uses the standard file decoder', (tester) async {
    await enter(tester);
    final target = (await tester.runAsync(
      () => File(
        '${directory.path}/uncached.png',
      ).writeAsBytes(img.encodePng(img.Image(width: 120, height: 240))),
    ))!;
    expect(
      PaintingBinding.instance.imageCache.containsKey(FileImage(target)),
      isFalse,
    );
    final viewer = tester.widget<SourceMediaViewer>(
      find.byType(SourceMediaViewer),
    );
    Object? decodeError;
    await tester.runAsync(
      () => precacheImage(
        viewer.handoff!.imageProvider(target, 0),
        tester.element(find.byType(SourceMediaViewer)),
        onError: (error, _) => decodeError = error,
      ),
    );
    expect(decodeError, isNull);
    registry.original!.complete(target);
    expect(
      await waitForDecodedImage(
        tester,
        until: () => tester
            .widgetList<RawImage>(find.byType(RawImage))
            .any((image) => image.image?.width == 120),
      ),
      isNull,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('viewer-held-pixels')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('decoding neighbor never borrows initial page pixels', (
    tester,
  ) async {
    final bytes = img.encodePng(img.Image(width: 150, height: 200));
    final target = (await tester.runAsync(
      () => File('${directory.path}/neighbor.png').writeAsBytes(bytes),
    ))!;
    final info = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        return ImageInfo(image: (await codec.getNextFrame()).image);
      } finally {
        codec.dispose();
      }
    });
    final frame = Completer<ImageInfo>();
    final provider = FileImage(target);
    PaintingBinding.instance.imageCache.putIfAbsent(
      provider,
      () => OneFrameImageStreamCompleter(frame.future),
    );
    addTearDown(() async {
      if (!frame.isCompleted) frame.complete(info!);
      await provider.evict();
    });
    final neighbor = Completer<File>();
    await enter(
      tester,
      beforeOpen: () => registry.pendingPages['two'] = neighbor,
    );
    await tester.pump(const Duration(milliseconds: 400));
    neighbor.complete(target);
    final pages = tester
        .widget<PhotoViewGallery>(find.byType(PhotoViewGallery))
        .pageController!;
    final drag = pages.position.drag(DragStartDetails(), () {});
    drag.update(
      DragUpdateDetails(
        globalPosition: const Offset(320, 300),
        delta: const Offset(-180, 0),
        primaryDelta: -180,
      ),
    );
    await tester.pump();
    expect(
      await waitForDecodedImage(
        tester,
        until: () => tester
            .widgetList<PhotoView>(find.byType(PhotoView))
            .any(
              (view) =>
                  view.imageProvider is FileImage &&
                  (view.imageProvider as FileImage).file.path == target.path,
            ),
      ),
      isNull,
    );
    expect(pages.page, greaterThan(0));
    expect(pages.page, lessThan(.5));
    final neighborView = tester
        .widgetList<PhotoView>(find.byType(PhotoView))
        .singleWhere(
          (view) =>
              view.imageProvider is FileImage &&
              (view.imageProvider as FileImage).file.path == target.path,
        );
    expect(
      find.descendant(
        of: find.byWidget(neighborView),
        matching: find.byKey(const Key('viewer-held-pixels')),
      ),
      findsNothing,
    );
    drag.cancel();
    await tester.pumpWidget(const SizedBox());
    registry.original!.complete(registry.file);
    frame.complete(info!);
    await settleNativeImageFrames(tester, registry.file);
  });

  testWidgets(
    'return during a two-page drag does not capture the previous asset',
    (tester) async {
      await enter(tester, initial: 1);
      registry.original!.complete(registry.file);
      await settleNativeImageFrames(tester, registry.file);
      final gallery = tester.widget<PhotoViewGallery>(
        find.byType(PhotoViewGallery),
      );
      expect(gallery.pageController!.page, 1);
      final drag = gallery.pageController!.position.drag(
        DragStartDetails(globalPosition: const Offset(500, 300)),
        () {},
      );
      drag.update(
        DragUpdateDetails(
          globalPosition: const Offset(680, 300),
          delta: const Offset(180, 0),
          primaryDelta: 180,
        ),
      );
      await tester.pump();
      expect(gallery.pageController!.page, lessThan(1));
      Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.byKey(const Key('viewer-return-flight')), findsNothing);
      drag.cancel();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('animated image uses held-pixel fade without a spatial flight', (
    tester,
  ) async {
    registry.customWork = SourceWork.fromJson('sample.one', {
      ...registry.work.data,
      'assets': [
        for (final asset in registry.work.assets)
          {...asset, 'mimeType': 'image/gif'},
      ],
    });
    await enter(tester);
    expect(find.byKey(const Key('viewer-held-pixels')), findsWidgets);
    expect(
      tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .where((paint) => paint.painter is GalleryPreviewFlight),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
    registry.original!.complete(registry.file);
    await settleNativeImageFrames(tester, registry.file);
  });

  testWidgets('media failure withdraws held pixels and shows the error', (
    tester,
  ) async {
    await enter(tester);
    registry.original!.completeError(StateError('Synthetic denied media'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('viewer-held-pixels')), findsNothing);
    expect(find.byType(SourceFailure), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'account invalidation cannot revive held pixels with a late file',
    (tester) async {
      await enter(tester);
      await registry.invalidateAccount('sample.one');
      await tester.pump();
      registry.original!.complete(registry.file);
      await settleNativeImageFrames(tester, registry.file);
      expect(find.byKey(const Key('viewer-held-pixels')), findsNothing);
      expect(find.byKey(const Key('viewer-return-flight')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('changed mask withdraws pixels before returning', (tester) async {
    await enter(tester);
    await registry.gallery.setDisplay('sample.one', 'restrictedMask', true);
    await tester.pump();
    expect(find.byKey(const Key('viewer-held-pixels')), findsNothing);
    Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
    await tester.pump();
    expect(find.byKey(const Key('viewer-return-flight')), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(const SizedBox());
    registry.original!.complete(registry.file);
    await settleNativeImageFrames(tester, registry.file);
  });

  testWidgets('return after changing pages does not fly to the wrong asset', (
    tester,
  ) async {
    await enter(tester);
    registry.original!.complete(registry.file);
    await settleNativeImageFrames(tester, registry.file);
    tester
        .widget<PhotoViewGallery>(find.byType(PhotoViewGallery))
        .pageController!
        .jumpToPage(1);
    await settleNativeImageFrames(tester, registry.file);
    Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byKey(const Key('viewer-return-flight')), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion keeps the held image without a route flight', (
    tester,
  ) async {
    await enter(tester, reducedMotion: true);
    final context = tester.element(find.byType(SourceMediaViewer));
    expect(ModalRoute.of(context)!.animation!.isCompleted, isTrue);
    expect(find.byKey(const Key('viewer-held-pixels')), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    registry.original!.complete(registry.file);
    await settleNativeImageFrames(tester, registry.file);
  });

  testWidgets(
    'detail to viewer holds visible pixels while authorized media waits',
    (tester) async {
      await enter(tester);
      expect(find.byType(SourceMediaViewer), findsOneWidget);
      expect(find.byKey(const Key('viewer-held-pixels')), findsWidgets);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('viewer-held-pixels')), findsWidgets);
      expect(
        registry.requests.where((r) => r.quality == 'original'),
        isNotEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      registry.original!.complete(registry.file);
      await settleNativeImageFrames(tester, registry.file);
    },
  );

  testWidgets('back during entry reverses the existing pixel flight', (
    tester,
  ) async {
    await enter(tester, post: true);
    Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(
      tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .where((paint) => paint.painter is GalleryPreviewFlight),
      isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(SourceMediaViewer), findsNothing);
    final pixels = find.descendant(
      of: find.byType(GalleryPostCard),
      matching: find.byType(RawImage),
    );
    expect(pixels, findsWidgets);
    expect(
      find.ancestor(
        of: pixels,
        matching: find.byWidgetPredicate(
          (widget) => widget is Opacity && widget.opacity == 0,
        ),
      ),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    registry.original!.complete(registry.file);
    await settleNativeImageFrames(tester, registry.file);
  });

  testWidgets('the first uncovered post frame restores its source pixels', (
    tester,
  ) async {
    await enter(tester, post: true);
    await tester.pump(const Duration(milliseconds: 400));
    Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(SourceMediaViewer), findsNothing);
    final pixels = find.descendant(
      of: find.byType(GalleryPostCard),
      matching: find.byType(RawImage),
    );
    expect(pixels, findsWidgets);
    final hidden = find.ancestor(
      of: pixels,
      matching: find.byWidgetPredicate(
        (widget) => widget is Opacity && widget.opacity == 0,
      ),
    );
    expect(hidden, findsNothing);
    await tester.pumpWidget(const SizedBox());
    registry.original!.complete(registry.file);
    await settleNativeImageFrames(tester, registry.file);
  });

  testWidgets('back flies current pixels to the still-visible source', (
    tester,
  ) async {
    await enter(tester);
    await tester.pump(const Duration(milliseconds: 400));
    Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byKey(const Key('viewer-return-flight')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SourceMediaViewer), findsNothing);
    expect(find.byType(SourceWorkDetail), findsOneWidget);
    registry.original!.complete(registry.file);
    await tester.pumpWidget(const SizedBox());
    await settleNativeImageFrames(tester, registry.file);
  });
}
