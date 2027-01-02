import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_ordered_record.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_session.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'source_host_test.dart' show FixtureRegistry, fixture;

class OrderedRegistry extends FixtureRegistry {
  OrderedRegistry(super.store);
  final reads = <(String, String, Map<String, dynamic>)>[];
  Completer<Map<String, dynamic>>? pending;
  bool failMore = false;
  @override
  bool Function() get dataSaver =>
      () => true;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    reads.add((id, op, {...args}));
    if (op == 'describe') {
      return {
        'operations': [
          'browse',
          'creator',
          'creatorWorks',
          'creatorCollections',
          'collection',
          'getWork',
        ],
        'entries': [
          {'id': 'home', 'label': 'Home'},
        ],
      };
    }
    if (op == 'creator') {
      return {
        'id': args['id'],
        'name': 'Curator',
        'pages': [
          {
            'operation': 'creatorCollections',
            'label': 'Collections',
            'placement': 'profile',
          },
        ],
      };
    }
    if (op == 'creatorWorks' || op == 'browse') return {'items': []};
    if (op == 'collection' || op == 'creatorCollections') {
      if (pending != null) return pending!.future;
      if (args['cursor'] != null && failMore) {
        throw const PluginExecutionException('Try again', code: 'network');
      }
      final offset = args['cursor'] == null ? 0 : 30;
      return {
        'records': [
          if (offset == 0)
            {
              'id': 'header',
              'kind': 'orderedHeader',
              'title': 'Ordered collection',
              'creatorLabel': 'Curated by',
              'creator': {'name': 'Curator'},
            },
          for (var i = offset; i < offset + 30; i++)
            {
              'id': 'tile-$i',
              'kind': 'orderedEntry',
              'contentType': i == 1 ? 'work' : 'text',
              if (i == 1) 'work': {'id': 'original', 'title': 'Original work'},
              if (i == 1) 'creatorLabel': 'Work by',
              if (i == 1)
                'creator': {'id': 'different-author', 'name': 'Artist'},
              if (i != 1) 'text': 'Paragraph $i',
            },
        ],
        'cursor': offset == 0 ? {'page': 2} : null,
      };
    }
    return super.call(id, op, args, cancellation: cancellation);
  }
}

