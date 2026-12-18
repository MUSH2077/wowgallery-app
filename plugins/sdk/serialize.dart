Map<String, dynamic> creatorJson(RemoteCreator value) => {
  'id': value.id, 'name': value.name, 'displayName': value.displayName,
  'identity':{'namespace':value.source.id,'id':value.id,'verified':value.raw!=null && value.raw!.isNotEmpty && value.raw!['fallback']!=true},
  'lookupKey':value.sourceAccounts.isEmpty ? value.id : value.sourceAccounts.first.effectiveWorksLookupKey,
  'description': value.description, 'avatarUrl': value.avatarUrl,
  'avatarResource':value.avatarUrl == null ? null : {'kind':'http','locator':value.avatarUrl,'headers':mediaHeaders()},
  'backgroundUrl': value.backgroundUrl, 'backgroundResource':value.backgroundUrl == null ? null : {'kind':'http','locator':value.backgroundUrl,'headers':mediaHeaders()}, 'profileUrl': value.profileUrl,
  'isFollowed': value.isFollowed, 'totalWorks': value.totalWorks,
  'totalManga': value.totalManga, 'totalBookmarks': value.totalBookmarks,
  'totalFollowing': value.totalFollowing, 'canonicalKey': value.canonicalKey,
  'accounts': value.sourceAccounts.map((account) => {
    'sourceId': account.source.id, 'id': account.id, 'name': account.label,
    'lookupKey': account.effectiveWorksLookupKey, 'url': account.url,
  }).toList(),
};
String mediaMime(String? value) => value == null || value == 'jpg' || value == 'jpeg' ? 'image/jpeg' : value.contains('/') ? value : 'image/$value';
Map<String, dynamic> assetJson(RemoteAsset value) => {
  'id': value.id, 'previewUrl': value.previewUrl, 'originalUrl': value.originalUrl,
  'width': value.width, 'height': value.height, 'mimeType': mediaMime(value.mimeType),
  'kind': value.kind, 'mediumUrl': value.mediumUrl, 'largeUrl': value.largeUrl,
  'thumbnailResource':{'kind':'http','locator':value.urlFor(RemotePreviewQuality.medium),
    'headers':mediaHeaders(),'mimeType':mediaMime(value.thumbnailMimeType ?? value.mimeType)},
};
Map<String, dynamic> workJson(RemoteWork value) => {
  'id': value.id, 'title': value.title, 'pageUrl': value.pageUrl,
  'type':value.raw['type'] ?? 'image', 'pageCount':value.raw['page_count'] ?? value.assets.length,
  'description': value.description, 'postedAt': value.postedAt,
  if(value.raw['timestampKind']!=null) 'timestampKind':value.raw['timestampKind'],
  'isFavorite': value.isFavorite, 'rating': value.rating,
  'isAiGenerated': value.isAiGenerated, 'totalComments': value.totalComments,
  'creator': value.creator == null ? null : creatorJson(value.creator!),
  'assets': value.assets.map(assetJson).toList(),
  'tags': value.tags.map((tag) => {'name': tag.name, 'category': tag.category, 'translatedName':tag.translatedName}).toList(),
  'stats': value.stats == null ? {} : {'likes': value.stats!.likes,
    'bookmarks': value.stats!.bookmarks, 'views': value.stats!.views,
    'reposts': value.stats!.reposts, 'replies': value.stats!.replies},
  'series': value.series == null ? null : {'id': value.series!.id, 'title': value.series!.title},
  'animation': value.animation == null ? null : {
    'assetId':'animation',
    'archiveUrl': value.animation!.archiveUrl,
    'resource':{'kind':'http','locator':value.animation!.archiveUrl,'headers':mediaHeaders()},
    'frames': value.animation!.frames.map((frame) => {
      'file': frame.file, 'delayMs': frame.delayMs}).toList()},
};
Map<String, dynamic> cursorJson(RemotePageCursor value) => {
  'page': value.page, 'nextPage': value.nextPage, 'raw': value.raw};
Map<String, dynamic> pageJson(RemoteSearchPage value) => {
  'items': value.items.map(workJson).toList(),
  'cursor': value.cursor.hasMore ? cursorJson(value.cursor) : null,
  'warning': value.warning};
Map<String, dynamic> commentJson(RemoteComment value) => {
  'id': value.id, 'text': value.text, 'postedAt': value.postedAt,
  'hasReplies': value.hasReplies, 'stampUrl': value.stampUrl,
  'stampResource':value.stampUrl == null ? null : {'kind':'http','locator':value.stampUrl,'headers':mediaHeaders()},
  'author': value.author == null ? null : {
    'id': value.author!.id, 'name': value.author!.name, 'avatarUrl': value.author!.avatarUrl,
    'avatarResource':value.author!.avatarUrl == null ? null : {'kind':'http','locator':value.author!.avatarUrl,'headers':mediaHeaders()}},
  'parent': value.parent == null ? null : commentJson(value.parent!),
};
