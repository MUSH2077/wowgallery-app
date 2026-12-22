import 'dart:io';
import 'package:drift/native.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/plugins/source_registry.dart';

/// Shared cards read the local library as well as their source. Give both paths
/// the same isolated SQL boundary before mounting, on host and Android alike.
/// No fallback may open the QA application's shared persistent library.
mixin IsolatedLibraryFixture on SourceRegistry {
  HostDatabase? _fixtureDatabase;
  LocalFavoriteStore? _fixtureFavorites;
  bool _ownsFixtureDatabase = true;
  Future<void>? _initialization;
  Future<void>? _disposal;
  bool get autoInitializeLibraryFixture => false;

  Future<void> initializeLibraryFixture({HostDatabase? database}) {
    if (_disposal != null) throw StateError('Fixture is already disposed');
    if (_initialization != null &&
        database != null &&
        !identical(database, _fixtureDatabase)) {
      throw StateError('Fixture is already bound to a different database');
    }
    return _initialization ??= _initialize(database);
  }

  Future<void> _initialize(HostDatabase? database) async {
    _ownsFixtureDatabase = database == null;
    final db = _fixtureDatabase =
        database ?? HostDatabase(NativeDatabase.memory());
    await db.load();
    store.database = db;
    // With a database, LocalFavoriteStore.load only subscribes to SQL state.
    // This unused directory is never read or written by these fixtures.
    final favorites = _fixtureFavorites = LocalFavoriteStore(
      Directory.systemTemp,
      database: db,
    );
    await favorites.load();
  }

  @override
  Future<HostDatabase> get hostDatabase async => await _readyDatabase();
  Future<HostDatabase> _readyDatabase() async {
    if (_disposal != null) throw StateError('Fixture is already disposed');
    if (_initialization == null && autoInitializeLibraryFixture) {
      await initializeLibraryFixture(database: store.database);
    }
    if (_initialization == null || _disposal != null) {
      throw StateError('Initialize the isolated library before mounting');
    }
    await _initialization;
    return _fixtureDatabase!;
  }

  @override
  Future<LocalFavoriteStore> get localFavorites async {
    await _readyDatabase();
    return _fixtureFavorites!;
  }

  Future<void> disposeLibraryFixture() => _disposal ??= _disposeFixture();
  Future<void> _disposeFixture() async {
    await _initialization;
    await disposeCache();
    await gallery.pendingWrites;
    await store.pendingSaves;
    gallery.dispose();
    final db = _fixtureDatabase;
    if (db == null) return;
    await db.exclusive(() async {});
    _fixtureFavorites?.dispose();
    _fixtureFavorites = null;
    if (_ownsFixtureDatabase) await db.close();
    store.database = null;
    _fixtureDatabase = null;
  }
}
