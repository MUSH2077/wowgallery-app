import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/session_cache.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  test(
    'updates cannot extend preparation age; instance/scope and invalidation isolate values',
    () {
      var time = Duration.zero;
      final cache = SourceSessionCache(now: () => time);
      final first = cache.call('one', 'a', {'action': 'get', 'key': 'catalog'});
      cache.call('one', 'a', {
        'action': 'put',
        'key': 'catalog',
        'value': 1,
        'ttlSeconds': 120,
        'expectedRevision': first['revision'],
      });
      expect(
        cache.call('two', 'a', {'action': 'get', 'key': 'catalog'})['hit'],
        false,
      );
      expect(
        cache.call('one', 'b', {'action': 'get', 'key': 'catalog'})['hit'],
        false,
      );
      time = const Duration(seconds: 100);
      final current = cache.call('one', 'a', {
        'action': 'get',
        'key': 'catalog',
      });
      cache.call('one', 'a', {
        'action': 'put',
        'key': 'catalog',
        'value': 2,
        'ttlSeconds': 120,
        'expectedRevision': current['revision'],
      });
      time = const Duration(seconds: 120);
      expect(
        cache.call('one', 'a', {'action': 'get', 'key': 'catalog'})['hit'],
        false,
      );
      final empty = cache.call('one', 'a', {'action': 'get', 'key': 'catalog'});
      cache.clearInstance('one');
      expect(
        cache.call('one', 'a', {
          'action': 'put',
          'key': 'catalog',
          'value': 1,
          'ttlSeconds': 120,
          'expectedRevision': empty['revision'],
        })['stored'],
        false,
      );
    },
  );
  test('bounded LRU evicts the oldest slot and rejects oversized values', () {
    final cache = SourceSessionCache(
      maxEntryBytes: 100,
      maxInstanceBytes: 400,
      maxBytes: 650,
    );
    void put(String instance, String key, String value) {
      final read = cache.call(instance, 'a', {'action': 'get', 'key': key});
      cache.call(instance, 'a', {
        'action': 'put',
        'key': key,
        'value': value,
        'ttlSeconds': 120,
        'expectedRevision': read['revision'],
      });
    }

    put('one', 'first', 'x' * 60);
    put('one', 'second', 'x' * 60);
    expect(
      cache.call('one', 'a', {'action': 'get', 'key': 'first'})['hit'],
      false,
    );
    put('two', 'first', 'x' * 60);
    put('three', 'first', 'x' * 60);
    put('four', 'first', 'x' * 60);
    expect(
      cache.call('one', 'a', {'action': 'get', 'key': 'second'})['hit'],
      false,
    );
    put('five', 'huge', 'x' * 101);
    expect(
      cache.call('five', 'a', {'action': 'get', 'key': 'huge'})['hit'],
      false,
    );
  });
  test(
    'bridge checks auth permission, credential changes and host-provided context',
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
      final bridge = SourceHostBridge(
        store,
        platformCall: (_, __, ___, ____) async => null,
      );
      PluginManifest manifest(List<String> permissions) =>
          PluginManifest.fromJson({
            'id': 'sample',
            'name': 'Sample',
            'version': '1.0.0',
            'sdkMajor': 1,
            'publisher': 'test',
            'permissions': permissions,
          });
      const instance = SourceInstance(
        id: 'one',
        pluginId: 'sample',
        name: 'One',
      );
      Future<Map<String, dynamic>> call(
        Map<String, dynamic> args, {
        String context = 'first',
      }) async => jsonMap(
        await bridge.call(manifest(['auth']), instance, 'sessionCache', {
          ...args,
          '_hostContext': context,
        }, CancelToken()),
      );
      final empty = await call({'action': 'get', 'key': 'catalog'});
      await call({
        'action': 'put',
        'key': 'catalog',
        'value': {},
        'ttlSeconds': 120,
        'expectedRevision': empty['revision'],
      });
      expect((await call({'action': 'get', 'key': 'catalog'}))['hit'], true);
      expect(
        (await call({
          'action': 'get',
          'key': 'catalog',
        }, context: 'next'))['hit'],
        false,
      );
      await store.secrets.write('one', 'authToken', 'synthetic');
      expect((await call({'action': 'get', 'key': 'catalog'}))['hit'], false);
      await expectLater(
        bridge.call(manifest([]), instance, 'sessionCache', {
          'action': 'get',
          'key': 'catalog',
        }, CancelToken()),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'permission',
          ),
        ),
      );
    },
  );
  test(
    'session values expire, cannot be resurrected by old writers, and are copied',
    () {
      var time = Duration.zero;
      final cache = SourceSessionCache(now: () => time);
      Map<String, dynamic> call(Map<String, dynamic> args) =>
          cache.call('one', 'scope', args);
      final missing = call({'action': 'get', 'key': 'protocol'});
      expect(missing['hit'], false);
      final value = {
        'ids': {'detail': 'first'},
      };
      expect(
        call({
          'action': 'put',
          'key': 'protocol',
          'value': value,
          'ttlSeconds': 120,
          'expectedRevision': missing['revision'],
        })['stored'],
        true,
      );
      value['ids']!['detail'] = 'corrupt';
      final read = call({'action': 'get', 'key': 'protocol'});
      expect(read['value'], {
        'ids': {'detail': 'first'},
      });
      (read['value'] as Map)['ids']['detail'] = 'corrupt';
      expect(call({'action': 'get', 'key': 'protocol'})['value'], {
        'ids': {'detail': 'first'},
      });
      time = const Duration(seconds: 120);
      expect(call({'action': 'get', 'key': 'protocol'})['hit'], false);
      expect(
        call({
          'action': 'put',
          'key': 'protocol',
          'value': {},
          'ttlSeconds': 120,
          'expectedRevision': read['revision'],
        })['stored'],
        false,
      );
    },
  );
}
