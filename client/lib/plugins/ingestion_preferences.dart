import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../core/local_write_queue.dart';
import '../core/preference_store.dart';
import 'source_registry.dart';
import 'source_media_policy.dart';

/// Media categories declared by plugins that can participate in per-instance
/// automatic offline ingestion.
enum IngestionMediaType {
  image,
  animation,
  video;

  static IngestionMediaType? parse(String raw) => switch (raw) {
    'image' => IngestionMediaType.image,
    'animation' => IngestionMediaType.animation,
    'video' => IngestionMediaType.video,
    _ => null,
  };
}

// SDK 1 exposed animation file types as filter choices. Labels, IDs and
// unrelated nested metadata are not declarations.
bool _legacyAnimationOption(SourceCapabilities caps) {
  final fields = [
    ...BrowseControls(filters: caps.filters).leaves,
    for (final spec in caps.browseSpecs)
      ...BrowseControls(filters: jsonMaps(spec['filters'])).leaves,
  ];
  return fields.any(
    (field) => jsonMaps(field['options']).any(
      (option) => const {
        'ugoira',
        'animation',
        'gif',
        'image/gif',
      }.contains(option['value']),
    ),
  );
}

/// Derives the downloadable/offlineable media types strictly from a plugin's
/// declared [SourceDescription]. Never uses hardcoded site enums.
List<IngestionMediaType> declaredIngestionMediaTypes(
  SourceDescription? description,
) {
  if (description == null) return const [];
  if (!description.capabilities.supports('resolveMedia') &&
      description.playback.formatsOperation == null) {
    return const [];
  }
  final policy = SourceMediaPolicy(description);
  if (policy.explicit) {
    return [
      for (final type in IngestionMediaType.values)
        if (policy.allows(type.name, SourceMediaUse.offline) &&
            (type == IngestionMediaType.video
                ? description.playback.supported
                : description.capabilities.supports('resolveMedia')))
          type,
    ];
  }
  final result = <IngestionMediaType>[];
  final hasImages = description.mediaQualities.any(
    (quality) => quality != 'animation',
  );
  if (hasImages) {
    result.add(IngestionMediaType.image);
  }
  final hasAnimation =
      description.mediaQualities.contains('animation') ||
      _legacyAnimationOption(description.capabilities);
  if (hasAnimation) {
    result.add(IngestionMediaType.animation);
  }
  final playback = description.playback;
  final hasVideo =
      playback.containers.isNotEmpty ||
      playback.formatsOperation != null ||
      playback.prepareSaveOperation != null;
  if (hasVideo) {
    result.add(IngestionMediaType.video);
  }
  return List.unmodifiable(result);
}

/// Downloadable image quality options declared by the plugin (excluding pure
/// thumbnails and animation markers), ordered from highest to lowest.
List<String> declaredDownloadImageQualities(SourceDescription? description) {
  if (description == null) return const ['original'];
  final raw = description.mediaQualities
      .where((q) => q != 'thumbnail' && q != 'animation')
      .toList();
  if (raw.isEmpty) return const ['original'];
  const priority = {'original': 0, 'large': 1, 'medium': 2};
  raw.sort((a, b) => (priority[a] ?? 99).compareTo(priority[b] ?? 99));
  return List.unmodifiable(raw);
}

/// Classifies a concrete [SourceWork] into its primary [IngestionMediaType].
IngestionMediaType ingestionMediaTypeForWork(SourceWork work) {
  if (jsonMap(work.data['animation']).isNotEmpty) {
    return IngestionMediaType.animation;
  }
  final items = work.mediaItems;
  if (items.any((item) => item.kind == SourceMediaKind.video)) {
    return IngestionMediaType.video;
  }
  if (items.any((item) => item.mimeType == 'image/gif')) {
    return IngestionMediaType.animation;
  }
  return IngestionMediaType.image;
}

/// Persists per-source-instance automatic offline ingestion preferences.
/// All source × media-type toggles default to `false` (metadata-only import).
class IngestionPreferencesStore extends ChangeNotifier {
  IngestionPreferencesStore(this._preferences) {
    _load();
  }

  static const storageKey = 'wowgallery_ingestion_auto_offline_v1';
  static final _queues = Expando<LocalWriteQueue>();

