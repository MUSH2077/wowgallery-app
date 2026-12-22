import 'dart:io';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  test(
    'schema 1 upgrades in place and automatic marks outlive retained history',
    () async {
      SharedPreferences.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp('seen-migration-');
      final file = File('${root.path}/db');
      var db = HostDatabase.open(file);
      await db.load();
      await db.write('history:browse:one', [
        {'id': 'legacy'},
      ]);
      // Reproduce schema 1 while retaining its tables and stored data.
      await db.customStatement('DROP TABLE mixed_feed_pages');
      await db.customStatement('DROP TABLE host_seen');
      await db.customStatement('PRAGMA user_version = 1');
      await db.close();
      db = HostDatabase.open(file);
      await db.load();
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      )..database = db;
      final gallery = GalleryState(store);
      expect(
        (await gallery.seen.states([
          const WorkRef('one', 'legacy'),
        ])).values.single,
        true,
      );
      await gallery.record(SourceWork.fromJson('one', {'id': 'old'}));
      await gallery.updateLocal(
        'one',
        (s) => {
          ...s,
          'history': [
            for (var n = 0; n < 999; n++) {'id': '$n'},
            {'id': 'old'},
          ],
        },
      );
      await gallery.record(SourceWork.fromJson('one', {'id': 'new'}));
      expect(jsonMaps(gallery.local('one')['history']), hasLength(1000));
      expect(
        jsonMaps(gallery.local('one')['history']).any((r) => r['id'] == 'old'),
        false,
      );
      expect(
        (await gallery.seen.states([
          const WorkRef('one', 'old'),
        ])).values.single,
        true,
      );
      await db.close();
      await root.delete(recursive: true);
    },
  );
  Future<GalleryState> memory() async {
    SharedPreferences.setMockInitialValues({});
    final store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    return GalleryState(store);
  }

  test(
    'detail recording respects opt out; clearing history clears scoped marks',
    () async {
      final gallery = await memory();
      const first = WorkRef('one', 'first'),
          manual = WorkRef('one', 'manual'),
          other = WorkRef('two', 'first');
      await gallery.record(SourceWork.fromJson('one', {'id': 'first'}));
      await gallery.seen.mark(manual, true);
      await gallery.seen.mark(other, true);
      await gallery.updateLocal('one', (s) => {...s, 'recordHistory': false});
      await gallery.record(SourceWork.fromJson('one', {'id': 'private'}));
      expect(
        (await gallery.seen.states([
          const WorkRef('one', 'private'),
        ])).values.single,
        false,
      );
      await gallery.clearHistory('one');
      final states = await gallery.seen.states([first, manual, other]);
      expect(states[gallery.seen.key(first)], false);
      expect(states[gallery.seen.key(manual)], false);
      expect(states[gallery.seen.key(other)], true);
    },
  );
  test(
    'late queued detail cannot record history or seen after context changes',
    () async {
      final initial = await memory();
      final ready = Completer<HostDatabase>();
      final gallery = GalleryState(
        initial.store,
        databaseReady: () => ready.future,
      );
      var current = true;
      final recorded = gallery.record(
        SourceWork.fromJson('one', {'id': 'late'}),
        current: () => current,
      );
      current = false;
      final root = await Directory.systemTemp.createTemp('seen-late-');
      final db = HostDatabase.open(File('${root.path}/db'));
      initial.store.database = db;
      await db.load();
      ready.complete(db);
      await recorded;
      expect(jsonMaps(gallery.local('one')['history']), isEmpty);
      expect(
        (await gallery.seen.states([
          const WorkRef('one', 'late'),
        ])).values.single,
        false,
      );
      await db.close();
      await root.delete(recursive: true);
    },
  );
  test(
    'seen marks survive restart, stay scoped, and undo overrides old history',
    () async {
      SharedPreferences.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp('seen-test-');
      final file = File('${root.path}/library.sqlite');
      var database = HostDatabase.open(file);
      await database.load();
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      )..database = database;
      var gallery = GalleryState(store);
      const ref = WorkRef('one', '7'), other = WorkRef('two', '7');
      await gallery.updateLocal(
        'one',
        (s) => {
          ...s,
          'history': [
            {'id': '7'},
          ],
        },
      );
      expect((await gallery.seen.states([ref]))[gallery.seen.key(ref)], true);
      await gallery.seen.mark(ref, false);
      await gallery.seen.mark(other, true);
      await database.close();
      database = HostDatabase.open(file);
      store.database = database;
      await database.load();
      gallery = GalleryState(store);
      final state = await gallery.seen.states([
        ref,
        other,
        const WorkRef('one', 'missing'),
      ]);
      expect(state[gallery.seen.key(ref)], false);
      expect(state[gallery.seen.key(other)], true);
      expect(state[gallery.seen.key(const WorkRef('one', 'missing'))], false);
      await database.close();
      await root.delete(recursive: true);
    },
  );
}
