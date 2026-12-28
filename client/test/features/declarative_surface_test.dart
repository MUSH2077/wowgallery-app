import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/shared/widgets/wow_toast.dart';
import 'package:wowgallery/core/visual_quality_tier.dart';
import 'package:wowgallery/features/source_host/surface/surface_controller.dart';
import 'package:wowgallery/features/source_host/surface/surface_screen.dart';
import 'package:wowgallery/features/source_host/surface/surface_spec.dart';

Map<String, dynamic> _sampleDiscoverView({String period = 'day'}) => {
  'schemaVersion': 1,
  'title': '精选发现',
  'state': {'period': period},
  'layout': {
    'refreshable': true,
    'header': {
      'id': 'period_filter',
      'type': 'filter_bar',
      'stateKey': 'period',
      'selected': period,
      'options': [
        {'value': 'day', 'label': '日榜'},
        {'value': 'week', 'label': '周榜'},
      ],
      'onChange': {'type': 'dispatch', 'event': 'change_period'},
    },
    'body': [
      {
        'type': 'notice_banner',
        'title': '需要验证',
        'message': '登录后同步更多内容',
        'actionLabel': '前往登录',
        'onAction': {
          'type': 'open_web_auth',
          'url': 'https://auth.example.com/login',
          'cookieOrigins': ['https://api.example.com'],
        },
      },
      {
        'type': 'section',
        'title': '编辑精选',
        'moreLabel': '查看榜单',
        'moreAction': {
          'type': 'navigate_surface',
          'surfaceId': 'ranking',
          'params': {'period': period},
        },
        'child': {
          'id': 'discover_grid',
          'type': 'masonry_grid',
          'columns': 2,
          'pagination': {'cursor': '2', 'hasMore': true, 'event': 'load_more'},
          'items': [
            {
              'type': 'media_card',
              'itemId': 'work-1',
              'title': '雾港晨光',
              'subtitle': 'Atelier A',
              'badge': '4K',
              'onTap': {
                'type': 'open_detail',
                'itemId': 'work-1',
                'mediaType': 'gallery',
              },
            },
          ],
        },
      },
      {'type': 'future_unknown_widget', 'foo': 'bar'},
    ],
  },
};

