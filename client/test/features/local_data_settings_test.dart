import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/library_backup_screen.dart';
import 'package:wowgallery/features/source_host/library_statistics_settings.dart';
import 'package:wowgallery/features/source_host/storage_ledger_settings.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/features/source_host/local_favorites_screen.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'observability_settings_test.dart' show CachedSettingsRegistry, show;

class LocalDataRegistry extends CachedSettingsRegistry {
  LocalDataRegistry(super.store, this.database);
  final HostDatabase database;
  @override
  Future<HostDatabase> get hostDatabase async => database;
}

Future<void> _loaded(WidgetTester tester, {Finder? ready}) async {
  final timer = Stopwatch()..start();
  while ((find.byType(CircularProgressIndicator).evaluate().isNotEmpty ||
          ready != null && ready.evaluate().isEmpty) &&
      timer.elapsed < const Duration(seconds: 10)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(find.byType(CircularProgressIndicator), findsNothing);
  if (ready != null) expect(ready, findsWidgets);
  expect(find.byType(SourceFailure), findsNothing);
  expect(tester.takeException(), isNull);
}

void main() {
  late LocalDataRegistry registry;
  late Directory root;
  setUp(() async {
    HostStrings.locale = const Locale('en');
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('local-settings-');
    final db = HostDatabase(NativeDatabase.memory());
    await db.load();
    await db.writeAll({
      'creators': {'items': [], 'settings': {}},
      'library': {
        'items': [
          for (final id in ['one', 'two'])
            {
              'ref': {'instanceId': 'sample.$id', 'id': 'work'},
              'snapshot': {
                'id': 'work',
                'title': 'Synthetic $id',
                'assets': [
                  {'id': 'a', 'mimeType': 'image/jpeg'},
                ],
              },
              'savedAt': '2026-10-26T00:00:00Z',
              'starred': false,
              'categoryIds': [],
            },
        ],
        'categories': {},
      },
    });
    registry = LocalDataRegistry(
      SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      ),
      db,
    );
    for (final id in ['one', 'two']) {
      await registry.store.save(
        SourceInstance(
          id: 'sample.$id',
          pluginId: 'sample',
          name: 'Source $id',
        ),
      );
    }
    registry.declaration = SourceDescription.fromJson({
      'auth': {'kind': 'none'},
    });
  });
  tearDown(() async {
    await registry.disposeCache();
    await registry.database.close();
    await root.delete(recursive: true);
    HostStrings.locale = const Locale('zh');
  });

  testWidgets(
    'statistics opens the same local work selection without remote reads',
    (tester) async {
      await tester.runAsync(
        () => registry.initializeLibraryFixture(database: registry.database),
      );
      await show(
        tester,
        registry,
        const LibraryStatisticsSettings(),
        settle: false,
      );
      await _loaded(tester);
      await tester.tap(find.text('Works'));
      await tester.pump();
      await _loaded(tester, ready: find.byType(SourceWorkSliver));
      final screen = tester.widget<LocalFavoritesScreen>(
        find.byType(LocalFavoritesScreen),
      );
      expect(screen.initialQuery!.instanceId, isNull);
      expect(
        tester
            .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
            .mixedWorks,
        hasLength(2),
      );
      expect(registry.calls, isEmpty);
      Navigator.of(tester.element(find.byType(LocalFavoritesScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(LibraryStatisticsSettings), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(registry.disposeLibraryFixture);
    },
  );

  testWidgets(
    'statistics and source storage remain reachable at 320dp and 200 percent',
    (tester) async {
      // Only directory lookup is stubbed on the host; all file/SQL measurements
      // remain real. Device runs use the QA application's actual directories.
      if (!Platform.isAndroid) {
        const channel = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (_) async => root.path);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      await show(
        tester,
        registry,
        const LibraryStatisticsSettings(),
        settle: false,
      );
      await _loaded(tester);
      expect(find.byIcon(Icons.refresh), findsNothing);
      expect(find.textContaining(ht('hOpsMeasuredAt')), findsNothing);
      expect(find.byType(RefreshIndicator), findsOneWidget);
      expect(find.text('Works'), findsOneWidget);
      final works = find
          .ancestor(of: find.text('Works'), matching: find.byType(InkWell))
          .first;
      expect(
        find.descendant(of: works, matching: find.text('2')),
        findsOneWidget,
      );
      await show(
        tester,
        registry,
        const StorageLedgerSettings(),
        settle: false,
      );
      await _loaded(tester);
      expect(find.byIcon(Icons.refresh), findsNothing);
      expect(find.textContaining(ht('hOpsMeasuredAt')), findsNothing);
      expect(find.byType(RefreshIndicator), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Storage details'), 300);
      await tester.tap(find.text('Storage details'));
      await tester.pumpAndSettle();
      expect(find.text(ht('hOpsByPlugin')), findsOneWidget);
      await tester.ensureVisible(find.text('sample'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('sample'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Source one'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Source one'));
      await tester.pumpAndSettle();
      final metric = find.text('${ht('hOpsLogical')} · ${ht('hOpsWorks')}');
      await tester.scrollUntilVisible(metric, 200);
      await tester.pumpAndSettle();
      final metricRow = find.ancestor(
        of: metric,
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: metricRow, matching: find.text('1')),
        findsOneWidget,
      );
      final selector = find.byType(DropdownButtonFormField<String>);
      await tester.scrollUntilVisible(selector, -300);
      await tester.ensureVisible(selector);
      await tester.pumpAndSettle();
      await tester.tap(selector);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Source one').last);
      await tester.pumpAndSettle();
      expect(find.text('Source one'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Storage details'), 200);
      await tester.pumpAndSettle();
      if (find.text('Works').evaluate().isEmpty) {
        await tester.tap(find.text('Storage details'));
        await tester.pumpAndSettle();
      }
      await tester.scrollUntilVisible(find.text('Works'), 300);
      final scopedWorks = find
          .ancestor(of: find.text('Works'), matching: find.byType(ListTile))
          .first;
      await tester.ensureVisible(scopedWorks);
      expect(
        find.descendant(of: scopedWorks, matching: find.text('1')),
        findsOneWidget,
      );
      expect(registry.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'source star and category counts open the actual matching works',
    (tester) async {
      await tester.runAsync(() async {
        final library = jsonMap(registry.database.read('library'));
        final items = jsonMaps(library['items']);
        items.first.addAll({
          'starred': true,
          'categoryIds': ['qa-category'],
        });
        await registry.database.write('library', {
          ...library,
          'items': items,
          'categories': {'qa-category': 'Synthetic category'},
        });
        await registry.initializeLibraryFixture(database: registry.database);
      });
      await show(
        tester,
        registry,
        const LibraryStatisticsSettings(),
        settle: false,
      );
      await _loaded(tester);
      Future<void> openSelection(Finder target) async {
        await tester.scrollUntilVisible(target, 300);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pump();
        await _loaded(tester, ready: find.byType(SourceWorkSliver));
        final works = tester
            .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
            .mixedWorks!;
        expect(works.map((w) => w.ref.toJson()), [
          {'instanceId': 'sample.one', 'id': 'work'},
        ]);
        Navigator.of(tester.element(find.byType(LocalFavoritesScreen))).pop();
        await tester.pumpAndSettle();
      }

      await openSelection(find.text(ht('hOpsStars')));
      final source = find.byWidgetPredicate(
        (w) =>
            w is ListTile &&
            w.title is Text &&
            (w.title as Text).data == 'Source one' &&
            w.subtitle is Column,
      );
      await openSelection(source);
      await openSelection(find.widgetWithText(ListTile, 'Synthetic category'));
      expect(registry.calls, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(registry.disposeLibraryFixture);
    },
  );

  testWidgets('canceling a cleanup preview preserves the listed file', (
    tester,
  ) async {
    final file = File('${root.path}/source-123')..writeAsBytesSync([1, 2, 3]);
    final cache = HostCacheManager(root);
    await show(
      tester,
      registry,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () =>
                reviewCacheCleanup(context, cache, {CacheCategory.browsing}),
            child: const Text('Review'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Review'));
    await _loaded(tester, ready: find.byType(AlertDialog));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('1 files · 3 B'), findsOneWidget);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(file.readAsBytesSync(), [1, 2, 3]);
    expect(registry.calls, isEmpty);
  });

  for (final previous in <bool?>[null, false, true]) {
    testWidgets(
      'activity is visible without a switch with legacy value $previous',
      (tester) async {
        const legacyKey = 'wowgallery_personal_statistics';
        if (previous != null) {
          await registry.store.preferences.setBool(legacyKey, previous);
        }
        await show(
          tester,
          registry,
          const PersonalStatisticsSettings(),
          settle: false,
        );
        await _loaded(tester, ready: find.text(ht('hOpsContinue')));
        expect(find.byIcon(Icons.refresh), findsNothing);
        expect(find.textContaining(ht('hOpsMeasuredAt')), findsNothing);
        expect(find.byType(RefreshIndicator), findsOneWidget);
        expect(find.byType(SwitchListTile), findsNothing);
        expect(find.text(ht('hOpsActivityOn')), findsNothing);
        expect(find.text(ht('hOpsHistory')), findsOneWidget);
        expect(registry.store.preferences.getBool(legacyKey), previous);
        expect(registry.calls, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('backup groups local works by plugin without querying sources', (
    tester,
  ) async {
    await show(tester, registry, const LibraryBackupScreen(), settle: false);
    final works = find.byKey(const PageStorageKey('backup-works'));
    await _loaded(tester, ready: works);
    expect(find.byType(SwitchListTile), findsNothing);
    await tester.tap(works);
    await tester.pumpAndSettle();
    final label = registry.packages.bundled['sample']!.manifest.nameFor('en');
    final plugin = find.widgetWithText(ListTile, label);
    expect(tester.widget<ListTile>(plugin).selected, isTrue);
    expect(
      find.descendant(of: plugin, matching: find.text('2')),
      findsOneWidget,
    );
    final export = find.widgetWithText(
      FilledButton,
      ht('hExportLibraryBackup164'),
    );
    expect(tester.widget<FilledButton>(export).onPressed, isNotNull);
    await tester.ensureVisible(plugin);
    await tester.pumpAndSettle();
    await tester.tap(plugin);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(export).onPressed, isNull);
    final restore = find.text(ht('hMergeAndRestoreLibraryBackup239'));
    await tester.scrollUntilVisible(restore, 180);
    expect(restore, findsOneWidget);
    expect(registry.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
