// Generated UI catalog: 2399f5a8f792c43a934f4ecbf3a102cdb33d78672272e06571f8ef1942a954ab

final _pluginMessageKeys = <String,String>{"名称":"rName347","设置":"rSettings433","搜索":"rSearch465","图片":"rImage500","当前目录的媒体文件名，不递归扫描；子目录可进入后继续搜索":"rImageFilenamesInTheCurrentSharedDirectory847","服务器地址":"rServerAddress902","根目录":"rRootDirectory912","共享名称":"rShareName917","共享目录":"rSharedDirectory918","继续":"rContinue948","密码":"rPassword1019","目录":"rDirectory1032","配置共享":"rConfigureShare1049","媒体文件":"rImageFiles1211","要求 SMB3 加密":"rRequireSmbEncryption1294","要求签名":"rRequireSigning1295","用户名":"rUsername1323","域":"rDomain1326","SMB 不支持此操作":"rSmbDoesNotSupportThisAction1469","来源查询":"browseQueryGroup","已加载结果":"browseLoadedGroup","文件名":"fileSortName","自然文件名":"fileSortNatural"};
final _pluginMessageTemplates = <String,String>{"rName347":"名称","rSettings433":"设置","rSearch465":"搜索","rImage500":"图片","rImageFilenamesInTheCurrentSharedDirectory847":"当前目录的媒体文件名，不递归扫描；子目录可进入后继续搜索","rServerAddress902":"服务器地址","rRootDirectory912":"根目录","rShareName917":"共享名称","rSharedDirectory918":"共享目录","rContinue948":"继续","rPassword1019":"密码","rDirectory1032":"目录","rConfigureShare1049":"配置共享","rImageFiles1211":"媒体文件","rRequireSmbEncryption1294":"要求 SMB3 加密","rRequireSigning1295":"要求签名","rUsername1323":"用户名","rDomain1326":"域","rSmbDoesNotSupportThisAction1469":"SMB 不支持此操作","browseQueryGroup":"来源查询","browseLoadedGroup":"已加载结果","fileSortName":"文件名","fileSortNatural":"自然文件名"};
// Tables are generated from this plugin's authored catalog, never a shared lexicon.
String? pluginTextKey(String value) => _pluginMessageKeys[value];

String pluginTextFallback(String key, [Map<String, dynamic> args = const {}]) {
  final template = _pluginMessageTemplates[key] ?? key;
  return template.replaceAllMapped(
    RegExp(r'\{([a-zA-Z]\w*)\}'),
    (match) => '${args[match[1]] ?? match[0]}',
  );
}

/// Shared image and video metadata for independently signed file sources.
const sourceDirectoryFileSorts = [
  <String, dynamic>{
    'value': 'name',
    'reverse': 'name_desc',
    'label': '文件名',
    'labelKey': 'fileSortName',
    'preferenceKey': 'directoryFilename',
  },
  <String, dynamic>{
    'value': 'natural',
    'reverse': 'natural_desc',
    'label': '自然文件名',
    'labelKey': 'fileSortNatural',
    'preferenceKey': 'directoryFilename',
  },
];

const sourceMediaFileTypes = <String, dynamic>{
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
  return <String, dynamic>{
    'id': id,
    'fileName': name,
    'mimeType': mime,
    if (sourcePlayableMimeTypes.contains(mime))
      'variants': [
        <String, dynamic>{
          'id': 'original',
          'mimeType': mime,
          'purposes': ['playback', 'download'],
        },
      ],
  };
}