void main() {
  group('T-08 SurfaceSpecValidator ceilings and graceful fallback', () {
    test(
      'skips unknown node with warning and enforces depth/node ceilings',
      () {
        final parsed = SurfaceSpecValidator.parse(_sampleDiscoverView());
        expect(parsed.view.title, '精选发现');
        expect(parsed.warnings, isNotEmpty);
        expect(parsed.warnings.first, contains('future_unknown_widget'));

        // Exceeding maxDepth > 8 must throw FormatException.
        Map<String, dynamic> deep = {
          'type': 'markdown_block',
          'markdown': 'leaf',
        };
        for (var i = 0; i < 10; i++) {
          deep = {'type': 'section', 'title': 'L$i', 'child': deep};
        }
        expect(
          () => SurfaceSpecValidator.parse({
            'schemaVersion': 1,
            'title': 'Deep',
            'layout': {
              'body': [deep],
            },
          }),
          throwsFormatException,
        );

        // Exceeding maxNodes > 500 must throw FormatException.
        final tooMany = List.generate(
          505,
          (i) => {'type': 'media_card', 'itemId': 'id-$i', 'title': 'T$i'},
        );
        expect(
          () => SurfaceSpecValidator.parse({
            'schemaVersion': 1,
            'title': 'Huge',
            'layout': {
              'body': [
                {'type': 'list', 'items': tooMany},
              ],
            },
          }),
          throwsFormatException,
        );
      },
    );
  });

  group('T-09 & T-10 SurfaceScreen end-to-end flows', () {
    testWidgets(
      'supports filter dispatch, pagination, navigate_surface, open_detail, and web auth reload',
      (tester) async {
        var loadCount = 0;
        String? openedItemId;
        String? navigatedSurfaceId;
        Uri? webAuthUri;

        final controller = SurfaceController(
          surfaceId: 'home',
          loader:
              ({
                required surfaceId,
                required params,
                required state,
                required cancellation,
              }) async {
                loadCount += 1;
                return _sampleDiscoverView(
                  period: state['period']?.toString() ?? 'day',
                );
              },
          actionInvoker:
              ({
                required surfaceId,
                required event,
                required payload,
                required state,
                required cancellation,
              }) async {
                if (event == 'change_period') {
                  final next = payload['value']?.toString() ?? 'week';
                  return {
                    'patchState': {'period': next},
                    'view': _sampleDiscoverView(period: next),
                  };
                }
                if (event == 'load_more') {
                  return {
                    'appendItems': {
                      'targetId': 'discover_grid',
                      'items': [
                        {
                          'type': 'media_card',
                          'itemId': 'work-2',
                          'title': '夜行铁道',
                          'onTap': {'type': 'open_detail', 'itemId': 'work-2'},
                        },
                      ],
                      'pagination': {'cursor': null, 'hasMore': false},
                    },
                  };
                }
                return {};
              },
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildPaperTheme(),
            home: SurfaceScreen(
              controller: controller,
              tier: VisualQualityTier.tier0Lite,
              showDiagnostics: true,
              onOpenDetail: (id, {mediaType, title}) async {
                openedItemId = id;
              },
              onNavigateSurface: (sid, params) async {
                navigatedSurfaceId = sid;
              },
              onOpenWebAuth: (url, origins, {title}) async {
                webAuthUri = url;
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('雾港晨光'), findsOneWidget);
        expect(find.textContaining('Schema 诊断'), findsOneWidget);

        // 1. Filter bar dispatch
        await tester.tap(find.text('周榜'));
        await tester.pumpAndSettle();
        expect(controller.state['period'], 'week');

        final verticalScroll = find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first;

        // 2. Cursor pagination appendItems (scroll into view for Sliver virtualization)
        await tester.scrollUntilVisible(
          find.text('加载更多'),
          200,
          scrollable: verticalScroll,
        );
        await tester.tap(find.text('加载更多'));
        await tester.pumpAndSettle();
        expect(find.text('夜行铁道'), findsOneWidget);
        expect(find.text('加载更多'), findsNothing);

        // 3. open_detail
        await tester.tap(find.text('夜行铁道'));
        await tester.pumpAndSettle();
        expect(openedItemId, 'work-2');

        // 4. navigate_surface (scroll back up to section header)
        await tester.scrollUntilVisible(
          find.text('查看榜单'),
          -200,
          scrollable: verticalScroll,
        );
        await tester.tap(find.text('查看榜单'));
        await tester.pumpAndSettle();
        expect(navigatedSurfaceId, 'ranking');

        // 5. open_web_auth triggers reload
        final loadsBeforeAuth = loadCount;
        await tester.scrollUntilVisible(
          find.text('前往登录'),
          -200,
          scrollable: verticalScroll,
        );
        await tester.tap(find.text('前往登录'));
        await tester.pumpAndSettle();
        expect(webAuthUri?.toString(), 'https://auth.example.com/login');
        expect(loadCount, loadsBeforeAuth + 1);

        controller.dispose();
      },
    );

    testWidgets('declarative feedback uses the shared top notification', (
      tester,
    ) async {
      final view = _sampleDiscoverView();
      view['layout']['body'].first['onAction'] = {
        'type': 'toast',
        'message': 'Shared feedback',
      };
      final controller = SurfaceController(
        surfaceId: 'notice',
        loader:
            ({
              required surfaceId,
              required params,
              required state,
              required cancellation,
            }) async => view,
        actionInvoker:
            ({
              required surfaceId,
              required event,
              required payload,
              required state,
              required cancellation,
            }) async => {},
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          home: SurfaceScreen(
            controller: controller,
            onOpenDetail: (_, {mediaType, title}) async {},
            onNavigateSurface: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('前往登录'));
      await tester.pumpAndSettle();
      expect(find.byType(WowToast), findsOneWidget);
      expect(find.text('Shared feedback'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      hideWowToast();
      await tester.pumpAndSettle();
    });

    testWidgets('contains plugin errors with retry card', (tester) async {
      var attempts = 0;
      final controller = SurfaceController(
        surfaceId: 'broken',
        loader:
            ({
              required surfaceId,
              required params,
              required state,
              required cancellation,
            }) async {
              attempts += 1;
              if (attempts == 1) throw StateError('sandbox crashed');
              return _sampleDiscoverView();
            },
        actionInvoker:
            ({
              required surfaceId,
              required event,
              required payload,
              required state,
              required cancellation,
            }) async => {},
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          home: SurfaceScreen(
            controller: controller,
            onOpenDetail: (_, {mediaType, title}) async {},
            onNavigateSurface: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('雾港晨光'), findsOneWidget);
      controller.dispose();
    });
  });
}
