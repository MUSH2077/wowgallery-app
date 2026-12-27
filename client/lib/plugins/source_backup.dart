import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'source_store.dart';
import 'source_downloads.dart';
import 'legacy_source_preferences.dart';
import 'gallery_state.dart';
import 'gallery_preferences.dart';

/// A portable settings preview contains counts only. Never put names, source
/// configuration, preference keys, or paths from an import into feedback.
class SourceRestoreSummary {
  SourceRestoreSummary.fromNormalized(
    Map<String, dynamic> data, {
    required Set<String> supportedPreferences,
    required Set<String> enabledPlugins,
    required Set<String> existingDownloads,
  }) {
    final instances = jsonMaps(jsonMap(data['sources'])['instances']);
    sources = instances.length;
    missingPlugins = instances
        .where((i) => !enabledPlugins.contains(i['pluginId']))
        .length;
    final raw = jsonMap(data['preferences']);
    preferences = SourceBackup.portablePreferences(raw).keys
        .where(
          (k) => k == 'galleryPresentation' || supportedPreferences.contains(k),
        )
        .length;
    skipped = raw.length - preferences;
    final unique = jsonMaps(
      data['downloads'],
    ).map((r) => r['id'] as String).toSet();
    existing = unique.intersection(existingDownloads).length;
    paused = unique.length - existing;
  }
  late final int sources,
      preferences,
      skipped,
      missingPlugins,
      paused,
      existing;
}

class SourceBackup {
  const SourceBackup(this.store, this.downloads, {this.gallery});
  final SourceStore store;
  final SourceDownloadStore downloads;
  final GalleryState? gallery;
  static Map<String, dynamic> portablePreferences(Map<String, dynamic> value) =>
      Map<String, dynamic>.from(value)..removeWhere(
        (key, child) =>
            key.toLowerCase().contains('proxy') || key == 'appLockEnabled',
      );
  Map<String, dynamic> export(Map<String, dynamic> preferences) => {
    'schemaVersion': 2,
    'preferences': {
      ...portablePreferences(preferences),
      'galleryPresentation': (gallery ?? GalleryState(store)).exportDisplay(),
    },
    'sources': _exportSources(),
    'downloads': downloads.exportRecords(downloads.load()),
  };
  Map<String, dynamic> _exportSources() => {
    ...store.exportSettings(),
    'instances': [
      for (final raw in jsonMaps(store.exportSettings()['instances']))
        {
          ...raw,
          'navigation': {
            ...jsonMap(raw['navigation']),
            if (store.find('${raw['id']}').navigation['gallery'] is Map)
              'gallery': GalleryPreferences.normalize(
                store.find('${raw['id']}').navigation['gallery'],
              ),
          },
        },
    ],
  };
  Map<String, dynamic> normalize(Map<String, dynamic> value) {
    if (value['schemaVersion'] == 2) return value;
    if (value['schemaVersion'] != 1) throw const FormatException('设置文件版本不支持');
    final sections = jsonMap(value['sections']);
    final preferences = portablePreferences(jsonMap(sections['preferences']));
    const fields = {
      'pixiv': {
        'previewQuality': 'previewQuality',
        'detailQuality': 'detailQuality',
        'fullscreenQuality': 'fullscreenQuality',
        'detailLayout': 'detailLayout',
        'privateBookmark': 'privateBookmark',
        'rankingMode': 'rankingMode',
        'downloadAfterBookmark': 'downloadAfterBookmark',
        'bookmarkAfterDownload': 'bookmarkAfterDownload',
        'followAfterBookmark': 'followAfterBookmark',
      },
      'danbooru': {
        'defaultRating': 'danbooruDefaultRating',
        'defaultTags': 'danbooruDefaultTags',
      },
      'x': {'mediaOnly': 'xMediaOnly'},
    };
    final instances = jsonMaps(_exportSources()['instances']);
    for (final instance in instances) {
      if (instance['id'] != '${instance['pluginId']}.default') continue;
      final config = jsonMap(instance['config']);
      for (final field in (fields[instance['pluginId']] ?? {}).entries) {
        if (preferences.containsKey(field.value)) {
          config[field.key] = preferences[field.value];
        }
      }
      instance['config'] = config;
      final navigation = jsonMap(instance['navigation']);
      final galleryValues = jsonMap(navigation['gallery']);
      for (final field in (fields[instance['pluginId']] ?? {}).entries) {
        if (GalleryPreferences.defaults.containsKey(field.key) &&
            preferences.containsKey(field.value)) {
          galleryValues[field.key] = preferences[field.value];
        }
      }
      if (preferences['gridDensity'] != null) {
        galleryValues['densityPortrait'] = preferences['gridDensity'];
        galleryValues['densityLandscape'] = preferences['gridDensity'];
      }
      if (instance['pluginId'] == 'pixiv' &&
          preferences['detailQuality'] != null) {
        galleryValues['mangaQuality'] = preferences['detailQuality'];
      }
      navigation['gallery'] = galleryValues;
      if (instance['pluginId'] == 'pixiv' &&
          preferences['detailLayout'] != null) {
        galleryValues['fullscreenLayout'] = preferences['detailLayout'];
      }
      if (preferences['startTab'] != null) {
        navigation['entry'] = preferences['startTab'];
      }
      if (instance['pluginId'] == 'pixiv' &&
          preferences['rankingMode'] != null) {
        navigation['filters'] = {
          ...jsonMap(navigation['filters']),
          'ranking': legacyRankingValue(preferences['rankingMode']),
        };
      }
      if (preferences['gridDensity'] != null) {
        navigation['gridDensity'] = preferences['gridDensity'];
      }
      if (preferences['searchHistory'] != null) {
        navigation['searchHistory'] = preferences['searchHistory'];
      }
      if (preferences['includeRestricted'] is bool) {
        navigation['filters'] = {
          ...jsonMap(navigation['filters']),
          'includeRestricted': preferences['includeRestricted'],
        };
      }
      instance['navigation'] = navigation;
    }
    final tasks = <Map<String, dynamic>>[];
    for (final old in jsonMaps(sections['downloadRecords'])) {
      if (!SourceStore.presets.containsKey(old['source'])) {
        throw const FormatException('旧下载引用了未知来源');
      }
      tasks.add({
        'id': old['id'],
        'ref': {
          'instanceId': '${old['source']}.default',
          'workId': old['workId'],
          'id': old['assetId'],
        },
        'fileName': old['fileName'],
        'mimeType': old['mimeType'],
        'createdAt': old['createdAt'],
        'status': 'paused',
      });
    }
    return {
      'schemaVersion': 2,
      'preferences': preferences,
      'sources': {'instances': instances},
      'downloads': tasks,
    };
  }

