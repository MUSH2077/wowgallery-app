import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// The cover is display metadata. Never inject it into [SourceWork.assets]:
/// reading positions, media grants and chapter lengths belong to the pages.
extension WorkCover on SourceWork {
  Map<String, dynamic>? get declaredMangaCover {
    if (type != 'manga') return null;
    final extra = extensions;
    final cover = jsonMap(extra['cover'] ?? data['cover']);
    final id = extra['coverAssetId'] ?? data['coverAssetId'] ?? cover['id'];
    final validId =
        id is String &&
        RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}$').hasMatch(id);
    final pages = assets;
    final match = validId
        ? pages.where((a) => a['id'] == id).firstOrNull
        : null;
    if (match != null) return match;
    final resource = jsonMap(
      cover['thumbnailResource'] ?? data['coverResource'],
    );
    final url = cover['thumbnailUrl'] ?? data['coverUrl'];
    final locator = resource['locator'];
    final hasResource =
        locator is String && locator.isNotEmpty && resource['kind'] is String;
    final hasUrl = url is String && url.startsWith('https://');
    if (hasResource || hasUrl || validId) {
      return {
        'id': validId ? id : 'cover',
        'kind': 'image',
        'purposes': ['preview'],
        if (hasResource) 'thumbnailResource': resource,
        if (hasUrl) 'thumbnailUrl': url,
        for (final k in ['width', 'height'])
          if (cover[k] is num &&
              (cover[k] as num).isFinite &&
              (cover[k] as num) > 0)
            k: cover[k],
      };
    }
    // Older book plugins already use a stable cover ID in their catalog.
    return pages.where((a) => a['id'] == 'cover').firstOrNull;
  }

  Map<String, dynamic>? _cardCover(SourceWork? card) =>
      type == 'manga' &&
          card != null &&
          card.instanceId == instanceId &&
          card.id == id
      ? card.declaredMangaCover
      : null;

  Map<String, dynamic>? detailCover(SourceWork? card) =>
      declaredMangaCover ?? _cardCover(card) ?? assets.firstOrNull;

  /// For library and history metadata only. The reader keeps the original
  /// getWork response and all of its session-scoped media receipts.
  SourceWork forLibrary(SourceWork? card) {
    if (type != 'manga' || declaredMangaCover != null) return this;
    final id = _cardCover(card)?['id'];
    if (id == null) return this;
    return SourceWork.fromJson(instanceId, {
      ...data,
      'extensions': {...extensions, 'coverAssetId': id},
    });
  }

  Map<String, dynamic>? get displayCover =>
      declaredMangaCover ?? assets.firstOrNull;
}
