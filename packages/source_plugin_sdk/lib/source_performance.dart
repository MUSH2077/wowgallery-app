part of 'source_plugin_sdk.dart';

/// Opt-in preparation reuse; this never authorizes caching remote content.
class SourcePerformance {
  SourcePerformance.fromJson(Map<String, dynamic> json)
    : cacheValidatedDescription = json['cacheValidatedDescription'] == true,
      reusePlaybackDescription = json['reusePlaybackDescription'] == true,
      eagerEntryPresentation = json['eagerEntryPresentation'] == true,
      freshStartEntries = Set<String>.unmodifiable(
        (json['freshStartEntries'] is List
                ? json['freshStartEntries'] as List
                : const [])
            .whereType<String>()
            .take(64),
      ),
      coalesceReadOperations = Set<String>.unmodifiable(
        (json['coalesceReadOperations'] is List
                ? json['coalesceReadOperations'] as List
                : const [])
            .whereType<String>()
            .take(64),
      );
  final bool cacheValidatedDescription;

  /// A fresh declaration may supply the operation for an accepted playback
  /// detail. The playback operation must enforce identity and access itself.
  final bool reusePlaybackDescription;

  final bool eagerEntryPresentation;
  final Set<String> coalesceReadOperations, freshStartEntries;
}
