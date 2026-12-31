import 'dart:io';
import 'dart:convert';
import 'package:wowgallery/library/public_snapshot.dart';
import 'package:wowgallery/plugins/work_cover.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_catalog.dart';
import 'package:wowgallery/features/source_host/gallery_detail_layout.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import 'package:wowgallery/features/source_host/host_library_actions.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/reader_progress.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';
import 'gallery_preview_settings_test.dart' show PreviewRegistry, app;
import 'source_host_test.dart' show fixture;

class _Registry extends PreviewRegistry {
  _Registry(super.store, super.file);
  final reads = <String>[];
  bool wrongId = false;
  bool nativeSetup = false;
  Map<String, dynamic>? customDescriptionJson;
  Map<String, dynamic>? customCommentsResponse;
  @override
  Future<SourceDescription> describe(SourceInstance instance) {
    if (customDescriptionJson != null) {
      return Future.value(SourceDescription.fromJson(customDescriptionJson!));
    }
    if (!nativeSetup) return super.describe(instance);
    return Future.value(
      SourceDescription.fromJson({
        'operations': ['getWork', 'beginAuth', 'completeAuth'],
        'auth': {'kind': 'form'},
        'settings': [
          {
            'key': 'connectionKey',
            'group': 'connection',
            'label': 'Access',
            'secret': true,
          },
        ],
      }),
    );
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> p, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'comments' && customCommentsResponse != null) {
      return customCommentsResponse!;
    }
    return super.call(id, op, p, cancellation: cancellation);
  }

  @override
  Future<SourceWork> getWork(
    WorkRef ref, {
    PluginCancellation? cancellation,
  }) async {
    reads.add(ref.id);
    if (ref.id == 'book') return work;
    return SourceWork.fromJson(ref.instanceId, {
      'id': wrongId ? 'wrong' : ref.id,
      'type': 'manga',
      'title': 'Second chapter',
      'assets': [
        {'id': 'p1'},
        {'id': 'p2'},
      ],
    });
  }
}

