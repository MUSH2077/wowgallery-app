import 'dart:async';
import 'package:drift/native.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/plugins/source_store.dart';

class FailingStore extends InMemorySharedPreferencesStore {
  FailingStore() : super.empty();
  bool reject = true, throwWrite = false, failReload = false;
  Completer<void>? gate;
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    await gate?.future;
    if (throwWrite) throw StateError('synthetic write error');
    return reject ? false : super.setValue(type, key, value);
  }

  @override
  Future<Map<String, Object>> getAll() async {
    if (failReload) throw StateError('synthetic reload error');
    return super.getAll();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FailingStore backend;
  late SharedPreferences preferences;
  late SourceStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = backend = FailingStore();
    preferences = await SharedPreferences.getInstance();
    store = SourceStore(
      preferences,
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    addTearDown(store.dispose);
  });
  for (final throwing in [false, true]) {
    test(
      'rejected source and gallery writes recover (throw=$throwing)',
      () async {
        backend.throwWrite = throwing;
        final gallery = GalleryState(store);
        addTearDown(gallery.dispose);
        await expectLater(
          gallery.updateLocal('one', (s) => {...s, 'recordHistory': false}),
          throwsStateError,
        );
        expect(gallery.local('one')['recordHistory'], isNull);
        await expectLater(
          store.save(
            const SourceInstance(id: 'one', pluginId: 'fixture', name: 'One'),
          ),
          throwsStateError,
        );
        expect(store.findOrNull('one'), isNull);
        backend
          ..reject = false
          ..throwWrite = false;
        await store.save(
          const SourceInstance(id: 'one', pluginId: 'fixture', name: 'Retry'),
        );
        expect(store.find('one').name, 'Retry');
      },
    );
  }
  testWidgets('idle save queues work across the native test event loop', (
    tester,
  ) async {
    backend.reject = false;
    await tester.runAsync(
      () => store.save(
        const SourceInstance(id: 'one', pluginId: 'fixture', name: 'Real loop'),
      ),
    );
    await store.save(
      const SourceInstance(id: 'two', pluginId: 'fixture', name: 'Widget loop'),
    );
    expect(store.instances, hasLength(2));
  });
  test(
    'recovery failure keeps confirmed reads and the original cause',
    () async {
      backend.failReload = true;
      await expectLater(
        commitLocalPreference(preferences, 'value', 'unsaved'),
        throwsA(
          isA<PreferenceCommitFailure>().having(
            (e) => e.recoveryError,
            'recovery',
            isNotNull,
          ),
        ),
      );
      expect(readLocalPreference<String>(preferences, 'value'), isNull);
      backend
        ..failReload = false
        ..reject = false;
      await commitLocalPreference(preferences, 'value', 'saved');
      expect(readLocalPreference<String>(preferences, 'value'), 'saved');
    },
  );
  test('concurrent source documents retain both instances', () async {
    backend
      ..reject = false
      ..gate = Completer<void>();
    final one = store.save(
      const SourceInstance(id: 'one', pluginId: 'fixture', name: 'One'),
    );
    final two = store.save(
      const SourceInstance(id: 'two', pluginId: 'fixture', name: 'Two'),
    );
    await Future<void>.value();
    expect(
      store.instances,
      isEmpty,
      reason: 'Unconfirmed documents must not become visible',
    );
    backend.gate!.complete();
    await Future.wait([one, two]);
    expect(store.instances.map((s) => s.id), ['one', 'two']);
    await preferences.reload();
    expect(store.instances, hasLength(2));
  });
  test(
    'SQL navigation history stays committed and reports a partial save',
    () async {
      backend.reject = false;
      await store.save(
        const SourceInstance(id: 'one', pluginId: 'fixture', name: 'Original'),
      );
      final db = HostDatabase(NativeDatabase.memory());
      await db.load();
      store.database = db;
      final gallery = GalleryState(store);
      addTearDown(() async {
        await gallery.pendingWrites;
        gallery.dispose();
        await db.close();
      });
      var notifications = 0;
      gallery.addListener(() => notifications++);
      backend.reject = true;
      await expectLater(
        gallery.updateNavigation(
          'one',
          (value) => {
            ...value,
            'searchHistory': ['synthetic'],
          },
        ),
        throwsA(isA<PartialLocalSaveFailure>()),
      );
      expect(db.read('history:search:one'), ['synthetic']);
      expect(store.find('one').name, 'Original');
      expect(notifications, 1);
    },
  );
}
