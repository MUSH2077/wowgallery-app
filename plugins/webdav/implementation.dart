Future<dynamic> sourcePlugin(Map request) async {
  final op = request['operation'];
  final args = request['parameters'] ?? {};
  if (op == 'describe') return {
    'playback':{'containers':['video/mp4','video/webm']},
    'search':{'defaultEntry':'home','defaultSelected':false,'requiredConfig':['baseUrl'],
      'scope':'当前目录的图片文件名，不递归扫描；子目录可进入后继续搜索', 'scopeKey':'rImageFilenamesInTheCurrentDirectoryNo851',
      'targets':[{'id':'works','label':'图片文件', 'labelKey':'rImageFiles1211'}]},
    'navigation':{'destinations':[
      {'id':'files','label':'目录', 'labelKey':'rDirectory1032','icon':'folder','entries':['home']},
      {'id':'settings','label':'设置', 'labelKey':'rSettings433','icon':'settings','kind':'settings'}]},
    'operations':['browse','search','getWork','resolveMedia'],
    'entries':[{'id':'home','label':'目录', 'labelKey':'rDirectory1032',
      'layoutPreset':'directory_browser','layoutConfig':{'defaultView':'grid','columns':2}}],
    'presentation':{
      'chrome':{'headerStyle':'largeCollapsible','floatingNav':true,'searchBarStyle':'pill'},
      'workDetail':{'preset':'photo_inspector'},
      'actionPolicy':{'primaryOrder':['host-star','download','share','host-import']}},
    'auth':{'kind':'form','label':'配置连接', 'labelKey':'rConfigureConnection1051'},
    'mediaQualities':['original'],
    'browseSpecs':[
      {'operation':'browse','defaults':{'sort':'name'},'sorts':sourceDirectoryFileSorts},
      {'operation':'search','defaults':{'sort':'name'},'sorts':sourceDirectoryFileSorts}],
    'settings':[{'key':'baseUrl','group':'connection','label':'WebDAV 地址', 'labelKey':'rWebdavUrl1472'},
      {'key':'username','group':'account','label':'用户名', 'labelKey':'rUsername1323','secret':true},
      {'key':'password','group':'account','label':'密码', 'labelKey':'rPassword1019','secret':true},
      {'key':'rootPath','group':'connection','label':'根目录', 'labelKey':'rRootDirectory912','default':'/'},
      {'key':'authType','group':'connection','label':'认证', 'labelKey':'rAuthentication1114','type':'select','default':'basic',
        'options':[{'value':'basic','label':'Basic'},{'value':'digest','label':'Digest'}]}],
  };
  final id = '${args['id'] ?? args['assetId']}';
  final name = id.split('/').last;
  final mime = sourceMediaFileMime(name);
  // The transport reads the authorized file; no scaled variant is generated.
  if (op == 'resolveMedia') return {'kind':'webdav','locator':id,'mimeType':mime,'quality':'original'};
  if (op == 'getWork') return {'id':args['id'],'title':'${args['id']}'.split('/').last,
    'assets':[sourceMediaFileAsset(id,name)],'tags':[]};
  if (op == 'browse' || op == 'search') {
    final response = await hostCall('webdav', {'action':'list',
      'path':args['collection'] ?? request['config']?['rootPath'] ?? '/',
      'query':args['query'] ?? '', 'cursor':args['cursor'],'sort':args['sort'] ?? 'name'});
    return response;
  }
  return {'_error':'WebDAV 不支持此操作', 'messageKey':'rWebdavDoesNotSupportThisAction1471','code':'unsupported'};
}
