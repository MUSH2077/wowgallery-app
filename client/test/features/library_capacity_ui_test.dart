import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/local_favorites_screen.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

import '../../benchmark/library_capacity.dart';
import 'source_host_test.dart' show FixtureRegistry, fixture;

class ObservedLibraryStore extends LocalFavoriteStore {
  ObservedLibraryStore(super.directory);
  int snapshots = 0;
  @override
  List<LocalFavorite> get items {
    snapshots++;
    return super.items;
  }
}

class ObservedSourceStore extends SourceStore {
  ObservedSourceStore(SourceStore original)
    : super(original.preferences, original.secrets);

  int snapshots = 0;

  @override
  List<SourceInstance> get instances {
    snapshots++;
    return super.instances;
  }
}

// Snapshot budgeting is independent of thumbnail transport. Keep an installed
// content package while making every thumbnail an explicit offline fixture miss.
class OfflineCapacityRegistry extends FixtureRegistry {
  OfflineCapacityRegistry(super.store);
  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) async => throw const FileSystemException('Synthetic offline thumbnail');
}

void main() {
  testWidgets(
    '1K library display reads source snapshots in bounded batches and refreshes availability',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'library-ui-sources-',
      );
      final store = ObservedLibraryStore(directory);
      final base = await fixture();
      final sources = ObservedSourceStore(base.store);
      final registry = OfflineCapacityRegistry(sources);
      addTearDown(() async {
        store.dispose();
        await registry.disposeCache();
        registry.bridge.http.close(force: true);
        await base.disposeCache();
        base.bridge.http.close(force: true);
        sources.dispose();
        base.store.dispose();
        await directory.delete(recursive: true);
      });
      await tester.runAsync(() async {
        await store.file.writeAsString(
          jsonEncode(capacityFixture(1000)['library']),
        );
        await store.load();
        for (final id in ['capacity.one', 'capacity.two']) {
          await sources.save(
            SourceInstance(id: id, pluginId: 'sample', name: id),
          );
        }
      });
      sources.snapshots = 0;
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
      List<SourceWork> displayed() => tester
          .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
          .mixedWorks!;
      expect(displayed(), hasLength(60));
      expect(
        tester.widget<Text>(find.byKey(const Key('library-group-count'))).data,
        '1,000',
      );
      expect(
        displayed().every((work) => work.data['sourceUnavailable'] == false),
        true,
      );
      // Display preparation must not decode every source once per work.
      expect(sources.snapshots, lessThan(100));

      final original = sources.find('capacity.one');
      await sources.save(original.copyWith(enabled: false));
      registry.gallery.invalidate('capacity.one');
      await tester.pumpAndSettle();
      expect(
        displayed().every(
          (work) =>
              work.data['sourceUnavailable'] ==
              (work.instanceId == original.id),
        ),
        true,
      );
      await sources.save(original);
      registry.gallery.invalidate('capacity.one');
      await tester.pumpAndSettle();
      expect(
        displayed().every((work) => work.data['sourceUnavailable'] == false),
        true,
      );
      expect(registry.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    '1K source filtering uses a bounded number of library snapshots',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'library-ui-capacity-',
      );
      final store = ObservedLibraryStore(directory);
      final registry = await fixture();
      addTearDown(() async {
        store.dispose();
        await registry.disposeCache();
        registry.bridge.http.close(force: true);
        await directory.delete(recursive: true);
      });
      await tester.runAsync(() async {
        await store.file.writeAsString(
          jsonEncode(capacityFixture(1000)['library']),
        );
        await store.load();
      });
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
      expect(
        tester
            .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
            .mixedWorks,
        hasLength(60),
      );
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部来源'));
      await tester.pumpAndSettle();
      store.snapshots = 0;
      await tester.tap(find.text('Capacity one').last);
      await tester.pumpAndSettle();
      final reads = store.snapshots;
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('library-group-count'))).data,
        '500 / 1,000',
      );
      final works = tester
          .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
          .mixedWorks!;
      expect(works.length, 60);
      expect(works.every((work) => work.instanceId == 'capacity.one'), true);
      expect(registry.calls, isEmpty);
      expect(tester.takeException(), isNull);
      // Snapshot copying must not grow once per work as the library grows.
      expect(reads, lessThan(20));
    },
  );
}
