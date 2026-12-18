import 'dart:convert';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// A local query intent, deliberately separate from request/session snapshots.
class SavedSearch {
  SavedSearch({
    required this.id,
    required this.name,
    required this.query,
    required this.object,
    required List<SavedSearchSource> sources,
  }) : sources = List.unmodifiable(sources);
  final String id, name, query, object;
  final List<SavedSearchSource> sources;
  SavedSearch copyWith({String? id, String? name}) => SavedSearch(
    id: id ?? this.id,
    name: name ?? this.name,
    query: query,
    object: object,
    sources: sources,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'query': query,
    'object': object,
    'sources': sources.map((s) => s.toJson()).toList(),
  };
  factory SavedSearch.fromJson(Map<String, dynamic> json) => SavedSearch(
    id: json['id'] as String,
    name: json['name'] as String,
    query: json['query'] as String,
    object: json['object'] as String,
    sources: jsonMaps(json['sources']).map(SavedSearchSource.fromJson).toList(),
  );
}

class SavedSearchSource {
  SavedSearchSource({
    required this.instanceId,
    this.queryOverride,
    Map<String, dynamic> conditions = const {},
  }) : conditions = Map.unmodifiable(
         jsonMap(jsonDecode(jsonEncode(conditions))),
       ) {
    for (final entry in this.conditions.entries) {
      if (reserved.contains(entry.key) || !_plain(entry.value)) {
        throw const FormatException(
          'Search schemes only store editable conditions',
        );
      }
    }
  }
  final String instanceId;
  final String? queryOverride;
  final Map<String, dynamic> conditions;
  // Never accept runtime/credential fields, even from a malformed local record.
  static const reserved = {
    'cursor',
    'page',
    'headers',
    'cookies',
    'cookie',
    'token',
    'password',
    'authorization',
    'credentials',
    'url',
    'mediaUrl',
    'query',
    'searchObject',
    'filters',
    'inputMode',
    'resultType',
    'collection',
  };
  static bool _plain(Object? value) =>
      value == null ||
      value is String ||
      value is bool ||
      value is num && value.isFinite ||
      value is List &&
          value.every(
            (v) => v is String || v is bool || v is num && v.isFinite,
          );

  static Map<String, dynamic> editable(
    SourceDescription description,
    String object,
    Map<String, dynamic> values,
  ) {
    final entry = description.searchEntry(object, values['entry']);
    final controls = description.capabilities.controls('search', entry);
    final fixed =
        description.search.target(object)?.parameters ??
        const <String, dynamic>{};
    final effective = controls.normalize({...values, ...fixed});
    final scoped = controls.forValues({...effective, ...fixed});
    final keys = {
      for (final field in scoped.leaves)
        if (!reserved.contains(field['key']) &&
            !fixed.containsKey(field['key']))
          '${field['key']}',
      if (scoped.sorts.isNotEmpty) 'sort',
      if (scoped.sorts.isNotEmpty && effective['sort'] != null) 'direction',
    };
    return {
      for (final key in keys)
        if (effective.containsKey(key)) key: effective[key],
    };
  }

  /// Navigation scope and target-derived fields belong to the live session only.
  factory SavedSearchSource.fromRuntime({
    required String instanceId,
    required SourceDescription description,
    required String object,
    String? queryOverride,
    required Map<String, dynamic> conditions,
  }) {
    final entry = description.searchEntry(object, conditions['entry']);
    final fixed =
        description.search.target(object)?.parameters ??
        const <String, dynamic>{};
    final defaults = description.capabilities
        .controls('search', entry)
        .normalize(fixed);
    final copy = Map<String, dynamic>.from(conditions)..remove('collection');
    for (final key in {...fixed.keys, 'resultType'}) {
      if (copy.containsKey(key) && copy[key] == (fixed[key] ?? defaults[key])) {
        copy.remove(key);
      }
    }
    return SavedSearchSource(
      instanceId: instanceId,
      queryOverride: queryOverride,
      conditions: copy,
    );
  }

  /// Validate before normalizing: normalization may silently discard old options.
  bool supports(SourceDescription description, String object) {
    if (!description.search.supports(object)) return false;
    final entry = description.searchEntry(object, conditions['entry']);
    final controls = description.capabilities.controls('search', entry);
    final fixed =
        description.search.target(object)?.parameters ??
        const <String, dynamic>{};
    final scoped = controls.forValues({...conditions, ...fixed});
    final fields = {for (final f in scoped.leaves) '${f['key']}': f};
    for (final item in conditions.entries) {
      if (fixed.containsKey(item.key) && fixed[item.key] != item.value) {
        return false;
      }
      if (item.key == 'sort') {
        if (!scoped.sorts.any(
          (s) =>
              s['value'] == item.value ||
              s['reverse'] != null && s['reverse'] == item.value,
        )) {
          return false;
        }
        continue;
      }
      if (item.key == 'direction') {
        if (!conditions.containsKey('sort') ||
            !['asc', 'desc'].contains(item.value)) {
          return false;
        }
        continue;
      }
      final field = fields[item.key];
      if (field == null || reserved.contains(item.key)) return false;
      final value = item.value;
      if (value == null) continue;
      final options = jsonMaps(field['options']).map((o) => o['value']).toSet();
      switch (field['type'] ?? 'text') {
        case 'select':
        case 'tristate':
          if (!options.contains(value)) return false;
        case 'multiselect':
          if (value is! List || !value.every(options.contains)) return false;
        case 'boolean':
          if (value is! bool) return false;
        case 'orderedIds':
          if (value is! List || !value.every((v) => v is String)) return false;
        default:
          if (value is! String && value is! num) return false;
      }
    }
    return true;
  }

  Map<String, dynamic> toJson() => {
    'instanceId': instanceId,
    if (queryOverride != null && queryOverride!.trim().isNotEmpty)
      'queryOverride': queryOverride,
    'conditions': conditions,
  };
  factory SavedSearchSource.fromJson(Map<String, dynamic> json) =>
      SavedSearchSource(
        instanceId: json['instanceId'] as String,
        queryOverride: json['queryOverride'] as String?,
        conditions: jsonMap(json['conditions']),
      );
}
