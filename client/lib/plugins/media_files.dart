import 'package:source_plugin_sdk/source_plugin_sdk.dart';

const _imageTypes = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'bmp': 'image/bmp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'avif': 'image/avif',
};

String imageMime(String name) =>
    _imageTypes[name.split('.').last.toLowerCase()] ?? 'image/jpeg';

String fileImageMime(String name, Object? declared) =>
    _imageTypes.values.contains(declared) ? '$declared' : imageMime(name);

/// Native document metadata uses the host vocabulary; signed sources retain
/// their own declared containers and the shared source-file vocabulary.
Map<String, dynamic> documentMediaAsset(
  Map<String, dynamic> asset,
  String name,
) {
  final mime = sourceHostFileMime(name);
  if (mime == 'application/octet-stream') return asset;
  return {
    ...asset,
    'id': '${asset['id']}',
    'fileName': name,
    'mimeType': mime,
    if (sourceHostPlayableMimeTypes.contains(mime))
      'variants': [
        {
          'id': 'original',
          'mimeType': mime,
          'purposes': ['playback', 'download'],
        },
      ],
  };
}

String mediaExtension(String mime) =>
    const {
      'application/zip': 'zip',
      'video/mp4': 'mp4',
      'video/webm': 'webm',
      'video/x-matroska': 'mkv',
    }[mime] ??
    _imageTypes.entries
        .firstWhere(
          (item) => item.value == mime,
          orElse: () => const MapEntry('bin', 'application/octet-stream'),
        )
        .key;

Map<String, dynamic>? downloadOriginForPhoto(
  List<Map<String, dynamic>> records,
  String photoId,
) => downloadOrigins(records)[photoId];

Map<String, Map<String, dynamic>> downloadOrigins(
  List<Map<String, dynamic>> records,
) {
  final origins = <String, Map<String, dynamic>>{};
  for (final value in records) {
    final uri = Uri.tryParse('${value['localUri'] ?? ''}');
    if (value['status'] == 'completed' &&
        uri?.authority == 'media' &&
        (uri!.path.contains('/images/') || uri.path.contains('/video/')) &&
        uri.pathSegments.isNotEmpty) {
      final ref = jsonMap(value['ref']);
      if (ref['instanceId'] is String && ref['workId'] is String) {
        origins[uri.pathSegments.last] = {
          'instanceId': ref['instanceId'],
          'id': ref['workId'],
        };
      }
    }
  }
  return origins;
}
