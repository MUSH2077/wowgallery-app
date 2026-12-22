import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_ordered_record.dart';
import 'package:wowgallery/features/source_host/gallery_regions.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'ordered_records_test.dart' show OrderedRegistry;
import 'source_host_test.dart' show fixture;

class RelationshipRegistry extends OrderedRegistry {
  RelationshipRegistry(super.store);
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'postPools') {
      reads.add((id, op, {...args}));
      return {
        'records': [
          for (var i = 0; i < 30; i++)
            {
              'id': 'pool-$i',
              'collectionId': 'pool-$i',
              'kind': 'orderedCollection',
              'title': 'Pool $i',
              'browseOperation': 'poolWorks',
              'parameters': {'focusId': 'current'},
            },
        ],
      };
    }
    if (op == 'poolWorks') {
      reads.add((id, op, {...args}));
      final next = args['focusId'] == 'next';
      return {
        'records': [
          {
            'id': 'header',
            'kind': 'orderedHeader',
            'title': 'Selected ${args['id']}',
            'notice': next ? '31 / 61' : '30 / 61',
          },
          {
            'id': 'work',
            'kind': 'orderedEntry',
            'contentType': 'work',
            'work': {
              'id': next ? 'next' : 'current',
              'title': next ? 'Next original' : 'Current original',
              'assets': [],
            },
          },
          if (!next)
            {
              'id': 'next',
              'collectionId': args['id'],
              'kind': 'orderedCollection',
              'title': 'Next',
              'browseOperation': 'poolWorks',
              'parameters': {'focusId': 'next'},
            },
        ],
      };
    }
    final result = await super.call(id, op, args, cancellation: cancellation);
    if (op == 'describe') {
      (result['operations'] as List).addAll(<String>['postPools', 'poolWorks']);
    }
    return result;
  }
}

void main() {
  testWidgets(
    'generic relation actions retain selected pool, focus and return position',
    (tester) async {
      final registry = RelationshipRegistry((await fixture()).store);
      await registry.store.save(
        registry.store.find('sample.one').copyWith(navigation: {}),
      );
      final description = SourceDescription.fromJson({
        'operations': ['postPools'],
        'presentation': {
          'work.information': {
            'blocks': [
              {
                'id': 'relationships',
                'type': 'actions',
                'dataKey': 'relationshipActions',
              },
            ],
          },
        },
      });
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: GalleryRegion(
                registry,
                description,
                const WorkRef('sample.one', 'original'),
                name: 'work.information',
                entity: {
                  'relationshipActions': [
                    {
                      'operation': 'postPools',
                      'label': 'Containing pools',
                      'page': true,
                    },
                  ],
                },
              ),
            ),
          ),
          GoRoute(
            path: '/sources/:instance/browse/:operation',
            builder: (_, state) => SourceBrowser(
              key: ValueKey(state.uri.toString()),
              instanceId: state.pathParameters['instance']!,
              operation: state.pathParameters['operation']!,
              parameters: state.uri.queryParameters,
            ),
          ),
          GoRoute(
            path: '/sources/:instance/works/:id',
            builder: (_, state) =>
                Scaffold(body: Text('Original ${state.pathParameters['id']}')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.reads, isEmpty);
      await tester.tap(find.text('Containing pools'));
      await tester.pumpAndSettle();
      expect(
        registry.reads.where((r) => r.$2 == 'postPools'),
        hasLength(1),
        reason:
            'Reads: ${registry.reads}; visible text: '
            '${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).toList()}',
      );
      expect(
        registry.reads.singleWhere((r) => r.$2 == 'postPools').$3['id'],
        'original',
      );
      final scrollable = find
          .descendant(
            of: find.byType(SourceBrowser),
            matching: find.byType(Scrollable),
          )
          .last;
      await tester.scrollUntilVisible(
        find.text('Pool 20'),
        600,
        scrollable: scrollable,
      );
      final offset = tester.state<ScrollableState>(scrollable).position.pixels;
      expect(offset, greaterThan(500));
      await tester.tap(find.text('Pool 20'));
      await tester.pumpAndSettle();
      expect(find.text('Selected pool-20'), findsOneWidget);
      expect(find.text('30 / 61'), findsOneWidget);
      expect(registry.reads.last.$3['focusId'], 'current');
      await tester.tap(find.text('Current original'));
      await tester.pumpAndSettle();
      expect(find.text('Original current'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('31 / 61'), findsOneWidget);
      expect(find.text('Next original'), findsOneWidget);
      expect(registry.reads.last.$3['id'], 'pool-20');
      expect(registry.reads.last.$3['focusId'], 'next');
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('30 / 61'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      final returned = find
          .descendant(
            of: find.byType(SourceBrowser),
            matching: find.byType(Scrollable),
          )
          .last;
      expect(
        tester.state<ScrollableState>(returned).position.pixels,
        closeTo(offset, 1),
      );
      expect(registry.reads.where((r) => r.$2 == 'postPools'), hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ordered thumbnails retain the existing restricted-content reveal mask',
    (tester) async {
      final registry = RelationshipRegistry((await fixture()).store);
      await registry.gallery.setDisplay('sample.one', 'restrictedMask', true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GalleryOrderedRecord(
              registry,
              'sample.one',
              SourceDescription.fromJson({
                'operations': ['getWork'],
              }),
              {
                'id': 'masked',
                'kind': 'orderedEntry',
                'contentType': 'work',
                'work': {
                  'id': 'restricted',
                  'title': 'Rated work',
                  'rating': 'q',
                  'assets': [
                    {
                      'id': 'restricted',
                      'thumbnailUrl': 'https://example.test/thumbnail.jpg',
                    },
                  ],
                },
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GalleryRestrictedPreview), findsOneWidget);
      expect(find.byType(SourceImage), findsNothing);
      await tester.tap(find.byIcon(Icons.visibility_off_outlined));
      await tester.pump();
      expect(find.byType(SourceImage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
