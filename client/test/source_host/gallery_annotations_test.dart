import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_annotations.dart';

void main() {
  late Directory directory;
  late File file;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('gallery-note-');
    file = File('${directory.path}/image.png');
    await file.writeAsBytes(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jC1sAAAAASUVORK5CYII=',
      ),
    );
  });
  tearDownAll(() => directory.delete(recursive: true));
  testWidgets('annotation mode changes keep the currently viewed page', (
    tester,
  ) async {
    var page = 0;
    var annotated = false;
    var pages = PageController();
    final controllers = [pages];
    addTearDown(() {
      for (final controller in controllers) {
        controller.dispose();
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: StatefulBuilder(
              builder: (context, update) => Column(
                children: [
                  TextButton(
                    onPressed: () {
                      pages = PageController(initialPage: page);
                      controllers.add(pages);
                      update(() => annotated = !annotated);
                    },
                    child: const Text('Switch mode'),
                  ),
                  Expanded(
                    child: PhotoViewGallery.builder(
                      key: ValueKey(annotated),
                      pageController: pages,
                      itemCount: 2,
                      onPageChanged: (value) => page = value,
                      builder: (_, index) =>
                          PhotoViewGalleryPageOptions.customChild(
                            child: SizedBox(
                              width: annotated ? 400 : 1920,
                              height: annotated ? 225 : 1080,
                              child: ColoredBox(
                                color: index == 0 ? Colors.blue : Colors.green,
                              ),
                            ),
                            childSize: annotated
                                ? const Size(400, 225)
                                : const Size(1920, 1080),
                            initialScale: PhotoViewComputedScale.contained,
                            minScale: PhotoViewComputedScale.contained,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PhotoViewGallery), const Offset(-350, 0));
    await tester.pumpAndSettle();
    expect(page, 1);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Switch mode'));
      await tester.pumpAndSettle();
      expect(page, 1);
      expect(pages.page, 1);
    }
  });
  testWidgets('annotation taps follow the contained image transform', (
    tester,
  ) async {
    final note = SourceAnnotation.fromJson({
      'assetId': '1',
      'x': 480,
      'y': 180,
      'width': 320,
      'height': 64,
      'body': 'A readable translation',
    });
    var outsideTaps = 0;
    final controller = PhotoViewController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 700,
            child: GestureDetector(
              onTap: () => outsideTaps++,
              child: PhotoViewGallery.builder(
                itemCount: 1,
                builder: (_, __) => PhotoViewGalleryPageOptions.customChild(
                  child: GalleryAnnotatedImage(file, const Size(1920, 1080), [
                    note,
                  ], displaySize: const Size(400, 225)),
                  childSize: const Size(400, 225),
                  controller: controller,
                  initialScale: PhotoViewComputedScale.contained,
                  minScale: PhotoViewComputedScale.contained,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final imageBounds = tester.getRect(find.byType(PhotoViewGallery));
    final scale = imageBounds.width / 1920;
    final top = imageBounds.center.dy - 1080 * scale / 2;
    await tester.tapAt(
      Offset(imageBounds.left + 640 * scale, top + 212 * scale),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(
      find.text('A readable translation', findRichText: true),
      findsOneWidget,
    );
    expect(outsideTaps, 0);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    controller.scale = 2;
    controller.position = const Offset(20, 10);
    await tester.pumpAndSettle();
    final zoomedPoint =
        imageBounds.center +
        const Offset(20, 10) +
        Offset((640 - 960) * scale * 2, (212 - 540) * scale * 2);
    await tester.tapAt(zoomedPoint);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(
      find.text('A readable translation', findRichText: true),
      findsOneWidget,
    );
    expect(outsideTaps, 0);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(390, 20));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(outsideTaps, 1);
  });

  testWidgets('switching original and annotation canvases resets pinch scale', (
    tester,
  ) async {
    final state = PhotoViewScaleStateController();
    addTearDown(state.dispose);
    var annotated = false;
    final note = SourceAnnotation.fromJson({
      'assetId': '1',
      'x': 480,
      'y': 180,
      'width': 320,
      'height': 64,
      'body': 'Translation after mode change',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: StatefulBuilder(
              builder: (context, update) => Column(
                children: [
                  TextButton(
                    onPressed: () {
                      state.reset();
                      update(() => annotated = !annotated);
                    },
                    child: const Text('Switch annotations'),
                  ),
                  Expanded(
                    child: PhotoViewGallery.builder(
                      key: ValueKey(annotated),
                      itemCount: 1,
                      builder: (_, __) =>
                          PhotoViewGalleryPageOptions.customChild(
                            child: annotated
                                ? GalleryAnnotatedImage(
                                    file,
                                    const Size(1920, 1080),
                                    [note],
                                    displaySize: const Size(400, 225),
                                  )
                                : const SizedBox(
                                    width: 1920,
                                    height: 1080,
                                    child: ColoredBox(
                                      key: ValueKey('original'),
                                      color: Colors.blue,
                                    ),
                                  ),
                            childSize: annotated
                                ? const Size(400, 225)
                                : const Size(1920, 1080),
                            scaleStateController: state,
                            initialScale: PhotoViewComputedScale.contained,
                            minScale: PhotoViewComputedScale.contained,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bounds = tester.getRect(find.byType(PhotoViewGallery));
    final first = await tester.createGesture(pointer: 1);
    final second = await tester.createGesture(pointer: 2);
    await first.down(bounds.center - const Offset(40, 0));
    await second.down(bounds.center + const Offset(40, 0));
    await first.moveTo(bounds.center - const Offset(100, 0));
    await second.moveTo(bounds.center + const Offset(100, 0));
    await first.up();
    await second.up();
    await tester.pumpAndSettle();
    expect(state.isZooming, true);
    await tester.tap(find.text('Switch annotations'));
    await tester.pumpAndSettle();
    final scale = bounds.width / 1920;
    final point =
        bounds.center + Offset((640 - 960) * scale, (212 - 540) * scale);
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(
      find.text('Translation after mode change', findRichText: true),
      findsOneWidget,
    );
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch annotations'));
    await tester.pumpAndSettle();
    final original = tester.getRect(find.byKey(const ValueKey('original')));
    expect(original.width, closeTo(bounds.width, .01));
    expect(original.center.dx, closeTo(bounds.center.dx, .01));
    expect(original.center.dy, closeTo(bounds.center.dy, .01));
  });
}
