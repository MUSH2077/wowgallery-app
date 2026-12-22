import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/plugins/source_store.dart';

class _HistoryReadGuardDatabase extends HostDatabase {
  _HistoryReadGuardDatabase() : super(NativeDatabase.memory());

  bool historyAvailable = false;

  @override
  dynamic read(String scope) {
    if (!historyAvailable && scope.startsWith('history:browse:')) {
      throw StateError('Rule queries must not require browsing history');
    }
    return super.read(scope);
  }
}

void main() {
  late SourceStore store;
  late GalleryState gallery;
  late _HistoryReadGuardDatabase database;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    gallery = GalleryState(store);
    await gallery.block('one', 'work', 'blocked-work');
    await gallery.block('one', 'creator', 'blocked-creator');
    await gallery.block('one', 'comment', 'blocked-comment');
    database = _HistoryReadGuardDatabase();
    store.database = database;
    addTearDown(database.close);
  });

  test('work rules remain usable independently of browsing history', () {
    for (final instance in ['one', 'two']) {
      expect(
        gallery.hidden(SourceWork.fromJson(instance, {'id': 'blocked-work'})),
        instance == 'one',
      );
    }
    expect(gallery.hidden(SourceWork.fromJson('one', {'id': 'other'})), false);
  });

  test('creator rules remain usable independently of browsing history', () {
    expect(gallery.creatorHidden('one', 'blocked-creator'), true);
    expect(gallery.creatorHidden('one', 'other'), false);
    expect(gallery.creatorHidden('two', 'blocked-creator'), false);
  });

  test('comment rules remain usable independently of browsing history', () {
    expect(gallery.commentHidden('one', 'blocked-comment'), true);
    expect(
      gallery.commentHidden('one', 'other', authorId: 'blocked-creator'),
      true,
    );
    expect(gallery.commentHidden('one', 'other'), false);
    expect(gallery.commentHidden('two', 'blocked-comment'), false);
  });

  test(
    'rule edits and detached live history retain their existing behavior',
    () async {
      database.historyAvailable = true;
      await database.write('history:browse:one', [
        {'id': 'first'},
      ]);
      final snapshot = jsonMaps(gallery.local('one')['history']);
      snapshot.single['id'] = 'changed outside storage';
      expect(jsonMaps(gallery.local('one')['history']).single['id'], 'first');
      await database.write('history:browse:one', [
        {'id': 'second'},
      ]);
      expect(jsonMaps(gallery.local('one')['history']).single['id'], 'second');
      await gallery.updateLocal('one', (state) => {...state, 'blocked': []});
      database.historyAvailable = false;
      expect(
        gallery.hidden(SourceWork.fromJson('one', {'id': 'blocked-work'})),
        false,
      );
      expect(gallery.creatorHidden('one', 'blocked-creator'), false);
      expect(gallery.commentHidden('one', 'blocked-comment'), false);
    },
  );
}
