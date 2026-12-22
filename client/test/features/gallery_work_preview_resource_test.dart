import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_work_preview.dart';
import '../plugins/accepted_work_media_test.dart' as accepted;
import '../support/wait_for_observable.dart';

void main() {
  testWidgets(
    'partial preview consumes its freshly accepted detail resource once',
    (tester) async {
      final (registry, platform, _) = (await tester.runAsync(
        accepted.fixture,
      ))!;
      platform.started = Completer<void>();
      platform.release = Completer<void>();
      final session = GalleryWorkPreviewSession(
        registry,
        SourceWork.fromJson('one', {
          'id': 'work',
          'pageCount': 2,
          'assets': [
            {'id': 'asset', 'mimeType': 'image/png'},
          ],
        }),
      );
      addTearDown(() async {
        unawaited(session.close());
        if (!platform.release!.isCompleted) platform.release!.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      });
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: GalleryWorkPreview(session))),
      );
      // Interpreted package setup uses real async work; drive it separately from
      // Flutter's fake frame clock while the media response remains gated.
      await tester.runAsync(
        () => waitForObservable(
          tester,
          () => platform.started!.isCompleted,
          reason: 'The accepted preview resource did not start its media read',
        ),
      );

      expect(
        registry.calls.where((op) => op == 'getWork' || op == 'resolveMedia'),
        ['getWork'],
      );
      expect(platform.reads, 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );
}
