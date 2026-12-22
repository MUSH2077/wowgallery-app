import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_regions.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'gallery_frontend_test.dart' show app;
import 'source_host_test.dart' show fixture;

void main() {
  testWidgets(
    'video card without a poster does not request its body or overflow',
    (tester) async {
      final registry = await fixture();
      final work = SourceWork.fromJson('sample.one', {
        'id': 'clip',
        'pageUrl': 'https://example.com/clip',
        'assets': [
          {
            'id': 'clip',
            'mediaKind': 'video',
            'mimeType': 'video/mp4',
            'previewUrl': 'https://example.com/main.mp4',
          },
        ],
      });
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: SizedBox(
              width: 170,
              child: SourceArtwork(registry, work, quality: 'medium'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
      expect(find.text('视频'), findsNothing);
      expect(tester.takeException(), isNull);
      expect(registry.calls, isEmpty);
      expect(sourceThumbnailHint(work.assets.first), isNull);
    },
  );
  testWidgets(
    'native blocks can be reordered and rebound without duplicate content',
    (tester) async {
      final registry = await fixture();
      final description = SourceDescription.fromJson({
        'presentation': {
          'work.information': {
            'order': ['tags', 'body', 'statistics', 'hostActions'],
            'blocks': [
              {
                'id': 'statistics',
                'type': 'statistics',
                'dataKey': 'extensions.stats',
              },
            ],
          },
        },
      });
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryRegion(
              registry,
              description,
              const WorkRef('sample.one', 'work'),
              name: 'work.information',
              entity: {
                'extensions': {
                  'stats': [
                    {'label': '转发', 'value': 9},
                  ],
                },
              },
              defaults: {
                'body': const Text('正文'),
                'statistics': const Text('旧统计'),
                'tags': const Text('标签'),
                'hostActions': const Text('本地操作'),
              },
            ),
          ),
        ),
      );
      expect(find.text('旧统计'), findsNothing);
      expect(find.text('转发 9'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('标签')).dy,
        lessThan(tester.getTopLeft(find.text('正文')).dy),
      );
      expect(find.text('本地操作'), findsOneWidget);
    },
  );
  testWidgets(
    'plugin-owned blocks render in declared order without write requests',
    (tester) async {
      final registry = await fixture();
      final description = SourceDescription.fromJson({
        'presentation': {
          'work.information': {
            'order': ['metrics', 'content', 'future'],
            'blocks': [
              {
                'id': 'metrics',
                'type': 'statistics',
                'dataKey': 'extensions.statistics',
              },
              {'id': 'future', 'type': 'poll', 'label': '投票'},
              {
                'id': 'profile',
                'type': 'profile',
                'dataKey': 'extensions.profile',
              },
            ],
          },
        },
      });
      await tester.pumpWidget(
        app(
          registry,
          Scaffold(
            body: GalleryRegion(
              registry,
              description,
              const WorkRef('sample.one', 'work'),
              name: 'work.information',
              entity: {
                'extensions': {
                  'statistics': [
                    {'label': '粉丝', 'value': 12},
                  ],
                  'profile': [
                    {'label': '地区', 'value': '位置'},
                  ],
                },
              },
              defaults: {'content': const Text('既有详情')},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('粉丝 12'), findsOneWidget);
      expect(find.text('地区'), findsOneWidget);
      expect(find.text('需要更新应用以支持 poll'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('粉丝 12')).dy,
        lessThan(tester.getTopLeft(find.text('既有详情')).dy),
      );
      expect(registry.calls, isEmpty);
    },
  );
}
