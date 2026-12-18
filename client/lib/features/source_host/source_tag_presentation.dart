import '../../plugins/source_registry.dart';

/// Localize explicit plugin UI fields without translating source tag content.
String? sourceTagCategory(
  SourceRegistry? registry,
  String instanceId,
  Map<String, dynamic>? tag,
) {
  if (tag == null) return null;
  final displayed = registry?.presentUi(instanceId, tag) ?? tag;
  return (displayed['typeLabel'] ?? displayed['category']) as String?;
}
