part of 'source_plugin_sdk.dart';

/// An action ID identifies a control, not necessarily a callable operation.
/// An invalid explicit reference never falls back to another operation.
class SourceActionBinding {
  const SourceActionBinding(this.data);
  final Map<String, dynamic> data;

  static final _name = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$');
  static String? reference(Object? value) =>
      value is String && _name.hasMatch(value) ? value : null;
  String get id => '${data['id'] ?? data['operation'] ?? ''}';
  String? get operation =>
      reference(data.containsKey('operation') ? data['operation'] : data['id']);
  String? get read => reference(data['read']);
  bool get page => data['page'] == true;
  bool get writes =>
      data['confirmedWrite'] == true ||
      data['mutation'] != null ||
      data['mode'] == 'toggle' ||
      data['confirm'] == true ||
      data['fields'] is List;
  bool get enabled => data['enabled'] != false;

  bool declaredBy(SourceDescription description) {
    final supports = description.capabilities.supports;
    final op = operation;
    return id.isNotEmpty &&
        enabled &&
        op != null &&
        supports(op) &&
        (!data.containsKey('read') || read != null && supports(read!)) &&
        (!page || !writes);
  }

  bool appliesTo(
      {String? scope, String? workId, Map<String, dynamic>? entity}) {
    if (scope != null && data['scope'] != null && scope != data['scope'])
      return false;
    if (!matchesWork(data, workId)) return false;
    if (!data.containsKey('when')) return true;
    try {
      return SourceEntityCondition(data).appliesTo(entity);
    } on FormatException {
      return false;
    }
  }

  static bool matchesWork(Map<String, dynamic> data, String? id) {
    final prefix = data['workIdPrefix'];
    return prefix == null ||
        prefix is String &&
            prefix.isNotEmpty &&
            id != null &&
            id.startsWith(prefix);
  }
}

extension SourceBindings on SourceDescription {
  Iterable<SourceActionBinding> get boundActions =>
      actions.map(SourceActionBinding.new);

  /// Old search-only packages may have no browsable destinations.
  String? searchEntry(String object, Object? preferred) {
    final target = search.target(object);
    if (target == null) return null;
    for (final candidate in [preferred, target.entry, search.defaultEntry]) {
      if (candidate is String &&
          !capabilities.disabledEntries.contains(candidate) &&
          (capabilities.entries.any((e) => e['id'] == candidate) ||
              candidate == target.entry ||
              candidate == search.defaultEntry)) {
        return candidate;
      }
    }
    return null;
  }

  /// Optional semantic contracts. Absence keeps the legacy SDK 1 adapters.
  Map<String, dynamic> get mediaPolicy => jsonMap(_raw['mediaPolicy']);
  bool get declaresMediaPolicy => _raw.containsKey('mediaPolicy');
}
