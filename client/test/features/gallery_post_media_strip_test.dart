import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/gallery_post_card.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/shared/widgets/wow_containers.dart';

import 'gallery_post_feed_test.dart' show PostRegistry;
import 'source_host_test.dart' show fixture;

Future<void> showStrip(
  WidgetTester tester,
  PostRegistry registry,
  List<Map<String, dynamic>> assets,
) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(registry.disposeCache);
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  await registry.gallery.setDisplay('sample.one', 'layout', 'post');
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sourceRegistryProvider.overrideWith((ref) async => registry)],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SourceWorkCard(
              registry,
              SourceWork.fromJson('sample.one', {
                'id': 'slices',
                'assets': assets,
              }),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Finder media(String id) => find.byWidgetPredicate(
  (widget) => widget is SourceImage && widget.ref.id == id,
);

void main() {
  testWidgets('middle selection survives alignment clamped by the strip end', (
    tester,
  ) async {
    final registry = PostRegistry((await fixture()).store);
    await showStrip(tester, registry, [
      {'id': 'left', 'width': 200, 'height': 900},
      {'id': 'middle', 'width': 400, 'height': 900},
      {'id': 'other', 'width': 400, 'height': 900},
      {'id': 'right', 'width': 200, 'height': 900},
    ]);
    await tester.tap(media('middle'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.widget<SourceMediaViewer>(find.byType(SourceMediaViewer)).initial,
      1,
    );
    Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
    for (var index = 0; index < 5; index++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(
      find.descendant(
        of: find.byType(GalleryPostCard),
        matching: find.text('2/4'),
      ),
      findsOneWidget,
    );
    expect(registry.details, isEmpty);
  });
  testWidgets('opening actions from a peek keeps its feed geometry on return', (
    tester,
  ) async {
    final registry = PostRegistry((await fixture()).store);
    await showStrip(tester, registry, [
      {'id': 'wide', 'width': 1600, 'height': 400},
      {'id': 'next', 'width': 1600, 'height': 400},
    ]);
    final before = tester.getRect(media('next'));
    final touch = await tester.startGesture(Offset(370, before.center.dy));
    await tester.pump(const Duration(milliseconds: 600));
    await touch.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(WowActionSheet), findsOneWidget);
    expect(find.byKey(const Key('card-preview-open')), findsNothing);
    await tester.binding.handlePopRoute();
    for (var index = 0; index < 5; index++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tester.getRect(media('next')), before);
    expect(registry.details, isEmpty);
  });
  testWidgets(
    'wide image stays complete with a peek and opens the tapped index',
    (tester) async {
      final registry = PostRegistry((await fixture()).store);
      await showStrip(tester, registry, [
        {'id': 'wide', 'width': 1600, 'height': 400},
        {'id': 'next', 'width': 1600, 'height': 400},
      ]);
      final viewport = tester.getRect(find.byType(Scaffold));
      final first = tester.getRect(media('wide'));
      final next = tester.getRect(media('next'));
      expect(first.width / first.height, closeTo(4, .001));
      expect(viewport.contains(first.topLeft), isTrue);
      expect(viewport.contains(first.bottomRight), isTrue);
      expect(next.left, greaterThan(first.right));
      expect(next.left, lessThan(viewport.right - 20));
      await tester.tapAt(
        Offset((next.left + viewport.right) / 2, next.center.dy),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester
            .widget<SourceMediaViewer>(find.byType(SourceMediaViewer))
            .initial,
        1,
      );
      Navigator.of(tester.element(find.byType(SourceMediaViewer))).pop();
      for (var index = 0; index < 5; index++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(SourceMediaViewer), findsNothing);
      final returned = tester.getRect(media('next'));
      expect(
        returned.right,
        lessThanOrEqualTo(viewport.right),
        reason: 'returned rectangle: $returned',
      );
      expect(
        find.descendant(
          of: find.byType(GalleryPostCard),
          matching: find.text('2/2'),
        ),
        findsOneWidget,
      );
      expect(registry.details, isEmpty);
    },
  );
  testWidgets(
    'tall split images are fully visible together at natural ratios',
    (tester) async {
      final registry = PostRegistry((await fixture()).store);
      await showStrip(tester, registry, [
        {'id': 'left', 'width': 200, 'height': 1200},
        {'id': 'right', 'width': 300, 'height': 1200},
      ]);
      final viewport = tester.getRect(find.byType(Scaffold));
      final left = tester.getRect(media('left'));
      expect(left.height, lessThanOrEqualTo(viewport.height * .6));
      expect(viewport.contains(left.topLeft), isTrue);
      expect(viewport.contains(left.bottomRight), isTrue);
      expect(left.width / left.height, closeTo(1 / 6, .001));
      final right = tester.getRect(media('right'));
      expect(viewport.contains(right.topLeft), isTrue);
      expect(viewport.contains(right.bottomRight), isTrue);
      expect(right.left, greaterThanOrEqualTo(left.right));
      expect(right.width / right.height, closeTo(1 / 4, .001));
      expect(registry.details, isEmpty);
    },
  );
}
