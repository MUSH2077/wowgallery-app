import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/global_search_controller.dart';

/// Read-only projection of declarations and already observed session state.
/// Absence of an error is never evidence of authentication or connectivity.
class SearchCoverage {
  const SearchCoverage(
    this.provider,
    this.object, {
    required this.selected,
    this.group,
    this.discoveryError,
  });
  final SourceSearchProvider provider;
  final String object;
  final bool selected;
  final SearchGroup? group;
  final Object? discoveryError;
  List<String> get missingConfig => provider.description.search.requiredConfig
      .where((key) => '${provider.instance.config[key] ?? ''}'.trim().isEmpty)
      .toList();
  String get reason {
    if (discoveryError != null) return 'hSearchCoverageFailed';
    if (!provider.description.search.supports(object)) {
      return 'hSearchCoverageUnsupported';
    }
    if (!selected) return 'hSearchCoverageNotSelected';
    final status = group?.status;
    if (status != null && status != SearchGroupStatus.idle) {
      return switch (status) {
        SearchGroupStatus.queued => 'hSearchCoverageQueued',
        SearchGroupStatus.loading => 'hSearchCoverageLoading',
        SearchGroupStatus.success => 'hSearchCoverageSuccess',
        SearchGroupStatus.empty => 'hSearchCoverageEmpty',
        SearchGroupStatus.permission => 'hSearchCoveragePermission',
        SearchGroupStatus.failed => 'hSearchCoverageFailed',
        SearchGroupStatus.idle => 'hSearchCoverageUnknown',
      };
    }
    if (missingConfig.isNotEmpty) return 'hSearchCoverageMissing';
    return 'hSearchCoverageUnknown';
  }
}

/// Re-read instance identity/config and cached capabilities without discovering a source.
List<SearchCoverage> currentSearchCoverage({
  required Iterable<SourceSearchProvider> providers,
  required Iterable<SourceInstance> instances,
  required String object,
  required Set<String> selected,
  required Iterable<SearchGroup> groups,
  Map<String, Object> discoveryErrors = const {},
  SourceDescription? Function(String)? cachedDescription,
}) {
  final known = {for (final p in providers) p.instance.id: p};
  final sessions = {for (final g in groups) g.id: g};
  return [
    for (final instance in instances)
      if (known.containsKey(instance.id) ||
          discoveryErrors.containsKey(instance.id))
        SearchCoverage(
          SourceSearchProvider(
            instance,
            cachedDescription?.call(instance.id) ??
                sessions[instance.id]?.provider.description ??
                known[instance.id]?.description ??
                SourceDescription.fromJson({}),
          ),
          object,
          selected: selected.contains(instance.id),
          group: sessions[instance.id],
          discoveryError: discoveryErrors[instance.id],
        ),
  ];
}
