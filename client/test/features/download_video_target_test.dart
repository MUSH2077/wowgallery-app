import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_video.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'gallery_video_controls_test.dart' show PreviewFixture;
import 'source_host_test.dart' show fixture;

void main() {
  testWidgets(
    'download viewer opens the recorded video version rather than the preferred highest version',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = PreviewFixture((await fixture()).store);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'video-work',
        'assets': [
          {
            'id': 'video-page',
            'mediaKind': 'video',
            'mimeType': 'video/mp4',
            'variants': [
              {
                'id': 'small',
                'bitRate': 1,
                'mimeType': 'video/mp4',
                'purposes': ['playback'],
              },
              {
                'id': 'large',
                'bitRate': 100,
                'mimeType': 'video/mp4',
                'purposes': ['playback'],
              },
            ],
          },
        ],
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: SourceMediaViewer(
              registry,
              work,
              0,
              applyBookmark: false,
              initialVariantId: 'small',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      expect(
        tester.widget<GalleryVideo>(find.byType(GalleryVideo)).initialVariantId,
        'small',
      );
      expect(registry.opened.single.id, 'video-page');
      expect(registry.opened.single.variantId, 'small');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
