import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_detail_preview.dart';
import 'package:wowgallery/features/source_host/gallery_detail_info.dart';
import 'package:wowgallery/features/source_host/host_library_actions.dart';
import 'package:wowgallery/features/source_host/creator_library_actions.dart';
import 'package:wowgallery/features/source_host/gallery_catalog.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/wow_creator_tile.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'gallery_detail_loading_test.dart'
    show DetailLoadingRegistry, detailWork;
import 'gallery_preview_settings_test.dart' show app;
import 'source_host_test.dart' show fixture;
import 'gallery_detail_continuity_test.dart' show enterDetails;
import 'gallery_card_preview_test.dart' show pictureWork;
import 'gallery_detail_preview_test.dart' show HintRegistry;

class OrderedDetailRegistry extends DetailLoadingRegistry {
  OrderedDetailRegistry(super.store, super.file);

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation == 'describe') {
      result['operations'] = [
        ...result['operations'] as List,
        'comments',
        'series',
        'follow',
      ];
      result['presentation'] = {
        'work.information': {
          'order': [
            'library',
            'actions',
            'pluginActions',
            'pluginComments',
            'pluginSeries',
            'title',
            'statistics',
            'creator',
            'tags',
            'body',
            'translation',
          ],
          'blocks': [
            {
              'id': 'pluginComments',
              'type': 'comments',
              'label': 'Comments link',
            },
            {
              'id': 'pluginSeries',
              'type': 'series',
              'operation': 'series',
              'value': {'id': 'series', 'title': 'Series link'},
            },
            {
              'id': 'pluginActions',
              'type': 'actions',
              'actions': [
                {'operation': 'favorite', 'label': 'Remote favorite'},
              ],
            },
            {
              'id': 'translation',
              'type': 'body',
              'label': 'Translation',
              'dataKey': 'translation',
            },
          ],
        },
      };
    }
    return result;
  }
}

