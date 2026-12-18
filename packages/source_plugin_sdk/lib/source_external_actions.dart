part of 'source_plugin_sdk.dart';

/// Remote operations on public entities belonging to another source. Ownership
/// is always the target plugin; host-library actions are not declarable here.
class SourceExternalAction {
  SourceExternalAction.fromJson(Map<String, dynamic> value)
      : id = '${value['id'] ?? ''}',
        label = '${value['label'] ?? ''}',
        target = '${value['target'] ?? ''}',
        prepare = '${value['prepare'] ?? ''}',
        submit = value['submit'] as String?,
        refresh = List<String>.from(value['refresh'] as List? ?? []) {
    if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_.-]{0,63}$').hasMatch(id) ||
        label.isEmpty || label.length > 80 ||
        !{'work', 'creator'}.contains(target) || prepare.isEmpty ||
        value['owner'] != null && value['owner'] != 'source') {
      throw const FormatException('外部实体操作声明无效');
    }
  }
  final String id, label, target, prepare;
  final String? submit;
  final List<String> refresh;
  String get owner => 'source';
}