void main() {
  testWidgets(
    'ordered work previews respect manga covers without changing pages',
    (tester) async {
      final registry = OrderedRegistry((await fixture()).store);
      for (final (type, cover, expected) in [
        ('manga', 'jacket', 'jacket'),
        ('manga', 'separate', 'separate'),
        ('manga', null, 'page1'),
        ('illustration', 'jacket', 'page1'),
      ]) {
        final work = {
          'id': 'book',
          'type': type,
          'assets': [
            {'id': 'page1'},
            {'id': 'jacket'},
          ],
          'extensions': {
            if (cover == 'jacket') 'coverAssetId': cover,
            if (cover == 'separate') 'cover': {'id': cover},
          },
        };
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
                  'id': 'entry',
                  'kind': 'orderedEntry',
                  'contentType': 'work',
                  'work': work,
                },
              ),
            ),
          ),
        );
        final image = tester.widget<SourceImage>(find.byType(SourceImage));
        expect(image.ref.id, expected, reason: '$type / $cover');
        expect(image.asset?['id'], expected);
        expect(jsonMaps(work['assets']).first['id'], 'page1');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'ordered actions require an offered operation and an owner callback',
    (tester) async {
      final registry = OrderedRegistry((await fixture()).store);
      for (final mode in ['supported', 'unavailable', 'noOwner']) {
        Map<String, dynamic>? received;
        final action = {
          'id': 'mark',
          'operation': 'mark',
          'label': 'Mark entry',
        };
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GalleryOrderedRecord(
                registry,
                'sample.one',
                SourceDescription.fromJson({
                  'operations': mode == 'unavailable' ? [] : ['mark'],
                }),
                {
                  'id': 'heading',
                  'kind': 'orderedHeader',
                  'title': 'Editable heading',
                  'actions': [action],
                },
                onAction: mode == 'noOwner'
                    ? null
                    : (value) async {
                        received = value;
                      },
              ),
            ),
          ),
        );
        expect(find.text('Editable heading'), findsOneWidget);
        final button = find.widgetWithText(OutlinedButton, 'Mark entry');
        if (mode == 'supported') {
          expect(button, findsOneWidget);
          await tester.tap(button);
          expect(received, action);
        } else {
          expect(button, findsNothing);
          expect(received, isNull);
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'blocked thumbnail references are withheld before their first frame',
    (tester) async {
      final registry = OrderedRegistry((await fixture()).store);
      await registry.gallery.block('sample.one', 'tag', 'blocked-tag');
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
                'id': 'blocked-entry',
                'kind': 'orderedEntry',
                'contentType': 'work',
                'title': 'Hidden title',
                'work': {
                  'id': 'hidden',
                  'title': 'Hidden title',
                  'tags': ['blocked-tag'],
                  'assets': [
                    {
                      'id': 'hidden',
                      'thumbnailUrl':
                          'https://example.test/private-thumbnail.jpg',
                    },
                  ],
                },
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hidden title'), findsNothing);
      expect(find.byType(SourceImage), findsNothing);
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
      expect(registry.reads, isEmpty);
    },
  );

  testWidgets('locked document reveals only through its explicit button', (
    tester,
  ) async {
    final registry = OrderedRegistry((await fixture()).store);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: GalleryOrderedRecord(
              registry,
              'sample.one',
              SourceDescription.fromJson({
                'operations': ['collection'],
              }),
              {
                'id': 'spoiler',
                'collectionId': '123',
                'kind': 'orderedHeader',
                'title': 'Spoiler collection',
                'notice': 'Content is hidden',
                'browseOperation': 'collection',
                'parameters': {'revealSpoilers': true},
                'submitLabel': 'Reveal spoiler content',
              },
            ),
          ),
        ),
        GoRoute(
          path: '/sources/:instance/browse/:operation',
          builder: (_, state) => Scaffold(
            body: Text(
              'Revealed ${state.uri.queryParameters['revealSpoilers']}',
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spoiler collection'));
    await tester.pumpAndSettle();
    expect(find.text('Content is hidden'), findsOneWidget);
    expect(find.text('Revealed true'), findsNothing);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Reveal spoiler content'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Revealed true'), findsOneWidget);
  });

  Future<(OrderedRegistry, GoRouter)> open(
    WidgetTester tester,
    String path,
  ) async {
    final registry = OrderedRegistry((await fixture()).store);
    await registry.store.save(
      registry.store.find('sample.one').copyWith(navigation: {}),
    );
    final router = GoRouter(
      initialLocation: path,
      routes: [
        GoRoute(
          path: '/collection',
          builder: (_, _) => const SourceBrowser(
            instanceId: 'sample.one',
            operation: 'collection',
            parameters: {'id': 'collection'},
          ),
        ),
        GoRoute(
          path: '/creator',
          builder: (_, _) =>
              const SourceCreator(CreatorRef('sample.one', 'curator')),
        ),
        GoRoute(
          path: '/sources/:instance/works/:id',
          builder: (_, state) => Scaffold(
            body: Text(
              'Detail ${state.pathParameters['instance']} ${state.pathParameters['id']}',
            ),
          ),
        ),
        GoRoute(
          path: '/sources/:instance/browse/:operation',
          builder: (_, state) => SourceBrowser(
            instanceId: state.pathParameters['instance']!,
            operation: state.pathParameters['operation']!,
            parameters: state.uri.queryParameters,
          ),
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
    return (registry, router);
  }

  testWidgets(
    'mixed records preserve order and open the original work without prefetched details',
    (tester) async {
      final (registry, router) = await open(tester, '/collection');
      expect(registry.reads.where((v) => v.$2 == 'collection'), hasLength(1));
      expect(registry.reads.where((v) => v.$2 == 'getWork'), isEmpty);
      expect(find.text('Curated by Curator'), findsOneWidget);
      expect(find.text('Work by Artist'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Paragraph 0')).dy,
        lessThan(tester.getTopLeft(find.text('Original work')).dy),
      );
      await tester.tap(find.text('Original work'));
      await tester.pumpAndSettle();
      expect(find.text('Detail sample.one original'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Paragraph 0'), findsOneWidget);
      expect(registry.reads.where((v) => v.$2 == 'collection'), hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ordinary author and profile do not prefetch collections', (
    tester,
  ) async {
    final (registry, _) = await open(tester, '/creator');
    expect(registry.reads.where((v) => v.$2 == 'creatorCollections'), isEmpty);
    await tester.tap(find.text('资料'));
    await tester.pumpAndSettle();
    expect(registry.reads.where((v) => v.$2 == 'creatorCollections'), isEmpty);
    await tester.ensureVisible(find.text('Collections'));
    await tester.tap(find.text('Collections'));
    await tester.pumpAndSettle();
    expect(
      registry.reads.where((v) => v.$2 == 'creatorCollections'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'blocked referenced works keep a placeholder without opening or loading media',
    (tester) async {
      final (registry, _) = await open(tester, '/collection');
      final count = registry.reads.length;
      await registry.gallery.block('sample.one', 'work', 'original');
      await tester.pumpAndSettle();
      expect(find.text('Original work'), findsNothing);
      expect(find.text('Work by Artist'), findsNothing);
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
      expect(find.text('Paragraph 0'), findsOneWidget);
      expect(registry.reads, hasLength(count));
    },
  );

  test(
    'ordered pages retain prior content on failure and reject late account results',
    () async {
      final registry = OrderedRegistry((await fixture()).store);
      final session = SourceSessionController(registry, 'sample.one');
      addTearDown(session.dispose);
      final first = await session.load('collection', 'collection', {
        'id': 'one',
      }, refreshOn: {});
      expect(jsonMaps(first.data['records']), hasLength(31));
      registry.failMore = true;
      await expectLater(
        session.load(
          'collection',
          'collection',
          {'id': 'one', 'cursor': first.data['cursor']},
          more: true,
          refreshOn: {},
        ),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(jsonMaps(first.data['records']), hasLength(31));
      registry.failMore = false;
      final continued = await session.load(
        'collection',
        'collection',
        {'id': 'one', 'cursor': first.data['cursor']},
        more: true,
        refreshOn: {},
      );
      expect(jsonMaps(continued.data['records']), hasLength(61));
      registry.pending = Completer();
      final late = session.load('other', 'collection', {
        'id': 'two',
      }, refreshOn: {});
      final rejected = expectLater(
        late,
        throwsA(isA<PluginExecutionException>()),
      );
      await Future<void>.delayed(Duration.zero);
      await registry.invalidateAccount('sample.one');
      registry.pending!.complete({
        'records': [
          {'id': 'late', 'kind': 'orderedEntry', 'text': 'Old account'},
        ],
      });
      await rejected;
      expect(
        session.page(
          'other',
          SourceSessionController.queryKey('collection', {'id': 'two'}),
        ),
        isNull,
      );
    },
  );

  testWidgets(
    'unsupported and restricted records preserve their labels at large text scale',
    (tester) async {
      final registry = OrderedRegistry((await fixture()).store);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 800),
                textScaler: TextScaler.linear(2),
              ),
              child: SingleChildScrollView(
                child: GalleryOrderedRecord(
                  registry,
                  'sample.one',
                  SourceDescription.fromJson({'operations': []}),
                  {
                    'id': 'unknown',
                    'kind': 'orderedEntry',
                    'contentType': 'unknown',
                    'notice': 'Unavailable entry stays here',
                  },
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Unavailable entry stays here'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
