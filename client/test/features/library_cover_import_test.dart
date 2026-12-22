import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/host_library_actions.dart';
import 'package:wowgallery/features/source_host/local_favorites_screen.dart';
import 'package:wowgallery/features/source_host/library_work_cover.dart';
import 'package:wowgallery/features/source_host/primary_navigation.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import '../plugins/accepted_work_media_test.dart' as accepted;
import 'gallery_detail_preview_test.dart' show waitForDecodedImage;

void main() {
  testWidgets(
    'offscreen library starts no read and revoked in-flight cover cannot return',
    (tester) async {
      final (registry, platform, _) = (await tester.runAsync(
        accepted.fixture,
      ))!;
      final root = Directory.systemTemp.createTempSync('cover-activity-');
      addTearDown(() => root.deleteSync(recursive: true));
      addTearDown(registry.disposeCache);
      final library = (await tester.runAsync(
        () async => LocalFavoriteStore(root),
      ))!;
      final work = (await tester.runAsync(() async {
        await platform.file.writeAsBytes(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGOUSznBwMDAxMDAwMDAAAAO+AFOCTu9iAAAAABJRU5ErkJggg==',
          ),
        );
        final work = await registry.getWork(const WorkRef('one', 'work'));
        await library.add(work, registry.store.find('one'));
        return work;
      }))!;
      final selected = ValueNotifier(false);
      addTearDown(selected.dispose);
      platform.release = Completer<void>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localFavoritesProvider.overrideWith((ref) async => library),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: ValueListenableBuilder<bool>(
              valueListenable: selected,
              builder: (_, active, child) => PrimaryPageScope(
                id: 'library',
                selected: active,
                interactive: active,
                onDescription: null,
                child: child!,
              ),
              child: const LocalFavoritesScreen(),
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      }
      expect(platform.reads, 0);
      selected.value = true;
      for (var i = 0; i < 30 && platform.reads == 0; i++) {
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      }
      expect(platform.reads, 1);
      await tester.runAsync(
        () => registry.invalidateAccount('one', authenticationFailure: true),
      );
      await tester.pumpAndSettle();
      platform.release!.complete();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(library.find(work.ref)!.cover, isNull);
      expect(find.byType(RawImage), findsNothing);
      expect(find.byType(Image), findsNothing);
      expect(platform.reads, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final replacement in ['missing', 'stale']) {
    testWidgets(
      'cover replacement validates $replacement metadata before paint',
      (tester) async {
        final (registry, platform, _) = (await tester.runAsync(
          accepted.fixture,
        ))!;
        final root = Directory.systemTemp.createTempSync('replace-cover-');
        addTearDown(() => root.deleteSync(recursive: true));
        addTearDown(registry.disposeCache);
        final library = (await tester.runAsync(
          () async => LocalFavoriteStore(root),
        ))!;
        final original = (await tester.runAsync(() async {
          await platform.file.writeAsBytes(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGOUSznBwMDAxMDAwMDAAAAO+AFOCTu9iAAAAABJRU5ErkJggg==',
            ),
          );
          final work = await registry.getWork(const WorkRef('one', 'work'));
          await library.add(
            work,
            registry.store.find('one'),
            cachedCover: platform.file,
            coverKind: 'document',
            coverEpoch: 0,
          );
          return library.find(work.ref)!;
        }))!;
        Widget app(LocalFavorite item) => MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 200,
              child: LibraryWorkCover(
                registry: registry,
                store: library,
                item: item,
                fit: BoxFit.cover,
              ),
            ),
          ),
        );
        await tester.pumpWidget(app(original));
        expect(await waitForDecodedImage(tester), isNull);
        expect(find.byType(Image), findsOneWidget);
        expect(
          (tester.widget<Image>(find.byType(Image)).image as ResizeImage).width,
          600,
        );
        final next = LocalFavorite.fromJson({
          ...original.toJson(),
          if (replacement == 'missing') 'cover': null,
          if (replacement == 'stale') 'coverEpoch': -1,
        });
        await tester.pumpWidget(app(next));
        expect(tester.takeException(), isNull);
        expect(
          find.byType(Image),
          findsNothing,
          reason: 'Replacement cover must be authorized before display',
        );
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
        });
      },
    );
  }

  testWidgets('visible legacy library cover recovers through current source', (
    tester,
  ) async {
    final (registry, platform, _) = (await tester.runAsync(accepted.fixture))!;
    final root = Directory.systemTemp.createTempSync('missing-cover-');
    addTearDown(() => root.deleteSync(recursive: true));
    addTearDown(registry.disposeCache);
    final library = (await tester.runAsync(
      () async => LocalFavoriteStore(root),
    ))!;
    final work = (await tester.runAsync(() async {
      await platform.file.writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGOUSznBwMDAxMDAwMDAAAAO+AFOCTu9iAAAAABJRU5ErkJggg==',
        ),
      );
      final work = await registry.getWork(const WorkRef('one', 'work'));
      await library.add(
        work,
        registry.store.find('one'),
        cachedCover: platform.file,
        coverKind: 'document',
        coverEpoch: registry.favoriteCoverEpoch('one'),
        starred: false,
      );
      await library.coverFile(library.find(work.ref)!)!.delete();
      await registry.invalidateAccount('one');
      return work;
    }))!;
    final before = library.find(work.ref)!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localFavoritesProvider.overrideWith((ref) async => library),
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: const MaterialApp(home: LocalFavoritesScreen()),
      ),
    );
    for (var turn = 0; turn < 30 && platform.reads == 0; turn++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    expect(
      platform.reads,
      1,
      reason: 'A visible missing cover must be resolved',
    );
    expect(
      await waitForDecodedImage(
        tester,
        until: () {
          final saved = library.find(work.ref)!;
          return saved.coverEpoch == registry.favoriteCoverEpoch('one') &&
              library.coverFile(saved)!.existsSync();
        },
      ),
      isNull,
    );
    final repaired = library.find(work.ref)!;
    expect(repaired.coverEpoch, registry.favoriteCoverEpoch('one'));
    expect(library.coverFile(repaired)!.existsSync(), true);
    expect(repaired.title, before.title);
    expect(repaired.savedAt, before.savedAt);
    expect(repaired.starred, before.starred);
    expect(repaired.categoryIds, before.categoryIds);
    expect(platform.reads, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
  });

  for (final quality in ['medium', 'large', 'original']) {
    testWidgets('import retains loaded $quality image as library cover', (
      tester,
    ) async {
      final (registry, platform, _) = (await tester.runAsync(
        accepted.fixture,
      ))!;
      final root = Directory.systemTemp.createTempSync('import-cover-');
      addTearDown(() => root.deleteSync(recursive: true));
      addTearDown(registry.disposeCache);
      final library = (await tester.runAsync(
        () async => LocalFavoriteStore(root),
      ))!;
      final work = (await tester.runAsync(() async {
        await platform.file.writeAsBytes(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGOUSznBwMDAxMDAwMDAAAAO+AFOCTu9iAAAAABJRU5ErkJggg==',
          ),
        );
        final work = await registry.getWork(const WorkRef('one', 'work'));
        await registry.mediaForWork(
          work,
          AssetRef(work.ref, 'asset', quality: quality),
        );
        await importLibraryWork(registry, work, library: library);
        return work;
      }))!;
      final saved = library.find(work.ref)!;
      final cover = library.coverFile(saved);
      expect(
        cover,
        isNotNull,
        reason: 'The visible detail image must be retained',
      );
      expect(
        platform.reads,
        1,
        reason: 'Import reuses bytes without another read',
      );
      expect(registry.calls, ['getWork']);
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await tester.runAsync(
        () => precacheImage(
          FileImage(cover!),
          tester.element(find.byType(Scaffold)),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localFavoritesProvider.overrideWith((ref) async => library),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(home: LocalFavoritesScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(await waitForDecodedImage(tester), isNull);
      expect(find.byType(Image), findsOneWidget);
      expect(platform.reads, 1, reason: 'Saved covers do not read the source');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => FileImage(cover!).evict());
    });
  }
}
