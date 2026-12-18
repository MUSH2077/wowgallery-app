part of 'source_plugin_sdk.dart';

/// Host-rendered remote interactions; site business rules stay in the plugin.
class SourceInteraction {
  SourceInteraction.fromJson(this.data) {
    if (!const {'work', 'creator'}.contains(scope) ||
        !RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$').hasMatch(stateKey) ||
        operation.isEmpty ||
        read.isEmpty ||
        !const {'inline', 'floating'}.contains(placement)) {
      throw const FormatException('互动声明无效');
    }
    _condition = SourceEntityCondition(data);
  }
  final Map<String, dynamic> data;
  late final SourceEntityCondition _condition;
  bool get requiresEntity => _condition.requiresEntity;
  bool appliesTo(Map<String, dynamic>? entity) => _condition.appliesTo(entity);

  String get id => '${data['id']}';
  String get label => '${data['label'] ?? id}';
  String get scope => '${data['scope'] ?? 'work'}';
  String get operation => '${data['operation'] ?? id}';
  String get read => '${data['read'] ?? ''}';
  String get stateKey => '${data['stateKey'] ?? ''}';
  String get accountCredential => '${data['accountCredential'] ?? 'userId'}';
  String? get countKey => data['countKey'] as String?;
  String get placement => '${data['placement'] ?? 'inline'}';
  String get icon => '${data['icon'] ?? id}';
  bool get isFollow =>
      scope == 'creator' &&
      (data.containsKey('intent')
          ? data['intent'] == 'follow'
          : id == 'follow' ||
              operation == 'follow' ||
              stateKey == 'isFollowed');
  bool get enabled => data['enabled'] != false;
  String? get disabledReason => data['disabledReason'] as String?;
  bool get confirmationRequired => data['confirmationRequired'] == true;
  List<Map<String, dynamic>> get choices => jsonMaps(data['choices']);
  bool accepts(Object? value) => choices.isEmpty
      ? value is bool
      : value != null && choices.any((v) => v['value'] == value);
}

/// The same bounded field comparisons apply to interactions and form actions.
class SourceEntityCondition {
  SourceEntityCondition(Map<String, dynamic> data) {
    if (!data.containsKey('when')) {
      _when = null;
    } else {
      final raw = data['when'];
      if (raw is! Map || raw.length > 8) {
        throw const FormatException('互动适用条件无效');
      }
      final conditions = <String, Object>{};
      for (final entry in raw.entries) {
        final key = entry.key, value = entry.value;
        if (key is! String ||
            key.length > 64 ||
            !RegExp(
              r'^[a-zA-Z_][a-zA-Z0-9_-]*(\.[a-zA-Z_][a-zA-Z0-9_-]*){0,7}$',
            ).hasMatch(key) ||
            !(value is bool ||
                value is String && value.length <= 1024 ||
                value is num &&
                    value.isFinite &&
                    value.abs() <= 9007199254740991)) {
          throw const FormatException('互动适用条件无效');
        }
        conditions[key] = value as Object;
      }
      _when = Map.unmodifiable(conditions);
    }
  }
  late final Map<String, Object>? _when;
  bool get requiresEntity => _when != null;
  bool appliesTo(Map<String, dynamic>? entity) {
    final conditions = _when;
    if (conditions == null) return true;
    if (entity == null) return false;
    try {
      return conditions.entries.every(
        (entry) => _entityFieldValue(entity, entry.key) == entry.value,
      );
    } on TypeError {
      return false;
    }
  }
}
