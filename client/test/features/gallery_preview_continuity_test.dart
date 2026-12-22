import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';

import 'gallery_card_preview_test.dart'
    show CardRegistry, cardApp, closeCard, pictureWork;
import 'source_host_test.dart' show fixture;

void main() {
  testWidgets('preview keeps displayed card pixels while full media waits', (
    tester,
  ) async {
    final registry = CardRegistry((await fixture()).store);
    addTearDown(registry.disposeCache);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.purple, BlendMode.src);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(24, 24);
    picture.dispose();
    addTearDown(image.dispose);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await cardApp(
      tester,
      registry,
      pictureWork(count: 1),
      cover: SizedBox(height: 120, child: RawImage(image: image)),
    );
    await tester.longPress(find.byType(SourceWorkCard));
    await tester.pump(const Duration(milliseconds: 80));
    final displayed = find.descendant(
      of: find.byKey(const Key('card-preview')),
      matching: find.byType(RawImage),
    );
    expect(
      displayed,
      findsOneWidget,
      reason: 'The displayed card must remain visible while full media waits',
    );
    final retained = tester.widget<RawImage>(displayed).image!;
    expect(retained.isCloneOf(image), isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<RawImage>(displayed).image, same(retained));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(registry.reads.first.quality, 'thumbnail');
    await closeCard(tester);
    expect(retained.debugDisposed, isTrue);
    expect(image.debugDisposed, isFalse);
    expect(registry.tokens.every((token) => token.isCancelled), isTrue);
  });
}