  final SharedPreferences _preferences;
  final Map<String, Set<IngestionMediaType>> _enabled = {};

  void _load() {
    _enabled.clear();
    final raw = readLocalPreference<String>(_preferences, storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonMap(jsonDecode(raw));
      for (final entry in decoded.entries) {
        final types = <IngestionMediaType>{};
        if (entry.value is List) {
          for (final item in entry.value as List) {
            final parsed = IngestionMediaType.parse('$item');
            if (parsed != null) types.add(parsed);
          }
        }
        if (types.isNotEmpty) _enabled[entry.key] = types;
      }
    } catch (_) {
      // Ignore malformed legacy preference payload; default remains all off.
    }
  }

  /// Whether [type] auto-offlines on library import/star for [instanceId].
  /// Always defaults to `false`.
  bool autoOfflineEnabled(String instanceId, IngestionMediaType type) =>
      _enabled[instanceId]?.contains(type) == true;

  /// Checks whether auto-offline applies to [work] given the plugin's
  /// [description]. Falls back to [IngestionMediaType.image] if an animation
  /// work comes from a source that only declared image capability.
  bool shouldAutoOfflineWork(
    SourceWork work, {
    SourceDescription? description,
  }) {
    final type = ingestionMediaTypeForWork(work);
    final policy = SourceMediaPolicy(description);
    if (policy.explicit &&
        !declaredIngestionMediaTypes(description).contains(type)) {
      return false;
    }
    if (work.mediaComplete &&
        work.mediaItems.isNotEmpty &&
        !work.mediaItems.any(
          (v) => policy.forItem(
            v,
            SourceMediaUse.offline,
            frames: jsonMap(work.data['animation']).isNotEmpty,
          ),
        )) {
      return false;
    }
    if (autoOfflineEnabled(work.instanceId, type)) return true;
    if (type == IngestionMediaType.animation) {
      final declared = declaredIngestionMediaTypes(description);
      if (!declared.contains(IngestionMediaType.animation)) {
        return autoOfflineEnabled(work.instanceId, IngestionMediaType.image);
      }
    }
    return false;
  }

  int enabledRuleCountFor(String instanceId) =>
      _enabled[instanceId]?.length ?? 0;

  int get totalEnabledRules =>
      _enabled.values.fold(0, (sum, set) => sum + set.length);

  Future<void> setAutoOffline(
    String instanceId,
    IngestionMediaType type,
    bool enabled,
  ) {
    final queue = _queues[_preferences] ??= LocalWriteQueue();
    return queue.run(() async {
      final next = {
        for (final entry in _enabled.entries)
          entry.key: Set<IngestionMediaType>.of(entry.value),
      };
      final bucket = next.putIfAbsent(instanceId, () => <IngestionMediaType>{});
      if (enabled) {
        bucket.add(type);
      } else {
        bucket.remove(type);
        if (bucket.isEmpty) next.remove(instanceId);
      }
      final payload = jsonEncode({
        for (final entry in next.entries)
          entry.key: entry.value.map((t) => t.name).toList()..sort(),
      });
      await _preferences.setString(storageKey, payload);
      _enabled
        ..clear()
        ..addAll(next);
      notifyListeners();
    });
  }

  Future<void> clearInstance(String instanceId) {
    if (!_enabled.containsKey(instanceId)) return Future.value();
    final queue = _queues[_preferences] ??= LocalWriteQueue();
    return queue.run(() async {
      final next = {
        for (final entry in _enabled.entries)
          if (entry.key != instanceId)
            entry.key: Set<IngestionMediaType>.of(entry.value),
      };
      final payload = jsonEncode({
        for (final entry in next.entries)
          entry.key: entry.value.map((t) => t.name).toList()..sort(),
      });
      await _preferences.setString(storageKey, payload);
      _enabled
        ..clear()
        ..addAll(next);
      notifyListeners();
    });
  }
}

final ingestionPreferencesProvider = FutureProvider<IngestionPreferencesStore>((
  ref,
) async {
  final registry = await ref.watch(sourceRegistryProvider.future);
  final store = IngestionPreferencesStore(registry.store.preferences);
  ref.onDispose(store.dispose);
  return store;
});
