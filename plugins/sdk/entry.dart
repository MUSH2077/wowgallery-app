Future<dynamic> sourcePlugin(Map request) async {
  try { return await dispatchPlugin(request); }
  on RemoteSourceException catch (error) {
    return {'_error': error.message, 'status': error.statusCode,
      'messageKey':error.messageKey, 'messageArgs':error.messageArgs,
      'code': error.statusCode == 401 ? 'auth' :
        error.statusCode == 403 ? 'permission' :
        error.statusCode == 429 ? 'rate_limit' : 'source'};
  }
}

Future<dynamic> dispatchPlugin(Map request) async {
  final operation = '${request['operation']}';
  final extra = await pluginExtra(request);
  if (extra != null) return extra;
  final adapter = createAdapter();
  if (operation == 'describe') return pluginDescription();
  final values = await hostCall('credentials', {});
  final credentials = RemoteCredentials(
    danbooruUsername: values['username'], danbooruApiKey: values['apiKey'],
    pixivAccessToken: values['accessToken'], pixivRefreshToken: values['refreshToken'],
    pixivAccessTokenExpiresAt: DateTime.tryParse('${values['expiresAt'] ?? ''}'),
    pixivUserId: values['userId'], pixivName: values['accountName'],
    xBearerToken: values['bearerToken'], xCostAcknowledged: values['costAcknowledged'] == 'true');
  final auth = pluginDescription()['auth'] ?? {};
  for (final field in auth['requiredFields'] ?? []) {
    if ('${values[field] ?? ''}'.isEmpty) return {'_error':pluginTextFallback('rSignInToThisSourceFirst1087'), 'messageKey':'rSignInToThisSourceFirst1087','code':'auth'};
  }
  final parameters = request['parameters'] ?? {};
  final config = request['config'] ?? {};
  final rawCursor = parameters['cursor'];
  final cursor = rawCursor is Map ? RemotePageCursor(
    page: rawCursor['page'] ?? 1, nextPage: rawCursor['nextPage'], raw: rawCursor['raw']) : null;
  final restricted = parameters['includeRestricted'] == true;
  final private = parameters['private'] == true || config['privateBookmark'] == true;
  final id = '${parameters['id'] ?? ''}';
  if (operation == 'browse' || operation == 'search') {
      final entry = '${parameters['entry'] ?? 'home'}';
      RemoteSearchPage result;
      if (operation == 'search') {
        result = await adapter.search(query: '${parameters['query'] ?? ''}', credentials: credentials,
          cursor: cursor, includeNsfw: restricted,
          target: RemoteSearchTarget.values.firstWhere((value) => value.apiValue == parameters['target'],
            orElse: () => RemoteSearchTarget.partialTags));
      } else if (entry == 'following') {
        result = await adapter.followingFeed(credentials: credentials, cursor: cursor, includeNsfw: restricted);
      } else if (entry == 'ranking') {
        result = await adapter.ranking(credentials: credentials, cursor: cursor, includeNsfw: restricted,
          mode: RemoteRankingMode.values.firstWhere((value) => value.apiValue == (parameters['ranking'] ?? config['rankingMode']) || value.name == (parameters['ranking'] ?? config['rankingMode']),
            orElse: () => RemoteRankingMode.daily), date: DateTime.tryParse('${parameters['date'] ?? ''}'));
      } else if (entry == 'favorites') {
        result = await adapter.bookmarks(credentials: credentials, cursor: cursor, private: private);
      } else {
        result = await adapter.homeFeed(credentials: credentials, cursor: cursor, includeNsfw: restricted);
      }
      return pageJson(result);
  }
  if (operation == 'getWork') { final result = await adapter.getWork(id: id, credentials: credentials); return workJson(result); }
  if (operation == 'resolveMedia') {
      final work = await adapter.getWork(id: '${parameters['workId']}', credentials: credentials);
      if (work.animation != null && (id == 'animation' || id == '${work.id}-ugoira')) {
        return {'kind':'http','locator':work.animation!.archiveUrl,
          'mimeType':'application/zip','headers':mediaHeaders()};
      }
      final matches = work.assets.where((value) => value.id == id).toList();
      if (matches.isEmpty) return {'_error':pluginTextFallback('rWorkDoesNotContainThisMediaResource1395'), 'messageKey':'rWorkDoesNotContainThisMediaResource1395','code':'media'};
      final asset = matches.first;
      final quality = parameters['quality'] == 'thumbnail' ? 'medium' : '${parameters['quality'] ?? 'original'}';
      return {'kind': 'http', 'locator': asset.urlFor(RemotePreviewQuality.values.firstWhere(
          (value) => value.name == quality, orElse: () => RemotePreviewQuality.original)),
        'mimeType': mediaMime(asset.mimeType), 'headers': mediaHeaders()};
  }
  if (operation == 'favorite') {
      await adapter.setFavorite(workId: id, favorite: parameters['value'] == true,
        credentials: credentials, private: private); return {'ok': true};
  }
  if (operation == 'creator') { final result = await adapter.creatorDetail(id: id, credentials: credentials); return creatorJson(result); }
  if (operation == 'creatorWorks') { final result = await adapter.creatorWorks(creatorId: id,
      credentials: credentials, cursor: cursor, includeNsfw: restricted,
      type: parameters['type'] == 'manga' ? RemoteWorkTypeFilter.manga : RemoteWorkTypeFilter.illustration); return pageJson(result); }
  if (operation == 'creatorBookmarks') { final result = await adapter.creatorBookmarks(creatorId: id,
      credentials: credentials, cursor: cursor, private: private); return pageJson(result); }
  if (operation == 'follow') { await adapter.setCreatorFollow(creatorId: id, follow: parameters['value'] == true,
      credentials: credentials, private: private); return {'ok': true}; }
  if (operation == 'related') { final result = await adapter.relatedWorks(workId: id,
      credentials: credentials, cursor: cursor, includeNsfw: restricted); return pageJson(result); }
  if (operation == 'series') {
      final result = await adapter.seriesWorks(seriesId: id, credentials: credentials, cursor: cursor);
      return {'items': result.items.map(workJson).toList(), 'series': result.series == null ? null : {'id': result.series!.id,
        'title': result.series!.title}, 'cursor': result.cursor.hasMore ? cursorJson(result.cursor) : null};
  }
  if (operation == 'comments' || operation == 'commentReplies') {
      final result = operation == 'comments' ? await adapter.comments(workId: id,
        credentials: credentials, cursor: cursor) : await adapter.commentReplies(commentId: id,
        credentials: credentials, cursor: cursor);
      return {'comments': result.items.map(commentJson).toList(),
        'cursor': result.cursor.hasMore ? cursorJson(result.cursor) : null};
  }
  if (operation == 'followingCreators') {
      final result = await adapter.followingCreators(credentials: credentials, cursor: cursor, private: private);
      return {'creators': result.items.map(creatorJson).toList(),
        'cursor': result.cursor.hasMore ? cursorJson(result.cursor) : null};
  }
  if (operation == 'trendingTags') {
    final tags = await adapter.trendingTags(credentials:credentials);
    return {'tags':tags.map((value) => {'name': value.name, 'category': value.category}).toList()};
  }
  if (operation == 'resolveCreator') {
      final creator = await adapter.resolveCreatorFromUrl(url: '${parameters['url']}', credentials: credentials);
      return {'creator': creator == null ? null : creatorJson(creator)};
  }
  return {'_error': pluginTextFallback('rSourceDoesNotSupportThisAction970'), 'messageKey':'rSourceDoesNotSupportThisAction970', 'code': 'unsupported'};
}
