Future<dynamic> sourcePlugin(Map request) async {
  final op = request['operation'];
  final args = request['parameters'] ?? {};
  if (op == 'describe') return {
    'playback':{'containers':['video/mp4','video/webm']},
    'search':{'defaultEntry':'home','defaultSelected':false,'requiredConfig':['host','share'],
      'scope':'当前共享目录的图片文件名，不递归扫描；子目录可进入后继续搜索', 'scopeKey':'rImageFilenamesInTheCurrentSharedDirectory847',
      'targets':[{'id':'works','label':'图片文件', 'labelKey':'rImageFiles1211'}]},
    'navigation':{'destinations':[
      {'id':'files','label':'共享目录', 'labelKey':'rSharedDirectory918','icon':'folder','entries':['home']},
      {'id':'settings','label':'设置', 'labelKey':'rSettings433','icon':'settings','kind':'settings'}]},
    'operations':['browse','search','getWork','resolveMedia'],
    'entries':[{'id':'home','label':'共享目录', 'labelKey':'rSharedDirectory918',
      'layoutPreset':'directory_browser','layoutConfig':{'defaultView':'grid','columns':2}}],
    'presentation':{
      'chrome':{'headerStyle':'largeCollapsible','floatingNav':true,'searchBarStyle':'pill'},
      'workDetail':{'preset':'photo_inspector'},
      'actionPolicy':{'primaryOrder':['host-star','download','share','host-import']}},
    'auth':{'kind':'form','label':'配置共享', 'labelKey':'rConfigureShare1049'},
    'mediaQualities':['original'],
    'browseSpecs':[
      {'operation':'browse','defaults':{'sort':'name'},'sorts':sourceDirectoryFileSorts},
      {'operation':'search','defaults':{'sort':'name'},'sorts':sourceDirectoryFileSorts}],
    'settings':[{'key':'host','group':'connection','label':'服务器地址', 'labelKey':'rServerAddress902'},{'key':'share','group':'connection','label':'共享名称', 'labelKey':'rShareName917'},
      {'key':'username','group':'account','label':'用户名', 'labelKey':'rUsername1323','secret':true},
      {'key':'password','group':'account','label':'密码', 'labelKey':'rPassword1019','secret':true}, {'key':'domain','group':'connection','label':'域', 'labelKey':'rDomain1326'},
      {'key':'rootPath','group':'connection','label':'根目录', 'labelKey':'rRootDirectory912','default':'/'},
      {'key':'seal','group':'connection','label':'要求 SMB3 加密', 'labelKey':'rRequireSmbEncryption1294','type':'boolean'},
      {'key':'signing','group':'connection','label':'要求签名', 'labelKey':'rRequireSigning1295','type':'boolean','default':true}],
  };
  final id = '${args['id'] ?? args['assetId']}';
  final name = id.split('/').last;
  final mime = sourceMediaFileMime(name);
  // The transport reads the authorized file; no scaled variant is generated.
  if (op == 'resolveMedia') return {'kind':'smb','locator':id,'mimeType':mime,'quality':'original'};
  if (op == 'getWork') return {'id':args['id'],'title':'${args['id']}'.split('/').last,
    'assets':[sourceMediaFileAsset(id,name)],'tags':[]};
  if (op == 'browse' || op == 'search') return await hostCall('smb', {'action':'list',
    'path':args['collection'] ?? request['config']?['rootPath'] ?? '/',
    'query':args['query'] ?? '', 'cursor':args['cursor'],'sort':args['sort'] ?? 'name'});
  return {'_error':'SMB 不支持此操作', 'messageKey':'rSmbDoesNotSupportThisAction1469','code':'unsupported'};
}