Future<dynamic> _sourcePlugin(Map request) async {
  final op = request['operation'];
  final args = request['parameters'] ?? {};
  if (op == 'describe') return <String, dynamic>{
    'playback':<String, dynamic>{'containers':['video/mp4','video/webm']},
    'search':<String, dynamic>{'defaultEntry':'home','defaultSelected':false,'requiredConfig':['host','share'],
      'scope':'当前共享目录的图片文件名，不递归扫描；子目录可进入后继续搜索', 'scopeKey':'rImageFilenamesInTheCurrentSharedDirectory847',
      'targets':[<String, dynamic>{'id':'works','label':'图片文件', 'labelKey':'rImageFiles1211'}]},
    'navigation':<String, dynamic>{'destinations':[
      <String, dynamic>{'id':'files','label':'共享目录', 'labelKey':'rSharedDirectory918','icon':'folder','entries':['home']},
      <String, dynamic>{'id':'settings','label':'设置', 'labelKey':'rSettings433','icon':'settings','kind':'settings'}]},
    'operations':['browse','search','getWork','resolveMedia'],
    'entries':[<String, dynamic>{'id':'home','label':'共享目录', 'labelKey':'rSharedDirectory918',
      'layoutPreset':'directory_browser','layoutConfig':<String, dynamic>{'defaultView':'grid','columns':2}}],
    'presentation':<String, dynamic>{
      'chrome':<String, dynamic>{'headerStyle':'largeCollapsible','floatingNav':true,'searchBarStyle':'pill'},
      'workDetail':<String, dynamic>{'preset':'photo_inspector'},
      'actionPolicy':<String, dynamic>{'primaryOrder':['host-star','download','share','host-import']}},
    'auth':<String, dynamic>{'kind':'form','label':'配置共享', 'labelKey':'rConfigureShare1049'},
    'mediaQualities':['original'],
    'browseSpecs':[
      <String, dynamic>{'operation':'browse','defaults':<String, dynamic>{'sort':'name'},'sorts':sourceDirectoryFileSorts},
      <String, dynamic>{'operation':'search','defaults':<String, dynamic>{'sort':'name'},'sorts':sourceDirectoryFileSorts}],
    'settings':[<String, dynamic>{'key':'host','group':'connection','label':'服务器地址', 'labelKey':'rServerAddress902'},<String, dynamic>{'key':'share','group':'connection','label':'共享名称', 'labelKey':'rShareName917'},
      <String, dynamic>{'key':'username','group':'account','label':'用户名', 'labelKey':'rUsername1323','secret':true},
      <String, dynamic>{'key':'password','group':'account','label':'密码', 'labelKey':'rPassword1019','secret':true}, <String, dynamic>{'key':'domain','group':'connection','label':'域', 'labelKey':'rDomain1326'},
      <String, dynamic>{'key':'rootPath','group':'connection','label':'根目录', 'labelKey':'rRootDirectory912','default':'/'},
      <String, dynamic>{'key':'seal','group':'connection','label':'要求 SMB3 加密', 'labelKey':'rRequireSmbEncryption1294','type':'boolean'},
      <String, dynamic>{'key':'signing','group':'connection','label':'要求签名', 'labelKey':'rRequireSigning1295','type':'boolean','default':true}],
  };
  final id = '${args['id'] ?? args['assetId']}';
  final name = id.split('/').last;
  final mime = sourceMediaFileMime(name);
  // The transport reads the authorized file; no scaled variant is generated.
  if (op == 'resolveMedia') return <String, dynamic>{'kind':'smb','locator':id,'mimeType':mime,'quality':'original'};
  if (op == 'getWork') return <String, dynamic>{'id':args['id'],'title':'${args['id']}'.split('/').last,
    'assets':[sourceMediaFileAsset(id,name)],'tags':[]};
  if (op == 'browse' || op == 'search') return await hostCall('smb', <String, dynamic>{'action':'list',
    'path':args['collection'] ?? request['config']?['rootPath'] ?? '/',
    'query':args['query'] ?? '', 'cursor':args['cursor'],'sort':args['sort'] ?? 'name'});
  return <String, dynamic>{'_error':'SMB 不支持此操作', 'messageKey':'rSmbDoesNotSupportThisAction1469','code':'unsupported'};
}

// Presentation only. Leaf keys, values, conditions and query execution stay
// with the source. Sources without filter declarations gain no new conditions.
dynamic groupedPluginDescription(dynamic value) {
  if (value is! Map) return value;
  final result = <String, dynamic>{...value};
  List grouped(dynamic raw) {
    if (raw is! List || raw.isEmpty) return raw is List ? raw : [];
    if (raw.any((field) => field is Map && field['type'] == 'group')) return raw;
    final remote = [], loaded = [];
    for (final field in raw) {
      if (field is Map && field['scope'] == 'loaded') {
        loaded.add(field);
      } else {
        remote.add(field);
      }
    }
    return [
      if (remote.isNotEmpty) <String, dynamic>{
        'type': 'group', 'label': pluginTextFallback('browseQueryGroup'),
        'labelKey': 'browseQueryGroup', 'children': remote,
      },
      if (loaded.isNotEmpty) <String, dynamic>{
        'type': 'group', 'label': pluginTextFallback('browseLoadedGroup'),
        'labelKey': 'browseLoadedGroup', 'children': loaded,
      },
    ];
  }
  if (result.containsKey('filters')) result['filters'] = grouped(result['filters']);
  if (result['browseSpecs'] is List) {
    result['browseSpecs'] = [for (final spec in result['browseSpecs'])
      spec is Map ? <String, dynamic>{...spec,
        if (spec.containsKey('filters')) 'filters': grouped(spec['filters']),
      } : spec];
  }
  return result;
}

Future<dynamic> sourcePlugin(Map request) async {
  final value = await _sourcePlugin(request);
  return request['operation'] == 'describe' ? groupedPluginDescription(value) : value;
}
