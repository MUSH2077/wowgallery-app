part of 'source_registry.dart';

const _sourceMediaPermissions = {
  'http': 'http',
  'photo': 'media',
  'document': 'documents',
  'webdav': 'webdav',
  'smb': 'smb',
};

/// Validate the host boundary while retaining SDK defaults and optional fields.
/// Transport grants and URI/directory checks still run at each actual access.
MediaResource _validatedMediaResource(
  Map<String, dynamic> value, {
  required String quality,
}) {
  if (value['kind'] is! String ||
      value['locator'] is! String ||
      (value['locator'] as String).trim().isEmpty ||
      value['mimeType'] != null && value['mimeType'] is! String ||
      value['quality'] != null && value['quality'] is! String) {
    throw const PluginExecutionException('媒体描述无效', code: 'media');
  }
  late final MediaResource resource;
  try {
    resource = MediaResource.fromJson(value);
  } on TypeError {
    throw const PluginExecutionException('媒体描述无效', code: 'media');
  }
  if (!_sourceMediaPermissions.containsKey(resource.kind)) {
    throw const PluginExecutionException('未知文件资源类型', code: 'media');
  }
  if (!SourceMediaItem.fromJson({
        'mimeType': resource.mimeType,
      }).imageSupported &&
      !sourceHostPlayableMimeTypes.contains(resource.mimeType) &&
      !(quality == 'animation' && resource.mimeType == 'application/zip')) {
    throw const PluginExecutionException('此媒体格式暂不支持', code: 'unsupported');
  }
  return resource;
}
