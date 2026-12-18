import 'dart:convert';
import 'dart:io';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../plugins/creator_library.dart';
import '../plugins/local_favorites.dart';
import '../plugins/source_downloads.dart';
import '../plugins/source_store.dart';
import '../plugins/host_search_preferences.dart';
import 'host_database.dart';

Future<void> migrateHostLibrary(
  HostDatabase database,
  Directory support,
  SourceStore sources,
) async {
  await database.load();
  if (database.read('migration') != null) return;
  final creators = CreatorLibraryStore(
    Directory('${support.path}/creator-library'),
  );
  final favorites = LocalFavoriteStore(
    Directory('${support.path}/local-favorites'),
  );
  await creators.load();
  await favorites.load();
  final downloads = SourceDownloadStore(sources.preferences);
  // Read both historical formats without deleting the recovery source.
  final tasks = downloads.load();
  for (final old in jsonMaps(
    jsonDecode(
      sources.preferences.getString('wowgallery_download_tasks_v1') ?? '[]',
    ),
  )) {
    if (tasks.any((task) => task.id == '${old['id']}')) continue;
    tasks.add(
      SourceDownload(
        id: '${old['id']}',
        ref: AssetRef(
          WorkRef('${old['source']}.default', '${old['workId']}'),
          '${old['assetId']}',
        ),
        fileName: '${old['fileName']}',
        mimeType: '${old['mimeType'] ?? 'image/jpeg'}',
        status: ['completed', 'cancelled'].contains(old['status'])
            ? '${old['status']}'
            : 'paused',
        progress: (old['progress'] as num?)?.toDouble() ?? 0,
        localUri: old['localUri'] as String?,
        createdAt: old['createdAt'] as String?,
      ),
    );
  }
  final data = <String, dynamic>{
    'creators': await creators.file.exists()
        ? jsonDecode(await creators.file.readAsString())
        : {'schemaVersion': 1, 'items': [], 'settings': {}},
    'library': {
      'schemaVersion': 1,
      'categories': favorites.categories,
      'items': favorites.items.reversed.map((v) => v.toJson()).toList(),
    },
    'downloads': tasks
        .map(
          (t) => t.toJson()
            ..['status'] = ['completed', 'cancelled'].contains(t.status)
                ? t.status
                : 'paused',
        )
        .toList(),
  };
  for (final source in sources.instances) {
    final local = jsonMap(
      jsonDecode(
        sources.preferences.getString(
              'wowgallery_gallery_local_v1:${source.id}',
            ) ??
            '{}',
      ),
    );
    data['history:browse:${source.id}'] = jsonMaps(
      local['history'],
    ).take(1000).toList();
    data['history:search:${source.id}'] =
        (source.navigation['searchHistory'] as List? ?? [])
            .cast<String>()
            .toSet()
            .toList();
  }
  data['history:search:host'] = HostSearchPreferences.read(
    sources.preferences,
  ).history;
  final snapshot = File('${support.path}/host-library/migration-v1.json');
  await snapshot.parent.create(recursive: true);
  // Flush before the database commit; recovery never automatically replays it.
  if (!await snapshot.exists()) {
    await snapshot.writeAsString(
      jsonEncode({'version': 1, 'data': data}),
      flush: true,
    );
  }
  await database.writeAll({
    ...data,
    'migration': {
      'version': 1,
      'completedAt': DateTime.now().toUtc().toIso8601String(),
      'creators': creators.items.length,
      'works': favorites.items.length,
      'downloads': tasks.length,
    },
  });
}
