// Generated UI catalog: 0e79523be87d37752421bd711d0476a5a65db03c0c90ab114ded3e7c6b40a7a5

final _pluginMessageKeys = <String,String>{"来源":"rSource300","名称":"rName347","设置":"rSettings433","搜索":"rSearch465","图库":"rLibrary491","图片":"rImage500","目录":"rDirectory1032","请在来源设置中添加文件夹":"rAddAFolderInSourceSettings1100","手机图库不支持此操作":"rDeviceGalleryDoesNotSupportThisAction1165","授权照片和视频":"rAuthorizePhotos1168","搜索范围":"rSearchScope1176","添加文件夹":"rAddFolder1190","文件夹":"rFolder1253","系统相册":"rSystemAlbums1268","相册":"rAlbums1280","相册名称；选定相册内按已加载分页的文件名查找。指定文件夹仅当前目录，不递归。":"rAlbumNamesFilenamesInLoadedAlbumPages1282","相册名称／所选相册文件名":"rAlbumNamesFilenamesInSelectedAlbum1283","相册与图片":"rAlbumsAndImages1284","照片访问未获授权，可以改用指定文件夹":"rPhotoAccessNotGrantedYouCanChoose1365","指定文件夹":"rSelectedFolders1373","指定文件夹当前目录":"rCurrentDirectoryOfSelectedFolder1374","设备图库":"pluginNameDevice","来源查询":"browseQueryGroup","已加载结果":"browseLoadedGroup","照片":"mediaPhotos","视频":"mediaVideos","文件名":"fileSortName","自然文件名":"fileSortNatural"};
final _pluginMessageTemplates = <String,String>{"rSource300":"来源","rName347":"名称","rSettings433":"设置","rSearch465":"搜索","rLibrary491":"图库","rImage500":"图片","rDirectory1032":"目录","rAddAFolderInSourceSettings1100":"请在来源设置中添加文件夹","rDeviceGalleryDoesNotSupportThisAction1165":"手机图库不支持此操作","rAuthorizePhotos1168":"授权照片和视频","rSearchScope1176":"搜索范围","rAddFolder1190":"添加文件夹","rFolder1253":"文件夹","rSystemAlbums1268":"系统相册","rAlbums1280":"相册","rAlbumNamesFilenamesInLoadedAlbumPages1282":"相册名称；选定相册内按已加载分页的文件名查找。指定文件夹仅当前目录，不递归。","rAlbumNamesFilenamesInSelectedAlbum1283":"相册名称／所选相册文件名","rAlbumsAndImages1284":"相册与图片","rPhotoAccessNotGrantedYouCanChoose1365":"照片访问未获授权，可以改用指定文件夹","rSelectedFolders1373":"指定文件夹","rCurrentDirectoryOfSelectedFolder1374":"指定文件夹当前目录","pluginNameDevice":"设备图库","browseQueryGroup":"来源查询","browseLoadedGroup":"已加载结果","mediaPhotos":"照片","mediaVideos":"视频","fileSortName":"文件名","fileSortNatural":"自然文件名"};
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
  final config = request['config'] ?? {};
  final searchScope = <String, dynamic>{'key':'entry','type':'select','label':'搜索范围','labelKey':'rSearchScope1176','default':'albums',
    'options':[<String, dynamic>{'value':'albums','label':'相册名称／所选相册文件名','labelKey':'rAlbumNamesFilenamesInSelectedAlbum1283'},
      <String, dynamic>{'value':'directories','label':'指定文件夹当前目录','labelKey':'rCurrentDirectoryOfSelectedFolder1374'}]};
  final searchSorts = [for (final sort in sourceDirectoryFileSorts) <String, dynamic>{...sort,'when':<String, dynamic>{'entry':'directories'}}];
  if (op == 'describe') return <String, dynamic>{
    'playback':<String, dynamic>{'containers':['video/mp4','video/webm','video/x-matroska']},
    'search':<String, dynamic>{'defaultEntry':'albums','defaultSelected':false,
      'scope':'相册名称；选定相册内按已加载分页的文件名查找。指定文件夹仅当前目录，不递归。', 'scopeKey':'rAlbumNamesFilenamesInLoadedAlbumPages1282',
      'targets':[<String, dynamic>{'id':'works','label':'相册与图片', 'labelKey':'rAlbumsAndImages1284'}]},
    'operations':['browse','search','getWork','resolveMedia','beginAuth'],
    'entries':[
      <String, dynamic>{'id':'photos','label':'照片','labelKey':'mediaPhotos',
        'layoutPreset':'media_timeline',
        'layoutConfig':<String, dynamic>{'groupBy':'day','columns':4,'allowPinchDensity':true,'edgeToEdge':true,'showDurationBadge':true}},
      <String, dynamic>{'id':'albums','label':'系统相册', 'labelKey':'rSystemAlbums1268',
        'layoutPreset':'album_grid',
        'layoutConfig':<String, dynamic>{'columns':2,'aspectRatio':1.0}},
      <String, dynamic>{'id':'videos','label':'视频','labelKey':'mediaVideos',
        'layoutPreset':'album_grid',
        'layoutConfig':<String, dynamic>{'columns':2,'aspectRatio':1.0}},
      <String, dynamic>{'id':'directories','label':'指定文件夹', 'labelKey':'rSelectedFolders1373',
        'layoutPreset':'directory_browser',
        'layoutConfig':<String, dynamic>{'defaultView':'grid','columns':2}}],
    'navigation':<String, dynamic>{
      'startDestination':'photos',
      'destinations':[
        <String, dynamic>{'id':'photos','scope':'local','label':'照片','labelKey':'mediaPhotos','icon':'gallery','entries':['photos','videos']},
        <String, dynamic>{'id':'albums','scope':'local','label':'相册', 'labelKey':'rAlbums1280','icon':'albums','entries':['albums']},
        <String, dynamic>{'id':'directories','scope':'local','label':'文件夹', 'labelKey':'rFolder1253','icon':'folder','entries':['directories']},
        <String, dynamic>{'id':'settings','label':'设置', 'labelKey':'rSettings433','icon':'settings','kind':'settings'}]},
    'presentation':<String, dynamic>{
      'chrome':<String, dynamic>{'headerStyle':'largeCollapsible','floatingNav':true,'searchBarStyle':'pill'},
      'workDetail':<String, dynamic>{'preset':'photo_inspector'},
      'actionPolicy':<String, dynamic>{'primaryOrder':['host-star','edit','share','host-import']}},
    'auth':<String, dynamic>{'kind':'permission','label':'授权照片和视频', 'labelKey':'rAuthorizePhotos1168'},
    'mediaQualities':['thumbnail', 'original'],
    'settings':[<String, dynamic>{'key':'directoryUri','group':'connection','label':'添加文件夹', 'labelKey':'rAddFolder1190','type':'directory'}],
    'filters':[],
    'browseSpecs':[
      <String, dynamic>{'operation':'browse','entry':'directories','defaults':<String, dynamic>{'sort':'name'},'sorts':sourceDirectoryFileSorts},
      <String, dynamic>{'operation':'search','filters':[searchScope],'defaults':<String, dynamic>{'sort':'name'},'sorts':searchSorts},
      <String, dynamic>{'operation':'search','entry':'directories','filters':[<String, dynamic>{...searchScope,'default':'directories'}],
        'defaults':<String, dynamic>{'sort':'name'},'sorts':searchSorts}],
  };
  if (op == 'beginAuth') {
    final result = await hostCall('media', <String, dynamic>{'action':'permission','mediaType':'visual'});
    if (result['status'] != 'authorized' && result['status'] != 'limited') return <String, dynamic>{'_error':'照片访问未获授权，可以改用指定文件夹', 'messageKey':'rPhotoAccessNotGrantedYouCanChoose1365','code':'permission'};
    return <String, dynamic>{'kind':'completed','status':result['status']};
  }
  if (op == 'resolveMedia') {
    final id = '${args['id'] ?? args['assetId']}';
    if (id.startsWith('content://')) {
      final work = await hostCall('documents', <String, dynamic>{'action':'detail','id':id});
      final asset = work['assets'][0];
      // SAF copies the authorized input stream without resizing.
      return <String, dynamic>{'kind':'document','locator':id,'mimeType':asset['mimeType'],'quality':'original'};
    }
    final work = await hostCall('media', <String, dynamic>{'action':'detail','id':id});
    final asset = work['assets'][0];
    final mime = args['quality'] == 'thumbnail'
      ? 'image/jpeg' : asset['mimeType'];
    // Only thumbnailDataWithSize scales; all other native reads use originFile.
    return <String, dynamic>{'kind':'photo','locator':id,'mimeType':mime,'quality':args['quality']=='thumbnail' ? 'thumbnail' : 'original'};
  }
  if (op == 'getWork') {
    if ('${args['id']}'.startsWith('content://')) {
      final result = await hostCall('documents', <String, dynamic>{'action':'detail','id':args['id']});
      return result;
    }
    final result = await hostCall('media', <String, dynamic>{'action':'detail','id':args['id']});
    return result;
  }
  if (op == 'browse' || op == 'search') {
    if (args['entry'] == 'directories' || args['collection']?.startsWith('content://') == true) {
      final root = config['directoryUri'];
      if (root == null || '$root'.isEmpty) return <String, dynamic>{'items':[],'warning':'请在来源设置中添加文件夹', 'warningKey':'rAddAFolderInSourceSettings1100'};
      return await hostCall('documents', <String, dynamic>{'action':'list','root':root,
        'directory':args['collection'] ?? root,'query':args['query'] ?? '',
        'cursor':args['cursor'],'sort':args['sort'] ?? 'name'});
    }
    if (args['entry'] == 'photos' && args['collection'] == null) {
      return await hostCall('media', <String, dynamic>{'action':'timeline','mediaType':'visual',
        'query':args['query'] ?? '','cursor':args['cursor']});
    }
    return await hostCall('media', <String, dynamic>{'action':args['collection'] == null ? 'albums' : 'list',
      'mediaType':args['entry'] == 'videos' ? 'video' : 'image',
      if (args['entry'] == 'albums' && args['collection'] == null) 'includeCover':true,
      'collection':args['collection'],'query':args['query'] ?? '', 'cursor':args['cursor']});
  }
  return <String, dynamic>{'_error':'手机图库不支持此操作', 'messageKey':'rDeviceGalleryDoesNotSupportThisAction1165','code':'unsupported'};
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
