import 'package:wowgallery/core/mood_presets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/plugins/source_store.dart';

class UnavailablePreferences extends InMemorySharedPreferencesStore {
  UnavailablePreferences() : super.empty();
  bool fail = false;
  @override
  Future<bool> setValue(String type, String key, Object value) async =>
      fail ? false : super.setValue(type, key, value);
}

void main() {
  test(
    'legacy global slots merge only once without overwriting an instance',
    () async {
      const old =
          '{"showTitle":"topLeft","showCreator":"topRight","restrictedMask":"bad","unknown":"footer"}';
      SharedPreferences.setMockInitialValues({
        GalleryState.legacySlotsKey: old,
      });
      final prefs = await SharedPreferences.getInstance();
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
        ),
      );
      for (final id in ['one', 'two']) {
        await store.save(SourceInstance(id: id, pluginId: 'fixture', name: id));
      }
      final gallery = GalleryState(store);
      await gallery.setDefaultDisplay('cardSlots', {'showCreator': 'footer'});
      await gallery.setDisplay('one', 'cardSlots', {
        'showTitle': 'bottomRight',
      });
      await gallery.migrateCardSlots();
      expect(gallery.display('one')['cardSlots'], {
        'showTitle': 'bottomRight',
        'showCreator': 'footer',
      });
      expect(gallery.display('two')['cardSlots'], {
        'showTitle': 'topLeft',
        'showCreator': 'footer',
      });
      await gallery.setDefaultDisplay('cardSlots', <String, String>{});
      final next = GalleryState(store);
      await next.migrateCardSlots();
      expect(next.defaultDisplay['cardSlots'], isEmpty);
      expect(prefs.getString(GalleryState.legacySlotsKey), old);
    },
  );

  test('moods commit atomically and preserve mask and other sources', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    await store.save(
      const SourceInstance(id: 'one', pluginId: 'fixture', name: 'One'),
    );
    await store.save(
      const SourceInstance(id: 'two', pluginId: 'fixture', name: 'Two'),
    );
    final gallery = GalleryState(store);
    await gallery.setDefaultDisplay('restrictedMask', true);
    await gallery.changeDefaults(moods[1].values);
    await gallery.changeDisplay('one', moods.last.values);
    expect(moods.last.matches(gallery.display('one')), isTrue);
    expect(moods[1].matches(gallery.display('two')), isTrue);
    await expectLater(
      gallery.changeDisplay('one', {...moods.first.values, 'spacingDp': 100}),
      throwsFormatException,
    );
    final restored = GalleryState(store);
    expect(moods.last.matches(restored.display('one')), isTrue);
    expect(restored.display('one')['restrictedMask'], true);
    expect(restored.displayOverrides('one'), isNot(contains('restrictedMask')));
  });

  test(
    'failed persistence cannot become effective or contaminate the next saved override',
    () async {
      SharedPreferences.setMockInitialValues({});
      final platform = UnavailablePreferences();
      SharedPreferencesStorePlatform.instance = platform;
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final gallery = GalleryState(
        SourceStore(
          prefs,
          SourceSecrets(
            read: (_) async => null,
            write: (_, __) async {},
            delete: (_) async {},
          ),
        ),
      );
      platform.fail = true;
      await expectLater(
        gallery.setDefaultDisplay('layout', 'list'),
        throwsStateError,
      );
      expect(gallery.defaultDisplay['layout'], 'masonry');
      platform.fail = false;
      await gallery.setDefaultDisplay('showTitle', false);
      expect(gallery.defaultDisplay['layout'], 'masonry');
      expect(gallery.defaultDisplay['showTitle'], false);
    },
  );
  test(
    'global changes follow inheritance, saved values survive and resets resume inheritance',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      );
      await store.save(
        const SourceInstance(id: 'new', pluginId: 'fixture', name: 'New'),
      );
      await store.save(
        const SourceInstance(
          id: 'old',
          pluginId: 'fixture',
          name: 'Old',
          config: {'detailQuality': 'original', 'detailLayout': 'vertical'},
          navigation: {
            'gallery': {'layout': 'grid'},
            'gridDensity': 'compact',
          },
        ),
      );
      final gallery = GalleryState(store);
      await gallery.setDefaultDisplay('layout', 'list');
      expect(gallery.display('new')['layout'], 'list');
      expect(gallery.display('old')['layout'], 'grid');
      expect(gallery.display('old')['detailQuality'], 'original');
      expect(gallery.display('old')['fullscreenLayout'], 'vertical');
      await gallery.setDisplay('new', 'showTitle', false);
      expect(jsonMap(store.find('new').navigation['gallery']), {
        'showTitle': false,
      });
      await gallery.setDefaultDisplay('layout', 'image');
      expect(gallery.display('new')['layout'], 'image');
      await gallery.resetDisplay('old', 'layout');
      expect(gallery.display('old')['layout'], 'image');
      await gallery.resetDisplay('old');
      expect(gallery.display('old')['detailQuality'], 'large');
      expect(gallery.display('old')['densityPortrait'], 'balanced');
      await gallery.setHostDisplay('library', 'showTitle', false);
      await gallery.setDefaultDisplay('layout', 'grid');
      expect(gallery.hostDisplay('library')['layout'], 'grid');
      expect(gallery.hostDisplay('library')['showTitle'], false);
      final portable = gallery.exportDisplay();
      final restored = GalleryState(store);
      await restored.importDisplay(portable);
      expect(restored.defaultDisplay['layout'], 'grid');
      expect(restored.hostDisplay('library')['showTitle'], false);
    },
  );
}
