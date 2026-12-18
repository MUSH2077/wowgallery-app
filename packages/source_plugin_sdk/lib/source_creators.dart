part of 'source_plugin_sdk.dart';

/// Optional author integration. Old packages keep their instance-scoped refs.
class SourceCreatorIntegration {
  SourceCreatorIntegration.fromJson(Map<String, dynamic> value,
      SourceCapabilities capabilities, List<Map<String, dynamic>> oldInputs) {
    mixedDefaultEnabled = value['mixedDefaultEnabled'] != false;
    final discovery = value['discoveryOperation'] as String?;
    discoveryOperation =
        capabilities.supports(discovery ?? '') ? discovery : null;
    resolveOperation =
        capabilities.supports('resolveCreator') ? 'resolveCreator' : null;
    final declaredInputs = jsonMaps(value['inputs']);
    inputs = declaredInputs.isEmpty
        ? oldInputs.where((v) => v['type'] == 'creator').toList()
        : declaredInputs;
    // Reuse the bounded declarative recognizer; plugins cannot inject regexes.
    recognizer = SourceSearchDescription.fromJson(
        {'targets': [], 'inputs': inputs}, capabilities);
    streams = jsonMaps(value['streams'])
        .where((v) => v['enabled'] != false)
        .map(CreatorWorkStream.fromJson)
        .where((v) => capabilities.supports(v.operation))
        .toList();
    if (!value.containsKey('streams') &&
        capabilities.supports('creatorWorks')) {
      streams.add(CreatorWorkStream.fromJson(
          {'id': 'works', 'operation': 'creatorWorks'}));
    }
    if (streams.length > 8 ||
        streams.map((s) => s.id).toSet().length != streams.length) {
      throw const FormatException('作者作品入口声明无效');
    }
  }
  late final String? discoveryOperation, resolveOperation;
  late final List<Map<String, dynamic>> inputs;
  late final SourceSearchDescription recognizer;
  late final List<CreatorWorkStream> streams;
  late final bool mixedDefaultEnabled;
  bool accepts(String value) =>
      recognizer.recognize(value).any((v) => v.type == 'creator');
}

class CreatorWorkStream {
  CreatorWorkStream.fromJson(Map<String, dynamic> json)
      : id = '${json['id'] ?? 'works'}',
        label = '${json['label'] ?? '作品'}',
        operation = '${json['operation'] ?? 'creatorWorks'}',
        mixedDefaultEnabled = json['mixedDefaultEnabled'] != false,
        backgroundCheck = json['backgroundCheck'] == true,
        timestampKind = ['published', 'indexed'].contains(json['timestampKind'])
            ? '${json['timestampKind']}'
            : 'unknown',
        parameters = jsonMap(json['parameters']);
  final String id, label, operation, timestampKind;
  final Map<String, dynamic> parameters;
  final bool mixedDefaultEnabled;

  /// Explicit consent to data-only refresh of this read operation. Hosts must
  /// still check instance grants and user selection. Older packages default off.
  final bool backgroundCheck;
}

/// A stable site account identity, distinct from the legacy works lookup key.
class SourceCreatorIdentity {
  SourceCreatorIdentity.fromJson(Map<String, dynamic> value)
      : namespace = '${value['namespace'] ?? ''}',
        id = '${value['id'] ?? ''}',
        verified = value['verified'] == true {
    if (namespace.length > 256 ||
        id.length > 256 ||
        verified && (namespace.isEmpty || id.isEmpty)) {
      throw const FormatException('作者身份无效');
    }
  }
  final String namespace, id;
  final bool verified;
}