void main() {
  late _Registry registry;
  setUp(() async {
    registry = _Registry(
      (await fixture()).store,
      File('test/fixtures/gallery_preview.png'),
    );
    registry.customWork = SourceWork.fromJson('sample.one', {
      'type': 'manga',
      'id': 'book',
      'title': 'Field notes',
      'mediaComplete': false,
      'assets': [
        {'id': 'cover'},
      ],
      'description': 'A sketchbook',
      'tags': ['Sketch'],
      'extensions': {
        'chapters': [
          {'id': 'one', 'title': 'First chapter'},
          {'id': 'two', 'title': 'Second chapter', 'pageCount': 2},
          {'id': 'two', 'title': 'Duplicate'},
          {'id': 'book', 'title': 'Recursive'},
        ],
      },
    });
  });
  test(
    'detached cover keeps only a reference in the library and never enters pages',
    () {
      final book = SourceWork.fromJson('sample.one', {
        'type': 'manga',
        'id': 'catalog',
        'coverResource': {
          'kind': 'http',
          'locator': 'https://images.invalid/jacket.png',
          'headers': {'Referer': 'https://private.invalid/'},
        },
        'assets': [
          {'id': 'first'},
          {'id': 'second'},
        ],
      });
      expect(
        book.displayCover!['thumbnailResource'],
        book.data['coverResource'],
      );
      expect(book.assets.map((a) => a['id']), ['first', 'second']);
      expect(book.pageCount, 2);
      final snapshot = workSnapshot(book);
      expect(jsonEncode(snapshot), isNot(contains('.invalid')));
      final restored = SourceWork.fromJson(book.instanceId, snapshot);
      expect(restored.displayCover!['id'], 'cover');
      expect(restored.displayCover!.containsKey('thumbnailResource'), isFalse);
      expect(restored.pageCount, 2);
      for (final type in ['image', 'video']) {
        expect(
          SourceWork.fromJson(book.instanceId, {
            ...book.data,
            'type': type,
          }).displayCover!['id'],
          'first',
        );
      }
    },
  );
  test(
    'named cover may follow a page, ordinary manga keep first page as fallback',
    () {
      SourceWork sample(List<String> ids) => SourceWork.fromJson('sample.one', {
        'id': 'sample',
        'type': 'manga',
        'assets': [
          for (final id in ids) {'id': id},
        ],
      });
      expect(sample(['page', 'cover']).displayCover!['id'], 'cover');
      expect(sample(['one', 'two']).displayCover!['id'], 'one');
      expect(sample([]).displayCover, isNull);
    },
  );
  testWidgets('standalone cover is never used as a chapter page', (
    tester,
  ) async {
    registry.customWork = SourceWork.fromJson('sample.one', {
      'id': 'book',
      'type': 'manga',
      'extensions': {
        'cover': {
          'id': 'jacket',
          'thumbnailUrl': 'https://example.invalid/jacket.png',
        },
      },
      'assets': [
        {'id': 'page1'},
        {'id': 'page2'},
      ],
    });
    await tester.pumpWidget(app(registry, SourceWorkDetail(registry.work.ref)));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SourceImage>(find.byType(SourceImage).first).ref.id,
      'jacket',
    );
    expect(registry.requests.map((r) => r.id), isNot(contains('page1')));
    final start = find.byKey(const ValueKey('manga-read'));
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SourceMediaViewer), findsOneWidget);
    expect(registry.requests.map((r) => r.id), contains('page1'));
  });
  for (final setup in ['connection', 'account', 'https://invalid.example']) {
    testWidgets(
      'saved book can only offer a declared native settings action: $setup',
      (tester) async {
        registry.nativeSetup = true;
        registry.customWork = SourceWork.fromJson('sample.one', {
          'type': 'manga',
          'id': 'book',
          'title': 'Imported',
          'mediaComplete': false,
          'assets': [],
          'extensions': {'readerSetup': setup},
        });
        await tester.pumpWidget(
          app(registry, SourceWorkDetail(registry.work.ref)),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('manga-reader-setup')),
          setup.startsWith('http') ? findsNothing : findsOneWidget,
        );
        expect(find.byKey(const ValueKey('manga-read-web')), findsNothing);
        expect(registry.reads, ['book']);
      },
    );
  }
  testWidgets(
    'manga is independent, loads only the selected chapter, resumes by account',
    (tester) async {
      await ReaderProgressStore(registry.store.preferences).save(
        'sample.one',
        'anonymous',
        'two',
        const ReaderPosition('p2', 1, 0),
      );
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GalleryDetailLayout), findsNothing);
      expect(find.byType(WorkLibraryActions), findsOneWidget);
      expect(find.byKey(const ValueKey('detail-library-dock')), findsOneWidget);
      expect(find.byTooltip('作品入库'), findsOneWidget);
      expect(
        tester
            .widget<WorkLibraryActions>(find.byType(WorkLibraryActions))
            .work
            .id,
        'book',
      );
      expect(find.text('Duplicate'), findsNothing);
      // PERF-06: detail prefetches the resume chapter (two) once after progress loads.
      expect(registry.reads, ['book', 'two']);
      final sort = find.byKey(const ValueKey('manga-sort'));
      await tester.ensureVisible(sort);
      await tester.pumpAndSettle();
      await tester.tap(sort);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Second chapter')).dy,
        lessThan(tester.getTopLeft(find.text('First chapter')).dy),
      );
      final start = find.byKey(const ValueKey('manga-read'));
      await tester.ensureVisible(start);
      await tester.pumpAndSettle();
      await tester.tap(start);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // Tapping Read reuses the prefetched chapter with zero duplicate getWork.
      expect(registry.reads, ['book', 'two']);
      expect(find.byType(SourceMediaViewer), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('manga-detail')), findsOneWidget);
    },
  );
  testWidgets('incognito mode skips chapter prefetch on manga detail', (
    tester,
  ) async {
    await registry.store.preferences.setString(
      'wowgallery_preferences_local_v1',
      jsonEncode({'incognitoMode': true}),
    );
    addTearDown(
      () =>
          registry.store.preferences.remove('wowgallery_preferences_local_v1'),
    );
    await tester.pumpWidget(app(registry, SourceWorkDetail(registry.work.ref)));
    await tester.pumpAndSettle();
    expect(registry.reads, ['book']);
  });
  testWidgets('a stale chapter reference never opens the reader', (
    tester,
  ) async {
    registry.wrongId = true;
    await tester.pumpWidget(app(registry, SourceWorkDetail(registry.work.ref)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('manga-read')));
    await tester.pumpAndSettle();
    // Prefetch discards the mismatched chapter response, so explicit tap re-checks and refuses.
    expect(registry.reads, ['book', 'one', 'one']);
    expect(find.byType(SourceMediaViewer), findsNothing);
  });
  for (final type in ['manga', 'illustration']) {
    testWidgets('single work $type at 360 dp and double text', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      registry.customWork = SourceWork.fromJson('sample.one', {
        'id': 'book',
        'type': type,
        'title': 'Long title for a small window',
        'assets': [
          {'id': 'a'},
          {'id': 'b'},
        ],
      });
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref), scale: 2),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('manga-read')),
        type == 'manga' ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(GalleryDetailLayout),
        type == 'manga' ? findsNothing : findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  test('SourceComments and galleryDate support JMComic-style declarations', () {
    final minimalDesc = SourceDescription.fromJson({
      'operations': ['browse', 'getWork', 'comments'],
      'commentFeed': {'readOnly': true},
    });
    final comments = SourceComments(minimalDesc, '127');
    expect(comments.read, 'comments');
    expect(comments.readOnly, isTrue);

    final comicActionDesc = SourceDescription.fromJson({
      'operations': ['browse', 'getWork', 'comicComments'],
      'actions': [
        {
          'id': 'comicComments',
          'operation': 'comicComments',
          'page': true,
          'readOnly': true,
        },
      ],
    });
    final actionComments = SourceComments(comicActionDesc, '127');
    expect(actionComments.read, 'comicComments');
    expect(actionComments.readOnly, isTrue);

    expect(galleryDate(' 2026-12-30 14:20 '), '2026/12/30 14:20');
    expect(galleryDate('3 天前'), '3 天前');
    expect(galleryDate('  '), '');
    expect(galleryDate(null), '');
  });

  testWidgets(
    'manga detail mounts read-only inline comments tab without body action and resolves commentsCount',
    (tester) async {
      registry.customDescriptionJson = {
        'operations': ['browse', 'getWork', 'resolveMedia', 'comments'],
        'commentFeed': {'readOnly': true},
      };
      registry.customCommentsResponse = {
        'comments': [
          {
            'id': 'comment_11',
            'text': 'Nice linework',
            'postedAt': '3 天前',
            'author': {'id': 'r2', 'name': 'ReaderTwo'},
          },
        ],
      };
      registry.customWork = SourceWork.fromJson('sample.one', {
        'id': 'book',
        'type': 'manga',
        'title': 'JM Sample',
        'commentsCount': 7,
        'assets': [
          {'id': 'cover'},
        ],
        'extensions': {
          'chapters': [
            {'id': 'one', 'title': 'Chapter 1'},
          ],
        },
      });
      await tester.pumpWidget(
        app(registry, SourceWorkDetail(registry.work.ref)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('manga-section-tabs')), findsOneWidget);
      expect(find.textContaining('7'), findsWidgets);

      await tester.tap(find.textContaining('7').first);
      await tester.pumpAndSettle();
      expect(find.text('Nice linework'), findsOneWidget);
      expect(find.textContaining('3 天前'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
