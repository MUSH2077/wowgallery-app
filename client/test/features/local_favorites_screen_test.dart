import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/features/source_host/local_favorites_screen.dart';
import 'package:wowgallery/features/source_host/host_library_actions.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/gallery_viewer.dart';
import '../support/wait_for_observable.dart';
import '../support/widget_library_database.dart';
import 'source_host_test.dart' show fixture, FixtureRegistry;
import 'gallery_post_feed_test.dart' show PostRegistry;
import 'gallery_detail_preview_test.dart' show waitForDecodedImage;

class CoverRegistry extends FixtureRegistry {
  CoverRegistry(super.store);
  @override
  Future<SourcePackage> package(String id) async => SourcePackage(
    PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'fixture',
      'permissions': ['http'],
    }),
    '',
  );
}

void main() {
  for (final (unavailable, useSqlite) in [
    for (final state in ['missing', 'disabled', 'login', 'changed'])
      (state, false),
    ('login', true),
  ]) {
    testWidgets('post feed retains local management with $unavailable source'
        "${useSqlite ? ' after SQLite reopen' : ''}", (tester) async {
      final root = Directory.systemTemp.createTempSync('local-post-');
      addTearDown(() => root.deleteSync(recursive: true));
      final registry = PostRegistry((await fixture()).store);
      final sqlite = useSqlite ? WidgetLibraryDatabase(root) : null;
      await sqlite?.open(tester, registry.store);
      final store = LocalFavoriteStore(root, database: sqlite?.database);
      final source = registry.store.find('sample.one');
      final instance = unavailable == 'missing' ? 'missing' : 'sample.one';
      final work = SourceWork.fromJson(instance, {
        'id': 'saved',
        'title': 'Saved local post',
        'creator': {'id': 'artist', 'name': 'Saved artist'},
        'assets': [
          {'id': 'cover', 'width': 400, 'height': 600},
        ],
      });
      await tester.runAsync(
        () => store.add(
          work,
          SourceInstance.fromJson({...source.toJson(), 'id': instance}),
        ),
      );
      if (unavailable == 'disabled') {
        await registry.store.save(source.copyWith(enabled: false));
      } else if (unavailable == 'login') {
        await registry.invalidateAccount(
          'sample.one',
          authenticationFailure: true,
        );
      }
      await registry.gallery.setHostDisplay('library', 'layout', 'post');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localFavoritesProvider.overrideWith((ref) async => store),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(home: LocalFavoritesScreen()),
        ),
      );
      if (sqlite != null) {
        await tester.runAsync(
          () => waitForObservable(
            tester,
            () => find.text('Saved local post').evaluate().isNotEmpty,
            reason: 'The saved post did not load from SQLite',
          ),
        );
      }
      var readsBeforeInvalidation = 0;
      if (unavailable == 'changed') {
        for (var n = 0; n < 10 && registry.reads.isEmpty; n++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.text('Saved local post'), findsOneWidget);
        readsBeforeInvalidation = registry.reads.length;
        expect(readsBeforeInvalidation, greaterThan(0));
        await registry.invalidateAccount(
          'sample.one',
          authenticationFailure: true,
        );
      }
      await tester.pumpAndSettle();
      expect(find.text('Saved local post'), findsOneWidget);
      expect(find.textContaining('来源不可用，记录已保留'), findsOneWidget);
      expect(registry.reads.length, readsBeforeInvalidation);
      expect(registry.tokens.every((token) => token.isCancelled), isTrue);
      expect(registry.details, isEmpty);
      expect(registry.writes, isEmpty);
      expect(registry.calls, isEmpty);
      await tester.tap(find.text('已入库'));
      await tester.pumpAndSettle();
      expect(find.text('我的图库 · 作品管理'), findsOneWidget);
      await tester.tap(find.text('移至回收站'));
      await tester.runAsync(
        () => waitForObservable(
          tester,
          () {
            final item = store.find(work.ref);
            return item != null &&
                store.isInRecycleBin(item) &&
                find.text('没有符合条件的图库作品').evaluate().isNotEmpty;
          },
          reason:
              'The saved post did not enter the recycle bin and leave the feed',
        ),
      );
      await tester.pumpAndSettle();
      void checkTrash(LocalFavoriteStore library) {
        expect(library.items, hasLength(1));
        final item = library.find(work.ref)!;
        expect(library.isInRecycleBin(item), isTrue);
        expect(item.trashedAt, isNotNull);
      }

      checkTrash(store);
      expect(find.text('Saved local post'), findsNothing);
      if (sqlite != null) {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await tester.runAsync(() async {
          await sqlite.reopen();
          final restored = LocalFavoriteStore(root, database: sqlite.database);
          try {
            await restored.load();
            checkTrash(restored);
          } finally {
            restored.dispose();
          }
        });
      }
      expect(registry.reads.length, readsBeforeInvalidation);
      expect(registry.details, isEmpty);
      expect(registry.writes, isEmpty);
      expect(registry.calls, isEmpty);
    });
  }

  for (final unavailable in ['disabled', 'login', 'changed']) {
    testWidgets('local posts recover after $unavailable access is restored', (
      tester,
    ) async {
      final root = Directory.systemTemp.createTempSync('local-post-recovery-');
      addTearDown(() => root.deleteSync(recursive: true));
      final store = LocalFavoriteStore(root);
      final registry = PostRegistry((await fixture()).store);
      final source = registry.store.find('sample.one');
      final work = SourceWork.fromJson('sample.one', {
        'id': 'saved',
        'title': 'Saved recoverable post',
        'pageCount': 2,
        'assets': [
          {'id': 'cover', 'width': 400, 'height': 600},
        ],
      });
      await tester.runAsync(() => store.add(work, source));
      if (unavailable == 'disabled') {
        await registry.store.save(source.copyWith(enabled: false));
      } else if (unavailable == 'login') {
        await registry.invalidateAccount(
          source.id,
          authenticationFailure: true,
        );
      }
      await registry.gallery.setHostDisplay('library', 'layout', 'post');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localFavoritesProvider.overrideWith((ref) async => store),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(home: LocalFavoritesScreen()),
        ),
      );
      if (unavailable == 'changed') {
        for (var n = 0; n < 10 && registry.reads.isEmpty; n++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(registry.reads, hasLength(1));
        final media = find.byKey(const ValueKey('post-media:0'));
        await tester.ensureVisible(media);
        // A width-fitted image may be taller than the test viewport. Tap its
        // visible top instead of an off-screen geometric center.
        await tester.tapAt(tester.getTopLeft(media) + const Offset(24, 24));
        await tester.pump();
        expect(registry.details, ['sample.one/saved']);
        await registry.invalidateAccount(
          source.id,
          authenticationFailure: true,
        );
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('来源不可用，记录已保留'), findsOneWidget);
      final oldReads = registry.reads.length;
      expect(oldReads, unavailable == 'changed' ? 1 : 0);
      expect(registry.tokens.every((token) => token.isCancelled), isTrue);
      expect(
        registry.cancellations.every((token) => token.isCancelled),
        isTrue,
      );
      if (unavailable == 'disabled') {
        await registry.store.save(source.copyWith(enabled: true));
      } else {
        await registry.invalidateAccount(source.id);
      }
      for (var n = 0; n < 10 && registry.reads.length == oldReads; n++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Saved recoverable post'), findsOneWidget);
      expect(find.textContaining('来源不可用，记录已保留'), findsNothing);
      expect(registry.reads, hasLength(oldReads + 1));
      if (unavailable == 'changed') {
        registry.gates['saved']!.complete({
          ...work.data,
          'title': 'Superseded hydration',
          'assets': [
            ...work.assets,
            {'id': 'stale', 'width': 400, 'height': 600},
          ],
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(SourceMediaViewer), findsNothing);
        expect(find.text('Superseded hydration'), findsNothing);
        expect(registry.reads, hasLength(oldReads + 1));
        expect(registry.reads.any((ref) => ref.id == 'stale'), isFalse);
      } else {
        expect(registry.details, isEmpty);
      }
      expect(registry.writes, isEmpty);
      expect(registry.calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
      expect(registry.tokens.every((token) => token.isCancelled), isTrue);
    });
  }

  testWidgets(
    'missing source records retain local menus without capability requests',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('missing-source-ui-');
      addTearDown(() => root.deleteSync(recursive: true));
      final store = LocalFavoriteStore(root);
      final registry = await fixture();
      final source = SourceInstance.fromJson({
        ...registry.store.find('sample.one').toJson(),
        'id': 'missing',
      });
      final work = SourceWork.fromJson('missing', {
        'id': 'saved',
        'title': '缺失来源记录',
        'assets': [],
      });
      await tester.runAsync(() => store.add(work, source));
      expect(registry.cachedDescription('missing'), isNull);
      for (final layout in ['grid', 'list', 'image']) {
        await registry.gallery.setHostDisplay('library', 'layout', layout);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localFavoritesProvider.overrideWith((ref) async => store),
              sourceRegistryProvider.overrideWith((ref) async => registry),
            ],
            child: const MaterialApp(home: LocalFavoritesScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.longPress(find.byType(SourceWorkCard).first);
        await tester.pumpAndSettle();
        expect(find.byTooltip('已入库 · 管理分类'), findsOneWidget);
        expect(find.byTooltip('移出图库'), findsOneWidget);
        expect(registry.calls, isEmpty);
        Navigator.of(tester.element(find.byTooltip('移出图库'))).pop();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'account changes hide persisted covers while retaining records across restart',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('cover-epoch-');
      addTearDown(() async {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await root.delete(recursive: true);
      });
      final registry = CoverRegistry((await fixture()).store);
      final store = LocalFavoriteStore(root);
      final image = File('${root.path}/source.png')
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGOUSznBwMDAxMDAwMDAAAAO+AFOCTu9iAAAAABJRU5ErkJggg==',
          ),
        );
      final work = SourceWork.fromJson('sample.one', {
        'id': 'saved',
        'title': '保留封面记录',
      });
      await tester.runAsync(
        () => store.add(
          work,
          registry.store.find('sample.one'),
          cachedCover: image,
          coverEpoch: registry.favoriteCoverEpoch('sample.one'),
          coverKind: 'http',
        ),
      );
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(store.coverFile(store.items.single)!),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localFavoritesProvider.overrideWith((ref) async => store),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(home: LocalFavoritesScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(await waitForDecodedImage(tester), isNull);
      expect(find.byType(Image), findsOneWidget);
      await registry.invalidateAccount('sample.one');
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(find.text('保留封面记录'), findsOneWidget);
      final restored = LocalFavoriteStore(root);
      await tester.runAsync(restored.load);
      final restarted = CoverRegistry(registry.store);
      expect(await restarted.canUseFavoriteCover(restored.items.single), false);
      expect(restored.items.length, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final layout in ['masonry', 'grid', 'list', 'image']) {
    testWidgets(
      '$layout cards expose local collection without entering detail',
      (tester) async {
        final root = Directory.systemTemp.createTempSync('wow-card-local-');
        addTearDown(() => root.deleteSync(recursive: true));
        final store = LocalFavoriteStore(root);
        final registry = await fixture();
        await registry.gallery.setDisplay('sample.one', 'layout', layout);
        final work = SourceWork.fromJson('sample.one', {
          'id': 'saved',
          'title': '卡片',
          'assets': [],
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localFavoritesProvider.overrideWith((ref) async => store),
              sourceRegistryProvider.overrideWith((ref) async => registry),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 350,
                  child: SourceWorkCard(registry, work),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('作品菜单'), findsNothing);
        expect(find.byIcon(Icons.more_horiz), findsNothing);
        await tester.longPress(find.byType(SourceWorkCard));
        await tester.pumpAndSettle();
        final readsBeforeImport = List<String>.of(registry.calls);
        expect(
          readsBeforeImport.every((operation) => operation == 'describe'),
          isTrue,
        );
        await tester.tap(find.text('作品入库'));
        // Finish the action sheet dismissal while the local save is pending.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        for (var i = 0; i < 20 && store.items.isEmpty; i++) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }
        await tester.pumpAndSettle();
        expect(store.items.single.ref.id, 'saved');
        expect(registry.calls, readsBeforeImport);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'local favorite does not call remote actions; classification and disabled sources remain accessible',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('wow-local-ui-');
      addTearDown(() => root.deleteSync(recursive: true));
      final store = LocalFavoriteStore(root);
      final registry = await fixture();
      final work = SourceWork.fromJson('sample.one', {
        'id': 'one',
        'title': '保留内容',
        'assets': [],
      });
      final source = registry.store.find('sample.one');
      await registry.store.save(
        source.copyWith(
          config: {
            ...source.config,
            'downloadAfterBookmark': true,
            'followAfterBookmark': true,
          },
        ),
      );
      Widget wrap(Widget child) => ProviderScope(
        overrides: [
          localFavoritesProvider.overrideWith((ref) async => store),
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: MaterialApp(home: Scaffold(body: child)),
      );
      await tester.pumpWidget(wrap(WorkLibraryActions(registry, work)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('作品入库'));
      for (var i = 0; i < 20 && store.items.isEmpty; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pumpAndSettle();
      expect(store.items.length, 1);
      expect(registry.calls, isEmpty);
      await tester.tap(find.text('已入库'));
      await tester.pumpAndSettle();
      expect(find.text('我的图库 · 作品管理'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await registry.store.save(source.copyWith(enabled: false));
      await tester.pumpWidget(wrap(const LocalFavoritesScreen()));
      await tester.pumpAndSettle();
      expect(find.text('保留内容'), findsOneWidget);
      expect(find.textContaining('来源不可用，记录已保留'), findsOneWidget);
      expect(find.byType(NavigationDestination), findsNWidgets(5));
      await tester.enterText(find.byType(TextField), '无结果');
      await tester.pumpAndSettle();
      expect(find.text('没有符合条件的图库作品'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(source.name).last);
      await tester.pumpAndSettle();
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      await tester.runAsync(() => store.remove(work.ref));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      expect(find.text('全部来源'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(registry.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
