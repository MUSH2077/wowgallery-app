part of 'source_registry.dart';

// Optional scheduling hints from a validated, policy-projected description.
// They confer no capabilities. Old packages keep the original scheduling.
typedef _ImageOptions = ({bool reuse, bool parallel, int? visible});
final _imageOptions = Expando<_ImageOptions>();

void _registerImageOptions(SourceDescription value, Map<String, dynamic> raw) {
  final hints = raw['performance'];
  if (hints is! Map) return;
  final visible = hints['visibleThumbnails'];
  _imageOptions[value] = (
    reuse: hints['reuseImagePreviews'] == true,
    parallel: hints['parallelCreatorWorks'] == true,
    visible: visible is int && visible >= 2 && visible <= 4 ? visible : null,
  );
}

extension SourceImageOptions on SourceDescription {
  bool get reuseImagePreviews =>
      _imageOptions[this]?.reuse == true &&
      capabilities.supports('resolveMedia') &&
      capabilities.supports('getWork');
  bool get parallelCreatorWorks => _imageOptions[this]?.parallel == true;
  int? get visibleThumbnails => _imageOptions[this]?.visible;
}

const _previewListOperations = {
  'browse',
  'search',
  'creatorWorks',
  'creatorBookmarks',
  'related',
};

/// Only the host can create a list cover. A detached cover is not a detail
/// response, even when the list supplies a full-resolution preview.
final class _PreviewCover extends SourceWork {
  _PreviewCover(super.instanceId, super.json) : super.fromJson();
}

/// Hold only the cover of recent live list results, never page content.
/// The existing receipt handles expiry, instance changes, package activation,
/// execution context and tampering, just like an admitted detail resource.
class _PreviewCards {
  _PreviewCards(this.cache);
  final _SourceMediaCache cache;
  final _covers = <(String, String, String), SourceWork>{};

  void clear([String? instance]) {
    _covers.removeWhere((key, _) => instance == null || key.$1 == instance);
  }

  void accept(
    String instance,
    SourcePackage source,
    Map<String, dynamic> result,
  ) {
    final rows = result['items'];
    if (rows is! List) return;
    final context = cache._source._contexts.executionContext(instance, source);
    for (final row in rows.take(100)) {
      if (row is! Map || row['mediaComplete'] == false) continue;
      final id = row['id'];
      final assets = row['assets'];
      if (id is! String || assets is! List || assets.isEmpty) continue;
      final asset = assets.first;
      if (asset is! Map ||
          asset['kind'] != 'image' ||
          asset.containsKey('purposes')) {
        continue;
      }
      final assetId = asset['id'];
      final thumb = asset['thumbnailResource'];
      if (assetId is! String ||
          thumb is! Map ||
          thumb['kind'] != 'http' ||
          id.length > 256 ||
          assetId.length > 256) {
        continue;
      }
      final key = (instance, id, assetId);
      _covers.remove(key);
      // Only carry the thumbnail's referrer to a same-origin preview.
      // Never transfer cookies or other arbitrary headers between resources.
      final locator = thumb['locator'];
      if (locator is! String || locator.length > 4096) continue;
      final origin = Uri.tryParse(locator);
      if (origin == null || origin.scheme != 'https' || origin.host.isEmpty) {
        continue;
      }
      final headers = thumb['headers'];
      final referer = headers is Map ? headers['Referer'] : null;
      if (referer is String && referer.length > 2048) continue;
      final variants = <Map<String, dynamic>>[];
      for (final quality in ['large', 'original']) {
        final url = asset['${quality}Url'];
        if (url is! String || url.length > 4096) continue;
        final uri = Uri.tryParse(url);
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.userInfo.isNotEmpty ||
            uri.host != origin.host ||
            uri.port != origin.port) {
          continue;
        }
        variants.add({
          'id': quality,
          'quality': quality,
          'resource': {
            'kind': 'http',
            'locator': url,
            'mimeType': thumb['mimeType'],
            'headers': <String, dynamic>{
              if (referer is String) 'Referer': referer,
            },
          },
        });
      }
      if (variants.isEmpty) continue;
      final work = _PreviewCover(instance, {
        'id': id,
        'assets': [
          {'id': assetId, 'kind': 'image', 'variants': variants},
        ],
      });
      cache.acceptWork(work, context);
      if (!cache.hasAcceptedWork(work)) continue;
      if (_covers.length >= 128) _covers.remove(_covers.keys.first);
      _covers[key] = work;
    }
  }

  SourceWork? lookup(SourceWork work) {
    final asset = work.assets.firstOrNull;
    if (asset == null || !work.mediaComplete) return null;
    final cover = _covers[(work.instanceId, work.id, asset['id'])];
    if (cover == null || !cache.hasAcceptedWork(cover)) return null;
    // A stale snapshot of a different version must not pick up new bytes.
    for (final variant in jsonMaps(cover.assets.first['variants'])) {
      if (asset['${variant['quality']}Url'] !=
          jsonMap(variant['resource'])['locator']) {
        return null;
      }
    }
    return cover;
  }
}
