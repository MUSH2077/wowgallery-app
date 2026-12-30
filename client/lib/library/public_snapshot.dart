import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../plugins/work_cover.dart';

/// Public metadata only. Media must always be resolved again through the registry.
Map<String, dynamic> workSnapshot(SourceWork work) => {
  for (final key in [
    'id',
    'title',
    'description',
    'descriptionHtml',
    'titleIsDescription',
    'type',
    'pageCount',
    'rating',
    'isAiGenerated',
    'tags',
    'tagDetails',
    'createdAt',
    'publishedAt',
    'postedAt',
    'timestampKind',
    'viewCount',
    'bookmarkCount',
    'likeCount',
    'stats',
    'width',
    'height',
    'series',
    'mediaKinds',
  ])
    if (work.data.containsKey(key)) key: publicData(work.data[key]),
  if (work.data.containsKey('mediaComplete') || work.assets.isNotEmpty)
    'mediaComplete': work.mediaComplete,
  'creator': publicData(work.creator),
  'assets': [
    for (final asset in work.assets)
      {
        for (final key in [
          'id',
          'type',
          'mimeType',
          'width',
          'height',
          'duration',
          'mediaKind',
          'durationMs',
          'loop',
          'hasAudio',
          'playbackUnavailableReason',
          'page',
          'fileName',
        ])
          if (asset.containsKey(key)) key: publicData(asset[key]),
        if (asset['variants'] is List)
          'variants': [
            for (final variant in jsonMaps(asset['variants']))
              {
                for (final key in [
                  'id',
                  'mimeType',
                  'label',
                  'purposes',
                  'width',
                  'height',
                  'bitRate',
                  'size',
                ])
                  if (variant.containsKey(key)) key: publicData(variant[key]),
              },
          ],
      },
  ],
  'extensions': {
    ...jsonMap(publicData(work.extensions)),
    // Only a stable, opaque identifier survives. Media addresses and request
    // headers are excluded even for separate jacket art.
    if (work.declaredMangaCover?['id'] case final String id
        when RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}$').hasMatch(id))
      'coverAssetId': id,
  },
  if (publicUrl(work.pageUrl) case final String url) 'pageUrl': url,
};

String? publicUrl(String? value) {
  final uri = value == null ? null : Uri.tryParse(value);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery) {
    return null;
  }
  return uri.replace(fragment: '').toString();
}

dynamic publicData(dynamic value, [int depth = 0]) {
  if (depth > 8) return null;
  if (value is Map) {
    return {
      for (final entry in value.entries)
        if (!RegExp(
          r'(token|secret|password|cookie|authorization|header|locator|url|uri|preview|original|thumbnail|avatar|background|cover|animation|signature|api.?key|credential|csrf|bearer|session)',
          caseSensitive: false,
        ).hasMatch('${entry.key}'))
          '${entry.key}': publicData(entry.value, depth + 1),
    };
  }
  if (value is List) {
    return value.take(1000).map((v) => publicData(v, depth + 1)).toList();
  }
  if (value is String) {
    if (value.length > 32768 ||
        RegExp(
          r'^(https?://|file:|content:|data:)',
          caseSensitive: false,
        ).hasMatch(value)) {
      return null;
    }
    return value;
  }
  return value is num || value is bool || value == null ? value : null;
}
