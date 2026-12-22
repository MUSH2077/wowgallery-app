import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/plugins/source_store.dart';

class _UnrelatedHistoryDatabase extends HostDatabase {
  _UnrelatedHistoryDatabase() : super(NativeDatabase.memory());
  bool rejectSelectedHistory = false;

  @override
  dynamic read(String scope) {
    if (scope == 'history:search:two' ||
        rejectSelectedHistory && scope == 'history:search:one') {
      throw StateError('Unrelated search history is unavailable');
    }
    return super.read(scope);
  }
}

void main() {
  late SourceStore store;
  late GalleryState gallery;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      SourceStore.instancesKey: jsonEncode([
        const SourceInstance(
          id: 'one',
          pluginId: 'sample',
          name: 'One',
          config: {'detailQuality': 'original', 'previewQuality': 'large'},
          navigation: {
            'gridDensity': 'comfortable',
            'gallery': {'showTitle': false, 'fullscreenQuality': 'original'},
          },
        ).toJson(),
        const SourceInstance(
          id: 'two',
          pluginId: 'sample',
          name: 'Two',
        ).toJson(),
      ]),
    });
    final database = _UnrelatedHistoryDatabase();
    addTearDown(database.close);
    store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    )..database = database;
    gallery = GalleryState(store);
  });

  test(
    'display reads only the selected source and retains legacy settings',
    () {
      final values = gallery.display('one');
      expect(values['detailQuality'], 'original');
      expect(values['previewQuality'], 'large');
      expect(values['densityPortrait'], 'comfortable');
      expect(values['showTitle'], false);
      expect(values['fullscreenQuality'], 'original');
    },
  );

  test('display settings remain usable without selected search history', () {
    (store.database! as _UnrelatedHistoryDatabase).rejectSelectedHistory = true;
    expect(gallery.displayOverrides('one')['showTitle'], false);
    expect(gallery.display('one')['detailQuality'], 'original');
    // Full instance readers still request the current database overlay.
    expect(() => store.find('one'), throwsStateError);
  });

  test('display overrides do not depend on another source history', () {
    expect(gallery.displayOverrides('one'), containsPair('showTitle', false));
    expect(gallery.displayOverrides('one')['detailQuality'], 'original');
  });

  test(
    'missing source keeps the library fallback without enumerating sources',
    () async {
      await gallery.setHostDisplay('library', 'layout', 'list');
      expect(gallery.display('missing')['layout'], 'list');
      expect(gallery.displayOverrides('missing'), isEmpty);
    },
  );

  test(
    'replacement remains live and caller edits do not change settings',
    () async {
      final detached = gallery.display('one');
      detached['showTitle'] = true;
      expect(gallery.display('one')['showTitle'], false);
      final rows = jsonMaps(
        jsonDecode(store.preferences.getString(SourceStore.instancesKey)!),
      );
      rows.first['navigation'] = {
        'galleryVersion': 2,
        'gallery': {'showTitle': true, 'fullscreenQuality': 'large'},
      };
      await store.preferences.setString(
        SourceStore.instancesKey,
        jsonEncode(rows),
      );
      expect(gallery.display('one')['showTitle'], true);
      expect(gallery.display('one')['fullscreenQuality'], 'large');
      expect(
        gallery.displayOverrides('one').containsKey('detailQuality'),
        false,
      );
    },
  );
}
