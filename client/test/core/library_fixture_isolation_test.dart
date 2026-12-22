import 'package:flutter_test/flutter_test.dart';
import 'dart:async';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'local_save_failure_test.dart' show FailingStore;
import '../features/source_host_test.dart' show fixture, FixtureRegistry;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late bool deviceMode;
  setUp(() {
    deviceMode = FixtureRegistry.isolateDeviceLibrary;
    FixtureRegistry.isolateDeviceLibrary = false;
  });
  tearDown(() {
    FixtureRegistry.isolateDeviceLibrary = deviceMode;
  });
  test(
    'fixture disposal drains a gated gallery save before closing SQL',
    () async {
      final registry = await fixture();
      await registry.initializeLibraryFixture();
      final backend = FailingStore()
        ..reject = false
        ..gate = Completer<void>();
      SharedPreferencesStorePlatform.instance = backend;
      final write = registry.gallery.updateLocal(
        'sample.one',
        (s) => {...s, 'recordHistory': false},
      );
      await Future<void>.value();
      var closed = false;
      final close = registry.disposeLibraryFixture().then((_) => closed = true);
      await Future<void>.value();
      expect(closed, false);
      backend.gate!.complete();
      await write;
      await close;
      expect(closed, true);
      expect(registry.store.database, isNull);
    },
  );
  test(
    'uninitialized fixture refuses persistent database and favorites',
    () async {
      final registry = await fixture();
      addTearDown(registry.disposeCache);
      await expectLater(registry.hostDatabase, throwsStateError);
      await expectLater(registry.localFavorites, throwsStateError);
      expect(registry.store.database, isNull);
    },
  );
  test(
    'fixture readers share one owned database and repeat independently',
    () async {
      final first = await fixture();
      await first.initializeLibraryFixture();
      final db = await first.hostDatabase;
      expect(first.store.database, same(db));
      await db.write('history:browse:sample.one', [
        {'id': 'synthetic'},
      ]);
      expect(first.gallery.local('sample.one')['history'], hasLength(1));
      await first.localFavorites;
      expect(first.store.database, same(db));
      await first.disposeLibraryFixture();
      await first.disposeLibraryFixture();
      expect(() => first.initializeLibraryFixture(), throwsStateError);
      FixtureRegistry.isolateDeviceLibrary = true;
      await expectLater(first.hostDatabase, throwsStateError);
      FixtureRegistry.isolateDeviceLibrary = false;
      final second = await fixture();
      await second.initializeLibraryFixture();
      addTearDown(second.disposeLibraryFixture);
      expect(second.gallery.local('sample.one')['history'], isEmpty);
    },
  );
}
