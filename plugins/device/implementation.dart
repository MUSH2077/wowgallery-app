Future<dynamic> sourcePlugin(Map request) async {
  final op = request['operation'];
  final args = request['parameters'] ?? {};
  final config = request['config'] ?? {};
  final searchScope = {'key':'entry','type':'select','label':'搜索范围','labelKey':'rSearchScope1176','default':'albums',
    'options':[{'value':'albums','label':'相册名称／所选相册文件名','labelKey':'rAlbumNamesFilenamesInSelectedAlbum1283'},
      {'value':'directories','label':'指定文件夹当前目录','labelKey':'rCurrentDirectoryOfSelectedFolder1374'}]};
  final searchSorts = [for (final sort in sourceDirectoryFileSorts) {...sort,'when':{'entry':'directories'}}];
  if (op == 'describe') return {
    'playback':{'containers':['video/mp4','video/webm','video/x-matroska']},
    'search':{'defaultEntry':'albums','defaultSelected':false,
      'scope':'相册名称；选定相册内按已加载分页的文件名查找。指定文件夹仅当前目录，不递归。', 'scopeKey':'rAlbumNamesFilenamesInLoadedAlbumPages1282',
      'targets':[{'id':'works','label':'相册与图片', 'labelKey':'rAlbumsAndImages1284'}]},
    'operations':['browse','search','getWork','resolveMedia','beginAuth'],
    'entries':[
      {'id':'photos','label':'照片','labelKey':'mediaPhotos',
        'layoutPreset':'media_timeline',
        'layoutConfig':{'groupBy':'day','columns':4,'allowPinchDensity':true,'edgeToEdge':true,'showDurationBadge':true}},
      {'id':'albums','label':'系统相册', 'labelKey':'rSystemAlbums1268',
        'layoutPreset':'album_grid',
        'layoutConfig':{'columns':2,'aspectRatio':1.0}},
      {'id':'videos','label':'视频','labelKey':'mediaVideos',
        'layoutPreset':'album_grid',
        'layoutConfig':{'columns':2,'aspectRatio':1.0}},
      {'id':'directories','label':'指定文件夹', 'labelKey':'rSelectedFolders1373',
        'layoutPreset':'directory_browser',
        'layoutConfig':{'defaultView':'grid','columns':2}}],
    'navigation':{
      'startDestination':'photos',
      'destinations':[
        {'id':'photos','scope':'local','label':'照片','labelKey':'mediaPhotos','icon':'gallery','entries':['photos','videos']},
        {'id':'albums','scope':'local','label':'相册', 'labelKey':'rAlbums1280','icon':'albums','entries':['albums']},
        {'id':'directories','scope':'local','label':'文件夹', 'labelKey':'rFolder1253','icon':'folder','entries':['directories']},
        {'id':'settings','label':'设置', 'labelKey':'rSettings433','icon':'settings','kind':'settings'}]},
    'presentation':{
      'chrome':{'headerStyle':'largeCollapsible','floatingNav':true,'searchBarStyle':'pill'},
      'workDetail':{'preset':'photo_inspector'},
      'actionPolicy':{'primaryOrder':['host-star','edit','share','host-import']}},
    'auth':{'kind':'permission','label':'授权照片和视频', 'labelKey':'rAuthorizePhotos1168'},
    'mediaQualities':['thumbnail', 'original'],
    'settings':[{'key':'directoryUri','group':'connection','label':'添加文件夹', 'labelKey':'rAddFolder1190','type':'directory'}],
    'filters':[],
    'browseSpecs':[
      {'operation':'browse','entry':'directories','defaults':{'sort':'name'},'sorts':sourceDirectoryFileSorts},
      {'operation':'search','filters':[searchScope],'defaults':{'sort':'name'},'sorts':searchSorts},
      {'operation':'search','entry':'directories','filters':[{...searchScope,'default':'directories'}],
        'defaults':{'sort':'name'},'sorts':searchSorts}],
  };
  if (op == 'beginAuth') {
    final result = await hostCall('media', {'action':'permission','mediaType':'visual'});
    if (result['status'] != 'authorized' && result['status'] != 'limited') return {'_error':'照片访问未获授权，可以改用指定文件夹', 'messageKey':'rPhotoAccessNotGrantedYouCanChoose1365','code':'permission'};
    return {'kind':'completed','status':result['status']};
  }
  if (op == 'resolveMedia') {
    final id = '${args['id'] ?? args['assetId']}';
    if (id.startsWith('content://')) {
      final work = await hostCall('documents', {'action':'detail','id':id});
      final asset = work['assets'][0];
      // SAF copies the authorized input stream without resizing.
      return {'kind':'document','locator':id,'mimeType':asset['mimeType'],'quality':'original'};
    }
    final work = await hostCall('media', {'action':'detail','id':id});
    final asset = work['assets'][0];
    final mime = args['quality'] == 'thumbnail'
      ? 'image/jpeg' : asset['mimeType'];
    // Only thumbnailDataWithSize scales; all other native reads use originFile.
    return {'kind':'photo','locator':id,'mimeType':mime,'quality':args['quality']=='thumbnail' ? 'thumbnail' : 'original'};
  }
  if (op == 'getWork') {
    if ('${args['id']}'.startsWith('content://')) {
      final result = await hostCall('documents', {'action':'detail','id':args['id']});
      return result;
    }
    final result = await hostCall('media', {'action':'detail','id':args['id']});
    return result;
  }
  if (op == 'browse' || op == 'search') {
    if (args['entry'] == 'directories' || args['collection']?.startsWith('content://') == true) {
      final root = config['directoryUri'];
      if (root == null || '$root'.isEmpty) return {'items':[],'warning':'请在来源设置中添加文件夹', 'warningKey':'rAddAFolderInSourceSettings1100'};
      return await hostCall('documents', {'action':'list','root':root,
        'directory':args['collection'] ?? root,'query':args['query'] ?? '',
        'cursor':args['cursor'],'sort':args['sort'] ?? 'name'});
    }
    if (args['entry'] == 'photos' && args['collection'] == null) {
      return await hostCall('media', {'action':'timeline','mediaType':'visual',
        'query':args['query'] ?? '','cursor':args['cursor']});
    }
    return await hostCall('media', {'action':args['collection'] == null ? 'albums' : 'list',
      'mediaType':args['entry'] == 'videos' ? 'video' : 'image',
      if (args['entry'] == 'albums' && args['collection'] == null) 'includeCover':true,
      'collection':args['collection'],'query':args['query'] ?? '', 'cursor':args['cursor']});
  }
  return {'_error':'手机图库不支持此操作', 'messageKey':'rDeviceGalleryDoesNotSupportThisAction1165','code':'unsupported'};
}
