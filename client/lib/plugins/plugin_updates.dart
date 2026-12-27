import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'plugin_repositories.dart';
import 'source_registry.dart';
import 'plugin_packages.dart';

/// Repository checks never install code or grant a new publisher permissions.
Future<List<Map<String, dynamic>>> checkPluginUpdates(
  PluginRepositories repositories,
) async {
  final updates = <Map<String, dynamic>>[];
  final revision = repositories.revision;
  for (final url in repositories.urls) {
    if (revision != repositories.revision) return [];
    try {
      final index = await repositories.fetch(url);
      if (revision != repositories.revision) return [];
      if (!repositories.packages.trusts(index.publisher, index.publicKey)) {
        continue;
      }
      for (final item in index.plugins) {
        final installed = await repositories.packages.inspect('${item['id']}');
        if (installed != null &&
            (installed.manifest.publisher == index.publisher ||
                repositories.packages.canTransfer(
                  installed.manifest.id,
                  index.publisher,
                )) &&
            Version.parse('${item['version']}') >
                Version.parse(installed.manifest.version)) {
          updates.add({
            'id': item['id'],
            'name': item['name'] ?? item['id'],
            'version': item['version'],
          });
        }
      }
    } catch (_) {
      /* Manual checks display repository errors; browsing stays available. */
    }
  }
  return updates;
}

final pluginUpdatesProvider = FutureProvider<List<Map<String, dynamic>>>((
  ref,
) async {
  final registry = await ref.watch(sourceRegistryProvider.future);
  final preferences = registry.packages.preferences;
  final repositories = PluginRepositories(
    registry.packages,
    registry.bridge.http,
  );
  if (!repositories.autoCheck || repositories.urls.isEmpty) return [];
  final revision = repositories.revision;
  const checked = PluginRepositories.checkedKey;
  const cache = PluginRepositories.updatesKey;
  final previous = DateTime.tryParse(preferences.getString(checked) ?? '');
  if (previous != null &&
      DateTime.now().difference(previous) < const Duration(hours: 24)) {
    return jsonMaps(
      jsonDecode(preferences.getString(cache) ?? '[]'),
    ).where((entry) => !registry.packages.blocked('${entry['id']}')).toList();
  }
  final updates = await checkPluginUpdates(repositories);
  // A subscription may have been removed while its response was in flight.
  if (revision != repositories.revision) return [];
  await preferences.setString(cache, jsonEncode(updates));
  if (revision != repositories.revision) return [];
  await preferences.setString(
    checked,
    DateTime.now().toUtc().toIso8601String(),
  );
  return updates;
});