void main() {
  testWidgets('author import stays in the same author row', (tester) async {
    final registry = OrderedDetailRegistry(
      (await fixture()).store,
      File('unused'),
    );
    final work = SourceWork.fromJson('sample.one', {
      ...detailWork('Title').data,
      'creator': {'id': 'author', 'name': 'Known author'},
    });
    await tester.pumpWidget(app(registry, SourceWorkDetail(work.ref)));
    await tester.pump();
    await tester.pump();
    registry.pending.single.complete(work);
    await tester.pumpAndSettle();
    final row = find.ancestor(
      of: find.text('Known author'),
      matching: find.byType(WowCreatorTile),
    );
    expect(
      find.descendant(of: row, matching: find.byType(AuthorLibraryButton)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.byType(GalleryFollowButton)),
      findsOneWidget,
    );
    final import = find.byType(AuthorLibraryButton);
    final button = find.descendant(
      of: import,
      matching: find.byType(FilledButton),
    );
    expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    expect(
      find.descendant(
        of: import,
        matching: find.byIcon(Icons.library_add_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: import, matching: find.text('入库')),
      findsOneWidget,
    );
    await tester.tapAt(tester.getTopLeft(import) + const Offset(1, 24));
    await tester.pump();
    // The decorative stripe must not bubble into creator navigation.
    expect(tester.takeException(), isNull);
  });

  for (final identity in ['id', 'lookupKey']) {
    testWidgets('fresh $identity-only creator keeps navigation and actions', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const author = 'identity-only-author-with-a-long-public-identifier';
      final registry = OrderedDetailRegistry(
        (await fixture()).store,
        File('unused'),
      );
      final work = SourceWork.fromJson('sample.one', {
        ...detailWork('Title').data,
        'description': 'Known body for an author without a display name',
        'creator': {identity: author, 'name': ''},
      });
      final preview = GalleryDetailPreview.capture(
        registry,
        work,
        registry.browseSessionContext(work.instanceId),
      );
      final inheritedCreator = preview!.resolve(registry, work.ref)!.creator;
      expect(inheritedCreator.containsKey('id'), isFalse);
      expect(inheritedCreator.containsKey('lookupKey'), isFalse);
      expect(inheritedCreator, {'displayName': author});
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => SourceWorkDetail(work.ref, preview: preview),
          ),
          GoRoute(
            path: creatorPath(work.instanceId, author),
            builder: (_, _) =>
                const Scaffold(body: Text('Creator destination')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        app(registry, const SizedBox.shrink(), router: router),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(AuthorLibraryButton), findsNothing);
      expect(find.byType(GalleryFollowButton), findsNothing);
      expect(find.text(author), findsOneWidget);
      final readonlyRow = find.ancestor(
        of: find.text(author),
        matching: find.byType(WowCreatorTile),
      );
      final readonlyAvatar = find.descendant(
        of: readonlyRow,
        matching: find.byType(WowCreatorAvatar),
      );
      await tester.tap(find.text(author));
      await tester.pumpAndSettle();
      await tester.tap(readonlyAvatar);
      await tester.pumpAndSettle();
      expect(find.text('Creator destination'), findsNothing);
      expect(registry.pending, hasLength(1));
      final body = find.byType(GalleryWorkBody);
      final before = tester.getTopLeft(body).dy;
      registry.pending.single.complete(work);
      for (var frame = 0; frame < 7; frame++) {
        await tester.pump(const Duration(milliseconds: 32));
        expect(tester.getTopLeft(body).dy, closeTo(before, 0.5));
      }
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(body).dy, closeTo(before, 0.5));
      final row = find.ancestor(
        of: find.text(author),
        matching: find.byType(WowCreatorTile),
      );
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byType(AuthorLibraryButton)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.byType(GalleryFollowButton)),
        findsOneWidget,
      );
      await tester.tap(find.text(author));
      await tester.pumpAndSettle();
      expect(find.text('Creator destination'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      final avatar = find.descendant(
        of: row,
        matching: find.byType(WowCreatorAvatar),
      );
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      expect(find.text('Creator destination'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('public creator handle is inherited below the author name', (
    tester,
  ) async {
    final registry = DetailLoadingRegistry(
      (await fixture()).store,
      File('unused'),
    );
    final work = SourceWork.fromJson('sample.one', {
      ...detailWork('Title').data,
      'creator': {
        'id': 'author',
        'name': 'Known author',
        'profileFields': [
          {
            'label': 'Username',
            'value': '@known_author',
            'url': 'https://example.invalid/private',
          },
          {'label': 'Other', 'value': 'Not inherited'},
        ],
      },
    });
    final preview = GalleryDetailPreview.capture(
      registry,
      work,
      registry.browseSessionContext(work.instanceId),
    )!;
    expect(preview.resolve(registry, work.ref)!.creator['profileFields'], [
      {'value': '@known_author'},
    ]);
    await tester.pumpWidget(
      app(registry, SourceWorkDetail(work.ref, preview: preview)),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('@known_author'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('@known_author')).dy,
      greaterThan(tester.getBottomLeft(find.text('Known author')).dy),
    );
    expect(find.byType(AuthorLibraryButton), findsNothing);
    registry.pending.single.complete(work);
    await tester.pumpAndSettle();
    expect(find.text('@known_author'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('declared legacy action order stays below body and translation', (
    tester,
  ) async {
    final registry = OrderedDetailRegistry(
      (await fixture()).store,
      File('unused'),
    );
    final work = SourceWork.fromJson('sample.one', {
      ...detailWork('Title').data,
      'description': 'Known body',
      'translation': 'Translated body',
    });
    final preview = GalleryDetailPreview.capture(
      registry,
      work,
      registry.browseSessionContext(work.instanceId),
    );
    await tester.pumpWidget(
      app(registry, SourceWorkDetail(work.ref, preview: preview)),
    );
    await tester.pump();
    await tester.pump();
    final body = find.textContaining('Known body', findRichText: true);
    final before = tester.getTopLeft(body).dy;
    registry.pending.single.complete(work);
    await tester.pumpAndSettle();
    final translation = find.textContaining(
      'Translated body',
      findRichText: true,
    );
    expect(tester.getTopLeft(body).dy, closeTo(before, .5));
    expect(
      tester.getTopLeft(find.byType(WorkLibraryActions)).dy,
      greaterThan(tester.getBottomLeft(translation).dy),
    );
    expect(find.text('Translation'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Remote favorite')).dy,
      greaterThan(tester.getBottomLeft(translation).dy),
    );
    for (final label in ['Comments link', 'Series link']) {
      expect(
        tester.getTopLeft(find.text(label)).dy,
        greaterThan(tester.getBottomLeft(translation).dy),
      );
    }
    expect(tester.takeException(), isNull);
  });

  for (final scenario in [
    (width: 420.0, scale: 1.0, scroll: false),
    (width: 320.0, scale: 1.8, scroll: false),
    (width: 1100.0, scale: 1.0, scroll: false),
    (width: 420.0, scale: 1.0, scroll: true),
  ]) {
    testWidgets(
      'fresh detail actions do not move inherited body text $scenario',
      (tester) async {
        tester.view.physicalSize = Size(scenario.width, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final registry = DetailLoadingRegistry(
          (await fixture()).store,
          File('unused'),
        );
        final work = SourceWork.fromJson('sample.one', {
          ...detailWork('Stable title').data,
          'pageUrl': 'https://example.invalid/work',
          'description': scenario.scroll
              ? List.generate(50, (i) => 'Body line $i').join('\n')
              : 'Body remains at the same position',
          'creator': {
            'id': 'author',
            'name': 'Known author with a long display name that wraps',
            'profileFields': [
              {'value': '@known_author'},
            ],
          },
          'tags': ['known-tag'],
        });
        final preview = GalleryDetailPreview.capture(
          registry,
          work,
          registry.browseSessionContext(work.instanceId),
        );
        await tester.pumpWidget(
          app(
            registry,
            SourceWorkDetail(work.ref, preview: preview),
            scale: scenario.scale,
          ),
        );
        await tester.pump();
        await tester.pump();
        final body = find.byType(GalleryWorkBody);
        if (scenario.scroll) {
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -120),
          );
          await tester.pumpAndSettle();
        }
        final before = tester.getTopLeft(body);
        final authorBefore = tester.getSize(find.text(work.creator['name']));
        expect(find.byType(WorkLibraryActions), findsNothing);
        registry.pending.single.complete(work);
        // Check the first accepted frame and each step of the controls' reveal.
        for (var i = 0; i < 7; i++) {
          await tester.pump(const Duration(milliseconds: 32));
          expect(tester.getTopLeft(body).dy, closeTo(before.dy, 0.5));
          expect(tester.getSize(find.text(work.creator['name'])), authorBefore);
        }
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(body).dy, closeTo(before.dy, 0.5));
        expect(find.byType(WorkLibraryActions), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('inheriting text does not prefetch other list attachments', (
    tester,
  ) async {
    // Hold the media response while counting requests; do not start decoding.
    final registry = HintRegistry((await fixture()).store, File('unused'));
    final work = SourceWork.fromJson('sample.one', {
      ...detailWork('Cover only').data,
      'description': 'Known text',
      'assets': [
        for (final id in ['cover', 'second', 'third'])
          {'id': id, 'width': 400, 'height': 300},
      ],
    });
    final preview = GalleryDetailPreview.capture(
      registry,
      work,
      registry.browseSessionContext(work.instanceId),
    );
    await tester.pumpWidget(
      app(registry, SourceWorkDetail(work.ref, preview: preview)),
    );
    await tester.pump();
    await tester.pump();
    expect(registry.requests.map((request) => request.id).toSet(), {'cover'});
    expect(registry.pending, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    registry.pending.single.complete(work);
    await tester.pumpAndSettle();
  });
  testWidgets('card transition retains known text while detail reads wait', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final work = SourceWork.fromJson('sample.one', {
      ...pictureWork(count: 1).data,
      'description': 'Text during the image flight',
      'creator': {'id': 'creator', 'name': 'Flight author'},
    });
    final (registry, _) = await enterDetails(
      tester,
      fromCard: true,
      work: work,
      holdDescription: true,
    );
    final page = find.byType(SourceWorkDetail);
    expect(
      find.descendant(of: page, matching: find.text('Flight author')),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 340));
    expect(
      find.descendant(
        of: page,
        matching: find.textContaining(
          'Text during the image flight',
          findRichText: true,
        ),
      ),
      findsOneWidget,
    );
    expect(find.byType(WorkLibraryActions), findsNothing);
    expect(registry.details, hasLength(1));
    registry.details.single.completeError(
      const PluginExecutionException('Denied', code: 'permission'),
    );
    registry.descriptionGate.complete();
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: page, matching: find.text('Flight author')),
      findsNothing,
    );
    expect(find.byType(SourceFailure), findsOneWidget);
  });
  testWidgets('detail inherits immutable text before the fresh response', (
    tester,
  ) async {
    final registry = DetailLoadingRegistry(
      (await fixture()).store,
      File('unused'),
    );
    final work = SourceWork.fromJson('sample.one', {
      ...detailWork('Preview title').data,
      'descriptionHtml': '<p>Already known <b>body</b></p>',
      'creator': {'id': 'author', 'name': 'Known author'},
      'tags': [
        {'name': 'known-tag', 'translatedName': 'Known translation'},
      ],
      'stats': {'views': 123},
      'postedAt': '2026-10-19T10:00:00Z',
    });
    final preview = GalleryDetailPreview.capture(
      registry,
      work,
      registry.browseSessionContext(work.instanceId),
    )!;
    work.data['descriptionHtml'] = 'MUTATED';
    work.creator['name'] = 'MUTATED';
    await tester.pumpWidget(
      app(registry, SourceWorkDetail(work.ref, preview: preview)),
    );
    await tester.pump();
    await tester.pump();
    final page = find.byType(SourceWorkDetail);
    expect(
      find.descendant(of: page, matching: find.text('Known author')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: page,
        matching: find.textContaining('Already known body', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(find.text('#known-tag'), findsOneWidget);
    expect(find.text('Known translation'), findsOneWidget);
    expect(find.text('123'), findsOneWidget);
    expect(find.byType(WorkLibraryActions), findsNothing);
    expect(
      tester.widget<GalleryDetailTag>(find.byType(GalleryDetailTag)).onTap,
      isNull,
    );
    expect(find.byType(RelatedWorks), findsNothing);
    expect(registry.pending, hasLength(1));
    registry.pending.single.complete(
      SourceWork.fromJson('sample.one', {
        ...detailWork('Fresh title').data,
        'descriptionHtml': '<p>Fresh body</p>',
        'creator': {'id': 'author', 'name': 'Fresh author'},
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Known author'), findsNothing);
    expect(
      find.textContaining('Already known body', findRichText: true),
      findsNothing,
    );
    expect(find.text('Fresh author'), findsOneWidget);
    expect(
      find.textContaining('Fresh body', findRichText: true),
      findsOneWidget,
    );
  });

  for (final invalidation in ['account', 'permission']) {
    testWidgets('inherited text disappears after $invalidation invalidation', (
      tester,
    ) async {
      final registry = DetailLoadingRegistry(
        (await fixture()).store,
        File('unused'),
      );
      final work = SourceWork.fromJson('sample.one', {
        ...detailWork('Private title').data,
        'description': 'Private body',
        'creator': {
          'name': 'Private author',
          'profileFields': [
            {'value': '@private_creator'},
          ],
        },
      });
      final preview = GalleryDetailPreview.capture(
        registry,
        work,
        registry.browseSessionContext(work.instanceId),
      );
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(work.ref, preview: preview)),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Private author'), findsOneWidget);
      expect(find.text('@private_creator'), findsOneWidget);
      if (invalidation == 'account') {
        await registry.invalidateAccount(work.instanceId);
        registry.pending.single.complete(work);
      } else {
        registry.pending.single.completeError(
          const PluginExecutionException('Denied', code: 'permission'),
        );
      }
      await tester.pumpAndSettle();
      expect(find.text('Private author'), findsNothing);
      expect(find.text('@private_creator'), findsNothing);
      expect(
        find.textContaining('Private body', findRichText: true),
        findsNothing,
      );
      expect(find.byType(SourceFailure), findsOneWidget);
      expect(registry.gallery.local(work.instanceId)['history'] ?? [], isEmpty);
    });
  }
}
