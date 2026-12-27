import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../library/host_database.dart';
import 'saved_search.dart';
import 'host_search_preferences.dart';
import '../core/preference_store.dart';
import '../core/preferences.dart';

/// Separate from instance navigation and ordinary settings exports.
class HostSearchStore extends ChangeNotifier {
  HostSearchStore(this.preferences, {this.databaseReady}) {
    final loaded = HostSearchPreferences.read(preferences);
    _value = loaded.value;
    recoveredPreferences = loaded.recovered;
    _recoverySource = loaded.recovered ? loaded.original : null;
  }
  static const key = HostSearchPreferences.key;
  late final bool recoveredPreferences;
  Object? _recoverySource;
  final SharedPreferences preferences;
  final Future<HostDatabase> Function()? databaseReady;
  HostDatabase? _database;
  void attach(HostDatabase database) {
    _database = database;
    if (!_disposed) notifyListeners();
  }

  void detach(HostDatabase database) {
    if (identical(_database, database)) _database = null;
  }

  late Map<String, dynamic> _value;
  Future<void> _writes = Future.value();
  bool _disposed = false;
  List<String>? get selected =>
      _value['selected'] is List ? List<String>.from(_value['selected']) : null;
  List<String> get history =>
      ((_database?.read('history:search:host') ?? _value['history']) as List? ??
              [])
          .whereType<String>()
          .toList();
  String get query => '${_value['query'] ?? ''}';
  String get object => _value['object'] == 'creators' ? 'creators' : 'works';
  bool get recordHistory => _value['recordHistory'] != false;
  bool get showInformation => _value['showInformation'] != false;
  bool get showEmpty => _value['showEmpty'] != false;
  String get order => '${_value['order'] ?? 'sources'}';
  List<SavedSearch> get schemes =>
      List.unmodifiable(jsonMaps(_value['schemes']).map(SavedSearch.fromJson));
  Future<void> saveScheme(SavedSearch scheme) => _change(
    (state) => {
      ...state,
      'schemes': [
        for (final existing in jsonMaps(state['schemes']))
          if (existing['id'] != scheme.id) existing,
        scheme.toJson(),
      ],
    },
  );
  Future<void> deleteScheme(String id) => _change(
    (state) => {
      ...state,
      'schemes': jsonMaps(
        state['schemes'],
      ).where((s) => s['id'] != id).toList(),
    },
  );
  Future<void> _change(
    Map<String, dynamic> Function(Map<String, dynamic>) change,
  ) {
    final result = _writes.then((_) async {
      if (databaseReady != null) _database = await databaseReady!();
      Future<void> commit() async {
        final next = change({..._value, 'history': history});
        if (_recoverySource != null) {
          await commitLocalPreference(
            preferences,
            HostSearchPreferences.recoveryKey,
            jsonEncode({'original': _recoverySource}),
          );
          _recoverySource = null;
        }
        if (_database != null) {
          await _database!.write('history:search:host', next['history'] ?? []);
        }
        if (!await preferences.setString(
          key,
          jsonEncode(
            {'version': 1, ...next}
              ..removeWhere((k, _) => _database != null && k == 'history'),
          ),
        )) {
          throw StateError('搜索偏好保存失败，请重试');
        }
        _value = next;
        if (!_disposed) notifyListeners();
      }

      if (_database == null) {
        await commit();
      } else {
        await _database!.exclusive(commit);
      }
    });
    _writes = result.catchError((Object _) {});
    return result;
  }

  Future<void> set(String field, Object? value) =>
      _change((state) => {...state, field: value});
  Future<void> choose(List<String> ids) =>
      set('selected', ids.toSet().toList());
  Future<void> record(String text, String target) => _change(
    (state) => {
      ...state,
      'query': text,
      'object': target,
      if (state['recordHistory'] != false &&
          !isGlobalIncognitoEnabled(preferences))
        'history': [
          text,
          ...List<String>.from(
            state['history'] as List? ?? [],
          ).where((v) => v != text),
        ].take(20).toList(),
    },
  );

  /// A search added while the dialog was open must survive the queued write.
  Future<void> deleteConfirmed(Set<String> terms) {
    final confirmed = Set<String>.of(terms);
    return _change(
      (state) => {
        ...state,
        'history': List<String>.from(
          state['history'] as List? ?? [],
        ).where((term) => !confirmed.contains(term)).toList(),
      },
    );
  }

  Future<void> delete(String? term) => _change(
    (state) => {
      ...state,
      'history': term == null
          ? <String>[]
          : List<String>.from(
              state['history'] as List? ?? [],
            ).where((v) => v != term).toList(),
    },
  );
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