  /// Returns the actual number of new paused references. Existing downloads
  /// retain their local state, even if the preview was open while they changed.
  Future<int> import(Map<String, dynamic> value) async {
    value = normalize(value);
    final presentation = jsonMap(value['preferences'])['galleryPresentation'];
    if (presentation != null) {
      // Validate before importing any instance or download records.
      GalleryState.validateDisplayImport(presentation);
    }
    final sources = jsonMaps(jsonMap(value['sources'])['instances']).map((raw) {
      final instance = SourceInstance.fromJson(raw);
      final old = instance.navigation['gallery'];
      if (old is! Map) return instance;
      // Older portable exports redacted URL-looking strings to null.
      final values = jsonMap(old)..removeWhere((_, value) => value == null);
      return instance.copyWith(
        navigation: {...instance.navigation, 'gallery': values},
      );
    }).toList();
    final tasks = jsonMaps(
      value['downloads'],
    ).map(SourceDownload.fromJson).toList();
    if (sources.map((item) => item.id).toSet().length != sources.length) {
      throw const FormatException('设置文件包含重复来源');
    }
    for (final instance in sources) {
      store.validate(instance);
      // Host presentation has a closed schema. User-written share text may
      // start with a URL; credential-bound config still uses the strict guard.
      store.validatePortable(
        instance.copyWith(
          navigation: Map<String, dynamic>.from(instance.navigation)
            ..remove('gallery'),
        ),
      );
      GalleryPreferences.validate(instance.navigation['gallery']);
    }
    final known = {
      ...store.instances.map((item) => item.id),
      ...sources.map((item) => item.id),
    };
    if (tasks.any((task) => !known.contains(task.ref.work.instanceId))) {
      throw const FormatException('下载记录引用了未知来源');
    }
    if (presentation != null) {
      await (gallery ?? GalleryState(store)).importDisplay(
        jsonMap(presentation),
      );
    }
    for (final instance in sources) {
      final current = store.instances
          .where((item) => item.id == instance.id)
          .firstOrNull;
      await store.save(
        instance.copyWith(config: {...?current?.config, ...instance.config}),
      );
    }
    final existing = downloads.load();
    final initial = existing.length;
    final ids = existing.map((t) => t.id).toSet();
    for (final task in tasks) {
      if (!ids.add(task.id)) continue;
      // Imported records cannot grant access to a former device's files.
      existing.add(
        SourceDownload(
          id: task.id,
          ref: task.ref,
          fileName: task.fileName,
          mimeType: task.mimeType,
          videoSelection: task.videoSelection,
          status: 'paused',
          createdAt: task.createdAt,
        ),
      );
    }
    await downloads.save(existing);
    return existing.length - initial;
  }
}
