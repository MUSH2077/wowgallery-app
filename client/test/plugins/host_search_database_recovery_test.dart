import 'dart:io';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/host_search_store.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

class _FailingAttachment extends HostSearchStore {
  _FailingAttachment(super.preferences, {super.databaseReady});
  bool failNext = true;
  @override
  void attach(HostDatabase database) {
    super.attach(database);
    if (failNext) {
      failNext = false;
      throw StateError('Synthetic attachment failure');
    }
  }
}

class _IsolatedPaths extends PathProviderPlatform {
  _IsolatedPaths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

class _RetryRegistry extends SourceRegistry {
  _RetryRegistry(super.store, super.packages, super.bridge, super.platform);
  late final HostSearchStore _search = _FailingAttachment(
    store.preferences,
    databaseReady: () => hostDatabase,
  );
  @override
  HostSearchStore get searchSettings => _search;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['fresh', 'migrated', 'retry']) {
    final migrated = mode != 'fresh';
    test(
      'corrupt search preferences preserve a readable library ($mode)',
      () async {
        final root = await Directory.systemTemp.createTemp('search-recovery-');
        addTearDown(() => root.delete(recursive: true));
        final previousPaths = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _IsolatedPaths(root.path);
        addTearDown(() => PathProviderPlatform.instance = previousPaths);
        SharedPreferences.setMockInitialValues({
          HostSearchStore.key: '{',
          'unrelated': 'kept',
        });
        final preferences = await SharedPreferences.getInstance();
        final store = SourceStore(
          preferences,
          SourceSecrets(
            read: (_) async => null,
            write: (_, _) async => fail('Must not write credentials'),
            delete: (_) async => fail('Must not delete credentials'),
          ),
        );
        if (migrated) {
          final file = File('${root.path}/host-library/gallery.sqlite');
          await file.parent.create(recursive: true);
          final existing = HostDatabase.open(file);
          await existing.load();
          await existing.writeAll({
            'migration': {'version': 1},
            'fixture': 'retained library',
          });
          await existing.close();
        }
        final platform = PlatformSourceBridge(store);
        final SourceRegistry Function(
          SourceStore,
          PluginPackages,
          SourceHostBridge,
          PlatformSourceBridge,
        )
        create = mode == 'retry' ? _RetryRegistry.new : SourceRegistry.new;
        final registry = create(
          store,
          PluginPackages(
            root,
            preferences,
            validate: (_) async {},
            bundled: {},
          ),
          SourceHostBridge(store, platformCall: platform.call),
          platform,
        );
        if (mode == 'retry') {
          await expectLater(registry.hostDatabase, throwsStateError);
          expect(store.database, isNull);
          expect(registry.searchSettings.history, isEmpty);
        }
        final db = await registry.hostDatabase;
        addTearDown(db.close);
        addTearDown(registry.searchSettings.dispose);
        expect(identical(store.database, db), isTrue);
        expect(registry.searchSettings.history, isEmpty);
        expect(registry.searchSettings.recoveredPreferences, isTrue);
        if (migrated) expect(db.read('fixture'), 'retained library');
        expect(db.read('migration'), isNotNull);
        expect(preferences.getString(HostSearchStore.key), '{');
        expect(preferences.getString('unrelated'), 'kept');
        await registry.searchSettings.record('new search', 'works');
        expect(db.read('history:search:host'), ['new search']);
      },
    );
  }
}
