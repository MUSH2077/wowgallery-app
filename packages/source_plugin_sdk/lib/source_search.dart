part of 'source_plugin_sdk.dart';

/// Optional discovery metadata. Business requests still use the existing search operation.
class SourceSearchDescription {
  SourceSearchDescription.fromJson(
    Map<String, dynamic> json,
    SourceCapabilities capabilities,
  )   : defaultEntry = json['defaultEntry'] as String?,
        scope = json['scope'] as String? ?? '由来源执行搜索',
        defaultSelected = json['defaultSelected'] != false,
        inlineTags =
            json['inlineTags'] == true && capabilities.supports('search'),
        requiredConfig =
            List<String>.from(json['requiredConfig'] as List? ?? []),
        suggestions = json['suggestions'] == true ||
            (json['suggestions'] != false &&
                capabilities.supports('searchSuggestions')),
        inputs = jsonMaps(json['inputs']),
        urlQueries = jsonMaps(json['urlQueries']),
        targets = jsonMaps(json['targets'])
            .where((t) =>
                // Offline discovery can expose search-only scopes before
                // configuration or login. Live dispatch checks the operation.
                t['enabled'] != false &&
                !capabilities.disabledEntries.contains(t['entry']) &&
                !jsonMap(t['parameters']).keys.any(const {
                      'id',
                      'cursor',
                      'entry',
                      'query',
                      'instanceId'
                    }.contains))
            .map(SourceSearchTarget.fromJson)
            .toList() {
    if (!json.containsKey('targets') && capabilities.supports('search')) {
      targets.add(SourceSearchTarget.fromJson({'id': 'works', 'label': '作品'}));
      // Preserve the explicit author selector from older packages, never infer from creator pages.
      final fields = capabilities.controls('search', defaultEntry).filters;
      if (fields.any(
        (field) =>
            field['key'] == 'resultType' &&
            jsonMaps(field['options']).any((o) => o['value'] == 'creators'),
      )) {
        targets.add(
          SourceSearchTarget.fromJson({
            'id': 'creators',
            'label': '作者',
            'parameters': {'resultType': 'creators'},
          }),
        );
      }
    }
    if (targets.any((target) => !['works', 'creators'].contains(target.id)) ||
        targets.map((t) => t.id).toSet().length != targets.length) {
      throw const FormatException('搜索对象声明无效');
    }
    for (final input in inputs) {
      if (!['work', 'creator'].contains(input['type']) ||
          !['numeric', 'handle', 'url'].contains(input['kind']) ||
          input.containsKey('pattern') ||
          (input['hosts'] as List? ?? []).length > 12 ||
          (input.containsKey('numericPathSegment') &&
              (input['kind'] != 'url' ||
                  input['numericPathSegment'] is! int ||
                  (input['numericPathSegment'] as int) < 0 ||
                  (input['numericPathSegment'] as int) > 3))) {
        throw const FormatException('搜索输入声明无效');
      }
    }
    if (urlQueries.length > 16) {
      throw const FormatException('URL query declaration is too large');
    }
    for (final rule in urlQueries) {
      final hosts = rule['hosts'];
      final prefix = rule['pathPrefix'];
      if (!['works', 'creators'].contains(rule['object']) ||
          hosts is! List ||
          hosts.isEmpty ||
          hosts.length > 12 ||
          hosts.any(
            (host) =>
                host is! String ||
                host.length > 253 ||
                !RegExp(r'^[a-z0-9]+(?:[.-][a-z0-9]+)*$').hasMatch(host),
          ) ||
          prefix is! String ||
          !prefix.startsWith('/') ||
          prefix.length > 256 ||
          prefix.contains('?') ||
          prefix.contains('#')) {
        throw const FormatException('Invalid URL query declaration');
      }
    }
  }
  final String? defaultEntry;
  final String scope;

  /// Route source-authored data-search-query anchors to this instance's search.
  final bool inlineTags;
  final bool defaultSelected, suggestions;
  final List<String> requiredConfig;
  final List<Map<String, dynamic>> inputs;
  final List<Map<String, dynamic>> urlQueries;
  final List<SourceSearchTarget> targets;
  bool supports(String object) => targets.any((target) => target.id == object);
  SourceSearchTarget? target(String object) =>
      targets.where((target) => target.id == object).firstOrNull;

  /// A matching URL is data for the plugin's search operation, never fetched here.
  bool acceptsUrlQuery(String value, String object) {
    if (value.length > 4096 || !supports(object)) return false;
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort) return false;
    return urlQueries.any(
      (rule) =>
          rule['object'] == object &&
          uri.path.startsWith(rule['pathPrefix'] as String) &&
          uri.path.length > (rule['pathPrefix'] as String).length &&
          (rule['hosts'] as List).any(
            (host) =>
                uri.host == host ||
                rule['includeSubdomains'] == true &&
                    uri.host.endsWith('.$host'),
          ),
    );
  }

  List<SourceDirectInput> recognize(String value) {
    if (value.length > 4096) return [];
    final text = value.trim(), uri = Uri.tryParse(value.trim());
    final results = <SourceDirectInput>[];
    for (final input in inputs) {
      String? id;
      if (input['kind'] == 'numeric' && RegExp(r'^[0-9]{1,32}$').hasMatch(text))
        id = text;
      if (input['kind'] == 'handle' &&
          RegExp(r'^@[A-Za-z0-9_]{1,15}$').hasMatch(text))
        id = text.substring(1);
      if (input['kind'] == 'url' &&
          uri != null &&
          ['http', 'https'].contains(uri.scheme) &&
          uri.userInfo.isEmpty &&
          !uri.hasPort &&
          (input['hosts'] as List? ?? []).contains(uri.host.toLowerCase())) {
        final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
        if (input['numericPathSegment'] is int) {
          final index = input['numericPathSegment'] as int;
          if (index < segments.length &&
              RegExp(r'^[0-9]{1,32}$').hasMatch(segments[index]))
            id = segments[index];
        } else if (input['queryKey'] != null &&
            (input['paths'] as List? ?? []).contains(uri.path)) {
          final value = uri.queryParameters['${input['queryKey']}'];
          if (value != null && RegExp(r'^[0-9]{1,32}$').hasMatch(value))
            id = value;
        } else if (input['pathMarker'] != null) {
          final index = segments.indexOf('${input['pathMarker']}');
          if (index >= 0 &&
              index < 3 &&
              index + 1 < segments.length &&
              RegExp(r'^[0-9]{1,32}$').hasMatch(segments[index + 1]))
            id = segments[index + 1];
        } else if (segments.length == 1 &&
            RegExp(r'^[A-Za-z0-9_]{1,15}$').hasMatch(segments.single) &&
            !(input['excludedIds'] as List? ?? []).contains(
              segments.single.toLowerCase(),
            )) {
          id = segments.single;
        }
      }
      if (id != null &&
          !results.any((r) => r.id == id && r.type == input['type'])) {
        results.add(SourceDirectInput('${input['type']}', id));
      }
    }
    return results;
  }
}

class SourceSearchTarget {
  SourceSearchTarget.fromJson(Map<String, dynamic> json)
      : id = '${json['id']}',
        label = '${json['label'] ?? json['id']}',
        entry = json['entry'] as String?,
        parameters = jsonMap(json['parameters']);
  final String id, label;
  final String? entry;
  final Map<String, dynamic> parameters;
}

class SourceDirectInput {
  const SourceDirectInput(this.type, this.id);
  final String type, id;
}
