import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/plugins/host_search_store.dart';
import 'package:wowgallery/plugins/saved_search.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

SourceDescription description() => SourceDescription.fromJson({
  'operations': ['search'],
  'search': {
    'targets': [
      {'id': 'works', 'label': '作品'},
    ],
  },
  'browseSpecs': [
    {
      'operation': 'search',
      'filters': [
        {
          'key': 'rating',
          'type': 'select',
          'options': [
            {'value': 'safe', 'label': '安全'},
            {'value': 'all', 'label': '全部'},
          ],
          'default': 'safe',
        },
        {
          'key': 'tags',
          'type': 'multiselect',
          'options': [
            {'value': 'landscape', 'label': '风景'},
          ],
        },
      ],
      'sorts': [
        {'value': 'date', 'reverse': 'date_asc', 'label': '日期'},
      ],
      'defaults': {'sort': 'date'},
    },
  ],
});

void main() {
  test(
    'captures declared conditions only and rejects removed options instead of broadening',
    () {
      final spec = description();
      expect(
        SavedSearchSource.editable(spec, 'works', {
          'rating': 'all',
          'sort': 'date_asc',
          'cursor': 'old',
          'headers': {'Authorization': 'private'},
          'query': 'q',
        }),
        {'rating': 'all', 'tags': [], 'sort': 'date_asc'},
      );
      expect(
        SavedSearchSource(
          instanceId: 'a',
          conditions: {'rating': 'removed'},
        ).supports(spec, 'works'),
        false,
      );
      expect(
        SavedSearchSource(
          instanceId: 'a',
          conditions: {'oldFilter': 'yes'},
        ).supports(spec, 'works'),
        false,
      );
      expect(
        SavedSearchSource(
          instanceId: 'a',
          conditions: {'sort': 'removed'},
        ).supports(spec, 'works'),
        false,
      );
      expect(
        SavedSearchSource(
          instanceId: 'a',
          conditions: {
            'tags': ['removed'],
          },
        ).supports(spec, 'works'),
        false,
      );
      expect(
        SavedSearchSource(
          instanceId: 'a',
          conditions: {'rating': 'all', 'sort': 'date_asc'},
        ).supports(spec, 'works'),
        true,
      );
      expect(
        () => SavedSearchSource(
          instanceId: 'a',
          conditions: {'headers': 'private'},
        ),
        throwsFormatException,
      );
      expect(
        () => SavedSearchSource(
          instanceId: 'a',
          conditions: {
            'filter': {'token': 'private'},
          },
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'named schemes restore independently of ordinary search history',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = HostSearchStore(preferences);
      final scheme = SavedSearch(
        id: 'landscape',
        name: '风景',
        query: 'landscape',
        object: 'works',
        sources: [
          SavedSearchSource(
            instanceId: 'one',
            queryOverride: 'scenery',
            conditions: {'sort': 'date'},
          ),
        ],
      );
      await store.saveScheme(scheme);
      await store.record('other', 'creators');
      await store.delete(null);
      final restored = HostSearchStore(preferences);
      expect(restored.schemes.single.name, '风景');
      expect(restored.schemes.single.sources.single.queryOverride, 'scenery');
      expect(restored.schemes.single.sources.single.conditions, {
        'sort': 'date',
      });
      await restored.saveScheme(scheme.copyWith(name: '山水'));
      expect(restored.schemes.single.name, '山水');
      await restored.saveScheme(scheme.copyWith(id: 'copy', name: '副本'));
      await restored.deleteScheme('landscape');
      expect(HostSearchStore(preferences).schemes.single.id, 'copy');
      expect(restored.query, 'other');
      store.dispose();
      restored.dispose();
    },
  );
}
