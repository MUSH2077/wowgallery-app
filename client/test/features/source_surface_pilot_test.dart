import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/visual_quality_tier.dart';
import 'package:wowgallery/features/source_host/surface/surface_controller.dart';
import 'package:wowgallery/features/source_host/surface/surface_screen.dart';
import 'package:wowgallery/features/source_host/surface/surface_spec.dart';

Map<String, dynamic> _ehGuideView(String selected) => {
  'schemaVersion': 1,
  'title': '分类导览',
  'state': {'category': selected},
  'layout': {
    'refreshable': false,
    'header': {
      'id': 'eh_cat_filter',
      'type': 'filter_bar',
      'stateKey': 'category',
      'selected': selected,
      'options': [
        {'value': '0', 'label': '全部'},
        {'value': '1019', 'label': '漫画'},
      ],
      'onChange': {'type': 'dispatch', 'event': 'select_category'},
    },
    'body': [
      {
        'type': 'hero_header',
        'title': 'E-Hentai 浏览指南',
        'subtitle': '普通站按时间倒序索引，支持按分类筛选。',
      },
      {
        'type': 'notice_banner',
        'title': '只读预览模式',
        'subtitle': '不会执行任何账号写入操作。',
        'tone': 'muted',
      },
      {
        'type': 'section',
        'title': '支持分类',
        'child': {
          'type': 'list',
          'items': [
            {
              'type': 'media_card',
              'itemId': 'cat_1019',
              'title': '漫画',
              'subtitle': 'Manga',
              'badge': 'f_cats=1019',
              'onTap': {'type': 'toast', 'message': 'f_cats=1019'},
            },
          ],
        },
      },
    ],
  },
};

void main() {
  test(
    'SurfaceSpecValidator parses valid eh_guide and degrades malformed payloads safely',
    () {
      final parsed = SurfaceSpecValidator.parse(_ehGuideView('0'));
      expect(parsed.view.title, '分类导览');
      expect(parsed.view.body, hasLength(3));
      expect(parsed.warnings, isEmpty);

      final degraded = SurfaceSpecValidator.parse({
        'schemaVersion': 1,
        'title': 'Fallback',
        'layout': {
          'body': [
            {'type': 'unknown_future_node'},
            {'type': 'hero_header', 'title': 'Still visible'},
          ],
        },
      });
      expect(degraded.warnings, isNotEmpty);
      expect(degraded.view.body.any((n) => n.type == 'hero_header'), isTrue);
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'eh_guide SurfaceScreen renders cleanly at ${scale}x text scale',
      (tester) async {
        final controller = SurfaceController(
          surfaceId: 'eh_guide',
          loader:
              ({
                required surfaceId,
                required params,
                required state,
                required cancellation,
              }) async => _ehGuideView('0'),
          actionInvoker:
              ({
                required surfaceId,
                required event,
                required payload,
                required state,
                required cancellation,
              }) async {
                final next = '${payload['value'] ?? '0'}';
                return {
                  'ok': true,
                  'state': {'category': next},
                  'view': _ehGuideView(next),
                };
              },
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(412, 915),
                  textScaler: TextScaler.linear(scale),
                ),
                child: SurfaceScreen(
                  controller: controller,
                  tier: VisualQualityTier.tier1Balanced,
                  onOpenDetail: (_, {mediaType, title}) async {},
                  onNavigateSurface: (_, _) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('E-Hentai 浏览指南'), findsOneWidget);
        expect(find.text('支持分类'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
