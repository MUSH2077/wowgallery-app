import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/plugins/host_search_store.dart';
import 'package:wowgallery/plugins/host_search_preferences.dart';

void main() {
  test(
    'clear only deletes the terms confirmed when the dialog opened',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = HostSearchStore(prefs);
      addTearDown(store.dispose);
      await store.record('one', 'works');
      final terms = store.history.toSet();
      final pending = store.record('two', 'works');
      await store.deleteConfirmed(terms);
      await pending;
      expect(store.history, ['two']);
      expect(HostSearchStore(prefs).history, ['two']);
    },
  );
  test('damaged search preferences do not prevent opening search', () async {
    SharedPreferences.setMockInitialValues({
      HostSearchStore.key: '{',
      'unrelated': 'retained',
    });
    final prefs = await SharedPreferences.getInstance();
    final store = HostSearchStore(prefs);
    addTearDown(store.dispose);
    expect(store.history, isEmpty);
    expect(store.selected, isNull);
    expect(store.query, isEmpty);
    expect(prefs.getString(HostSearchStore.key), '{');
    expect(prefs.getString('unrelated'), 'retained');
    expect(store.recoveredPreferences, isTrue);
    await store.record('new query', 'works');
    expect(jsonDecode(prefs.getString(HostSearchPreferences.recoveryKey)!), {
      'original': '{',
    });
    expect(HostSearchStore(prefs).history, ['new query']);
  });

  test(
    'valid fields survive invalid shapes without losing recovery input',
    () async {
      final raw = jsonEncode({
        'version': 1,
        'selected': ['one', 7, 'two'],
        'history': ['kept', false],
        'query': 'unchanged',
        'recordHistory': 'false',
        'showEmpty': false,
        'schemes': [
          {},
          {'id': 4},
        ],
        'extension': {'unknown': true},
      });
      SharedPreferences.setMockInitialValues({HostSearchStore.key: raw});
      final prefs = await SharedPreferences.getInstance();
      final store = HostSearchStore(prefs);
      addTearDown(store.dispose);
      expect(store.selected, ['one', 'two']);
      expect(store.history, ['kept']);
      expect(store.query, 'unchanged');
      expect(store.recordHistory, isTrue);
      expect(store.showEmpty, isFalse);
      expect(store.schemes, isEmpty);
      await store.choose(['two']);
      expect(jsonDecode(prefs.getString(HostSearchStore.key)!)['extension'], {
        'unknown': true,
      });
      expect(
        jsonDecode(
          prefs.getString(HostSearchPreferences.recoveryKey)!,
        )['original'],
        raw,
      );
    },
  );

  for (final raw in ['[]', '{"version":2,"query":"future"}', 42]) {
    test(
      'unsupported search document $raw stays local until a successful save',
      () async {
        SharedPreferences.setMockInitialValues({HostSearchStore.key: raw});
        final prefs = await SharedPreferences.getInstance();
        final store = HostSearchStore(prefs);
        addTearDown(store.dispose);
        expect(store.recoveredPreferences, isTrue);
        expect(store.query, isEmpty);
        expect(prefs.get(HostSearchStore.key), raw);
        await store.choose([]);
        expect(
          jsonDecode(
            prefs.getString(HostSearchPreferences.recoveryKey)!,
          )['original'],
          raw,
        );
      },
    );
  }

  test(
    'host history and selection restore without touching source state',
    () async {
      SharedPreferences.setMockInitialValues({
        'wowgallery_source_instances_v1': 'unchanged',
      });
      final prefs = await SharedPreferences.getInstance();
      final store = HostSearchStore(prefs);
      await Future.wait([
        store.choose(['one', 'two']),
        store.record('cat', 'works'),
      ]);
      for (var i = 0; i < 22; i++) {
        await store.record('term$i', 'works');
      }
      final restored = HostSearchStore(prefs);
      expect(restored.selected, ['one', 'two']);
      expect(restored.history.length, 20);
      expect(restored.query, 'term21');
      await restored.set('recordHistory', false);
      await restored.record('off', 'creators');
      expect(restored.history.first, 'term21');
      expect(restored.query, 'off');
      await restored.delete('term21');
      expect(restored.history.length, 19);
      await restored.delete(null);
      expect(restored.history, isEmpty);
      expect(prefs.getString('wowgallery_source_instances_v1'), 'unchanged');
    },
  );
}
