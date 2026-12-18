// Presentation only. Leaf keys, values, conditions and query execution stay
// with the source. Sources without filter declarations gain no new conditions.
dynamic groupedPluginDescription(dynamic value) {
  if (value is! Map) return value;
  final result = <String, dynamic>{...value};
  List grouped(dynamic raw) {
    if (raw is! List || raw.isEmpty) return raw is List ? raw : [];
    if (raw.any((field) => field is Map && field['type'] == 'group')) return raw;
    final remote = [], loaded = [];
    for (final field in raw) {
      if (field is Map && field['scope'] == 'loaded') {
        loaded.add(field);
      } else {
        remote.add(field);
      }
    }
    return [
      if (remote.isNotEmpty) <String, dynamic>{
        'type': 'group', 'label': pluginTextFallback('browseQueryGroup'),
        'labelKey': 'browseQueryGroup', 'children': remote,
      },
      if (loaded.isNotEmpty) <String, dynamic>{
        'type': 'group', 'label': pluginTextFallback('browseLoadedGroup'),
        'labelKey': 'browseLoadedGroup', 'children': loaded,
      },
    ];
  }
  if (result.containsKey('filters')) result['filters'] = grouped(result['filters']);
  if (result['browseSpecs'] is List) {
    result['browseSpecs'] = [for (final spec in result['browseSpecs'])
      spec is Map ? <String, dynamic>{...spec,
        if (spec.containsKey('filters')) 'filters': grouped(spec['filters']),
      } : spec];
  }
  return result;
}

Future<dynamic> sourcePlugin(Map request) async {
  final value = await _sourcePlugin(request);
  return request['operation'] == 'describe' ? groupedPluginDescription(value) : value;
}
