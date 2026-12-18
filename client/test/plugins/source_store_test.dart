import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/source_store.dart';

class HistoryReadDatabase extends HostDatabase {
  HistoryReadDatabase() : super(NativeDatabase.memory());
  final scopes = <String>[];
  @override
  dynamic read(String scope) {
    scopes.add(scope);
    return super.read(scope);
  }
}

void main() {
  test(
    'execution reads follow live bindings without navigation or history',
    () async {
      const instance = SourceInstance(
        id: 'one',
        pluginId: 'sample',
        sourceId: 'custom',
        name: 'First',
        config: {
          'nested': {'value': 'first'},
        },
        navigation: {
          'pages': {
            'home': {'offset': 24},
          },
        },
      );
      SharedPreferences.setMockInitialValues({
        SourceStore.instancesKey: jsonEncode([instance.toJson()]),
      });
      final preferences = await SharedPreferences.getInstance();
      final database = HistoryReadDatabase();
      addTearDown(database.close);
      final store = SourceStore(
        preferences,
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      )..database = database;

      final first = store.executionInstanceOrNull('one')!;
      expect(first.navigation, isEmpty);
      expect(first.sourceId, 'custom');
      (first.config['nested'] as Map)['value'] = 'caller edit';
      expect(store.executionInstanceOrNull('one')!.config, instance.config);
      await preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([
          instance.copyWith(enabled: false, config: {'v': 2}).toJson(),
        ]),
      );
      final updated = store.executionInstanceOrNull('one')!;
      expect(updated.enabled, isFalse);
      expect(updated.config, {'v': 2});
      await preferences.remove(SourceStore.instancesKey);
      expect(store.executionInstanceOrNull('one'), isNull);
      expect(database.scopes, isEmpty);
    },
  );

  test(
    'metadata stays detached and tracks replacement without history reads',
    () async {
      final one = SourceInstance(
        id: 'one',
        pluginId: 'sample',
        name: 'One',
        config: {
          'nested': {'value': 'one'},
        },
        navigation: {
          'pages': {
            'home': {
              'items': List.generate(500, (i) => {'id': '$i'}),
            },
          },
        },
      );
      final two = SourceInstance(
        id: 'two',
        pluginId: 'sample',
        name: 'Two',
        config: {'value': 'two'},
      );
      SharedPreferences.setMockInitialValues({
        SourceStore.instancesKey: jsonEncode([one.toJson(), two.toJson()]),
      });
      final preferences = await SharedPreferences.getInstance();
      final database = HistoryReadDatabase();
      addTearDown(database.close);
      final store = SourceStore(
        preferences,
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      )..database = database;
      final original = store.metadata('one')!;
      expect(original.name, 'One');
      expect(original.pluginId, 'sample');
      final config = jsonDecode(original.configurationJson) as Map;
      (config['nested'] as Map)['value'] = 'caller edit';
      expect(jsonDecode(store.metadata('one')!.configurationJson), {
        'nested': {'value': 'one'},
      });
      expect(jsonDecode(store.metadata('two')!.configurationJson), {
        'value': 'two',
      });
      expect(database.scopes, isEmpty);
      await preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([
          one.copyWith(name: 'Renamed', config: {'value': 'new'}).toJson(),
          two.toJson(),
        ]),
      );
      expect(store.metadata('one')!.name, 'Renamed');
      expect(jsonDecode(store.metadata('one')!.configurationJson), {
        'value': 'new',
      });
      expect(original.name, 'One');
      expect(jsonDecode(original.configurationJson), {
        'nested': {'value': 'one'},
      });
      await preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([two.toJson()]),
      );
      expect(store.metadata('one'), isNull);
      expect(database.scopes, isEmpty);
      await preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([two.toJson(), {}]),
      );
      expect(() => store.metadata('two'), throwsA(isA<TypeError>()));
      expect(() => store.metadata('two'), throwsA(isA<TypeError>()));
      await preferences.remove(SourceStore.instancesKey);
      expect(store.metadata('two'), isNull);
    },
  );
  test(
    'lookup preserves omitted source identity when saving old records',
    () async {
      for (final explicitNull in [false, true]) {
        SharedPreferences.setMockInitialValues({
          SourceStore.instancesKey: jsonEncode([
            {
              'id': 'old',
              'pluginId': 'sample',
              'name': 'Old',
              if (explicitNull) 'sourceId': null,
            },
          ]),
        });
        final store = SourceStore(
          await SharedPreferences.getInstance(),
          SourceSecrets(
            read: (_) async => null,
            write: (_, __) async {},
            delete: (_) async {},
          ),
        );
        expect(store.instances.single.sourceId, isNull);
        expect(store.find('old').sourceId, isNull);
        await store.save(store.find('old').copyWith(name: 'Renamed'));
        expect(store.find('old').name, 'Renamed');
      }
    },
  );
  test(
    'finding one instance reads only its current detached history',
    () async {
      final one = SourceInstance(
        id: 'one',
        pluginId: 'sample',
        name: 'One',
        config: {
          'nested': {'value': 'saved'},
        },
        navigation: {
          'searchHistory': ['legacy'],
        },
      );
      final two = SourceInstance(id: 'two', pluginId: 'sample', name: 'Two');
      SharedPreferences.setMockInitialValues({
        SourceStore.instancesKey: jsonEncode([one.toJson(), two.toJson()]),
      });
      final preferences = await SharedPreferences.getInstance();
      final database = HistoryReadDatabase();
      addTearDown(database.close);
      final store = SourceStore(
        preferences,
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      )..database = database;
      await database.write('history:search:one', ['current']);
      await database.write('history:search:two', ['other']);
      database.scopes.clear();
      final found = store.find('one');
      expect(found.navigation['searchHistory'], ['current']);
      expect(database.scopes, ['history:search:one']);
      (found.navigation['searchHistory'] as List).add('caller edit');
      (found.config['nested'] as Map)['value'] = 'caller edit';
      expect(store.find('one').config['nested'], {'value': 'saved'});
      expect(store.find('one').navigation['searchHistory'], ['current']);
      await database.write('history:search:one', ['updated']);
      expect(store.find('one').navigation['searchHistory'], ['updated']);
      expect(store.instances.map((i) => i.id), ['one', 'two']);
      (store.instances.first.config['nested'] as Map)['value'] = 'list edit';
      expect(store.find('one').config['nested'], {'value': 'saved'});
      await preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([
          one.copyWith(name: 'Renamed', config: {'changed': true}).toJson(),
          two.toJson(),
        ]),
      );
      expect(store.find('one').name, 'Renamed');
      expect(store.find('one').config, {'changed': true});
      expect(store.find('one').navigation['searchHistory'], ['updated']);
      await preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([two.toJson()]),
      );
      expect(() => store.find('one'), throwsStateError);
      database.scopes.clear();
      expect(store.findOrNull('one'), isNull);
      expect(database.scopes, isEmpty);
      expect(store.find('two').navigation['searchHistory'], ['other']);
      expect(database.scopes, ['history:search:two']);
      store.database = null;
      await preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([one.toJson()]),
      );
      expect(store.find('one').navigation['searchHistory'], ['legacy']);
      await preferences.setString(
        SourceStore.instancesKey,
        jsonEncode([one.toJson(), {}]),
      );
      expect(() => store.find('one'), throwsA(isA<TypeError>()));
      expect(() => store.find('one'), throwsA(isA<TypeError>()));
      await preferences.remove(SourceStore.instancesKey);
      expect(store.findOrNull('one'), isNull);
      expect(store.instances, isEmpty);
    },
  );
  test(
    'legacy single-key preferences and safe export survive migration',
    () async {
      SharedPreferences.setMockInitialValues({
        'wowgallery_pixiv_bookmark_private': true,
        'wowgallery_remote_start_tab': 'ranking',
      });
      final prefs = await SharedPreferences.getInstance();
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (key) async => null,
          write: (key, value) async {},
          delete: (key) async {},
        ),
      );
      await store.migrate();
      expect(store.find('pixiv.default').config['privateBookmark'], isTrue);
      expect(store.find('pixiv.default').navigation['entry'], 'ranking');
      await store.save(
        store
            .find('device.default')
            .copyWith(
              config: {'directoryUri': 'content://private/tree'},
              navigation: {
                'resource': {
                  'url': 'https://secret.example',
                  'headers': {'Authorization': 'Bearer sensitive'},
                },
              },
            ),
      );
      expect(
        jsonEncode(store.exportSettings()),
        isNot(contains('secret.example')),
      );
      expect(jsonEncode(store.exportSettings()), isNot(contains('content://')));
    },
  );
  test(
    'legacy accounts migrate once and remain isolated by instance',
    () async {
      SharedPreferences.setMockInitialValues({
        'wowgallery_base_url': 'http://192.0.2.9:8818',
      });
      final prefs = await SharedPreferences.getInstance();
      final secrets = <String, String>{
        'remote_pixiv_access_token': 'pixiv-only',
        'wowgallery_auth_token': 'server-only',
      };
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (key) async => secrets[key],
          write: (key, value) async => secrets[key] = value,
          delete: (key) async => secrets.remove(key),
        ),
      );
      await store.migrate();
      await store.migrate();
      expect(store.instances.length, 7);
      expect(
        await store.secrets.read('pixiv.default', 'accessToken'),
        'pixiv-only',
      );
      expect(
        await store.secrets.read('auto-gallery.default', 'accessToken'),
        'server-only',
      );
      expect(
        await store.secrets.read('danbooru.default', 'accessToken'),
        isNull,
      );
      expect(
        store.find('auto-gallery.default').config['baseUrl'],
        'http://192.0.2.9:8818',
      );
      expect(store.exportSettings().toString(), isNot(contains('pixiv-only')));
    },
  );
}
