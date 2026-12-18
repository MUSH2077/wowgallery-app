import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'saved_search.dart';

/// Non-critical search preferences must never prevent the library from opening.
/// Reading is side-effect free; the original is retained before the next save.
class HostSearchPreferences {
  HostSearchPreferences._(this.value, this.recovered, this.original);
  static const key = 'wowgallery_host_search_v1';
  static const recoveryKey = '${key}_recovery';
  final Map<String, dynamic> value;
  final bool recovered;
  final Object? original;

  factory HostSearchPreferences.read(SharedPreferences preferences) {
    final raw = preferences.get(key);
    if (raw == null) return HostSearchPreferences._({}, false, null);
    if (raw is! String) return HostSearchPreferences._({}, true, raw);
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return HostSearchPreferences._({}, true, raw);
    }
    if (decoded is! Map<String, dynamic> ||
        decoded.containsKey('version') && decoded['version'] != 1) {
      return HostSearchPreferences._({}, true, raw);
    }
    final value = Map<String, dynamic>.of(decoded);
    var recovered = false;
    void discard(String field) {
      value.remove(field);
      recovered = true;
    }

    for (final field in ['selected', 'history']) {
      if (!value.containsKey(field)) continue;
      final list = value[field];
      if (list is! List) {
        discard(field);
      } else if (list.any((entry) => entry is! String)) {
        value[field] = list.whereType<String>().toList();
        recovered = true;
      }
    }
    if (value.containsKey('query') && value['query'] is! String) {
      discard('query');
    }
    for (final field in ['recordHistory', 'showInformation', 'showEmpty']) {
      if (value.containsKey(field) && value[field] is! bool) discard(field);
    }
    if (value.containsKey('object') &&
        !['works', 'creators'].contains(value['object'])) {
      discard('object');
    }
    if (value.containsKey('order') &&
        !['sources', 'name'].contains(value['order'])) {
      discard('order');
    }
    if (value.containsKey('schemes')) {
      final schemes = value['schemes'];
      if (schemes is! List) {
        discard('schemes');
      } else {
        final valid = <Map<String, dynamic>>[];
        for (final scheme in schemes) {
          try {
            if (scheme is! Map<String, dynamic>) {
              throw const FormatException('Invalid search scheme');
            }
            SavedSearch.fromJson(scheme);
            valid.add(scheme);
          } on FormatException {
            recovered = true;
          } on TypeError {
            recovered = true;
          }
        }
        value['schemes'] = valid;
      }
    }
    return HostSearchPreferences._(value, recovered, raw);
  }

  List<String> get history => (value['history'] as List? ?? [])
      .whereType<String>()
      .toSet()
      .take(20)
      .toList();
}
