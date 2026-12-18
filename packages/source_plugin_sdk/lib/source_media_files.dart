/// Shared image and video metadata for independently signed file sources.
const sourceDirectoryFileSorts = [
  {
    'value': 'name',
    'reverse': 'name_desc',
    'label': '文件名',
    'labelKey': 'fileSortName',
    'preferenceKey': 'directoryFilename',
  },
  {
    'value': 'natural',
    'reverse': 'natural_desc',
    'label': '自然文件名',
    'labelKey': 'fileSortNatural',
    'preferenceKey': 'directoryFilename',
  },
];

const sourceMediaFileTypes = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'bmp': 'image/bmp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'avif': 'image/avif',
  'mp4': 'video/mp4',
  'webm': 'video/webm',
};
String sourceMediaFileMime(String name) =>
    sourceMediaFileTypes[name.split('.').last.toLowerCase()] ??
    'application/octet-stream';
bool sourceMediaFileSupported(String name) =>
    sourceMediaFileMime(name) != 'application/octet-stream';

const sourcePlayableMimeTypes = {'video/mp4', 'video/webm'};
Map<String, dynamic> sourceMediaFileAsset(String id, String name) {
  final mime = sourceMediaFileMime(name);
  return {
    'id': id,
    'fileName': name,
    'mimeType': mime,
    if (sourcePlayableMimeTypes.contains(mime))
      'variants': [
        {
          'id': 'original',
          'mimeType': mime,
          'purposes': ['playback', 'download'],
        },
      ],
  };
}
