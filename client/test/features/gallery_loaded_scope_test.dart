import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'source_host_test.dart' show fixture, FixtureRegistry;

class LoadedRegistry extends FixtureRegistry {
  LoadedRegistry(super.store);
  final requests = <Map<String, dynamic>>[];
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'describe') {
      return {
        'operations': ['browse', 'search'],
        'queryLanguage': 'q',
        'entries': [
          {'id': 'home', 'label': '首页'},
        ],
        'browseSpecs': [
          {
            'entry': 'home',
            'operation': 'search',
            'defaults': {'restrict': 'public'},
            'filters': [
              {
                'type': 'group',
                'label': 'Result state',
                'children': [
                  {
                    'key': 'special',
                    'label': '特别作品',
                    'type': 'boolean',
                    'scope': 'loaded',
                    'dataKey': 'extensions.special',
                  },
                ],
              },
              {
                'key': 'restrict',
                'type': 'select',
                'default': 'public',
                'options': [
                  {'value': 'public', 'label': '公开'},
                ],
              },
            ],
            'sorts': [
              {
                'value': 'views',
                'label': '浏览数',
                'scope': 'loaded',
                'dataKey': 'extensions.views',
                'reverse': 'viewsAsc',
              },
            ],
          },
        ],
      };
    }
    if (op != 'browse' && op != 'search') throw StateError(op);
    requests.add({...args});
    final page = args['cursor'] != null;
    return {
      'items': [
        {
          'id': page ? 'three' : 'one',
          'title': page ? '第三项' : '第一项',
          'extensions': {'special': true, 'views': page ? 20 : 1},
          'assets': [],
        },
        if (!page)
          {
            'id': 'two',
            'title': '第二项',
            'extensions': {'special': false, 'views': 9},
            'assets': [],
          },
        if (!page)
          for (var i = 0; i < 30; i++)
            {
              'id': 'extra$i',
              'title': '附加项$i',
              'extensions': {'special': true, 'views': 0},
              'assets': [],
            },
      ],
      'cursor': page ? null : {'next': 1},
    };
  }
}

void main() {
  testWidgets(
    'loaded edits do not request and pagination retains original remote conditions',
    (tester) async {
      final registry = LoadedRegistry((await fixture()).store);
      await registry.store.save(
        registry.store.find('sample.one').copyWith(navigation: {}),
      );
      await registry.gallery.setDisplay('sample.one', 'layout', 'list');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(
            home: SourceBrowser(
              instanceId: 'sample.one',
              parameters: {'query': 'cat sort:created_at', 'special': true},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.requests.length, 1);
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('特别作品（已加载结果）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('特别作品（已加载结果）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('排序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('浏览数'));
      await tester.pumpAndSettle();
      expect(registry.requests.length, 1);
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      expect(find.text('第二项'), findsNothing);
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -5000));
      await tester.pumpAndSettle();
      if (find.text('加载更多').evaluate().isNotEmpty) {
        await tester.tap(find.text('加载更多'));
      }
      await tester.pumpAndSettle();
      expect(registry.requests.length, 2);
      await tester.scrollUntilVisible(
        find.text('第三项'),
        -500,
        scrollable: find.byType(Scrollable).last,
      );
      for (final request in registry.requests) {
        expect(request['filters'], {'restrict': 'public'});
        expect(request.containsKey('special'), false);
        expect(request.containsKey('sort'), false);
        expect(request['query'], 'cat sort:created_at');
      }
      expect(
        tester.getTopLeft(find.text('第三项')).dy,
        lessThan(tester.getTopLeft(find.text('第一项')).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
