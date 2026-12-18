enum RemoteSourceKind {
  danbooru('danbooru', 'Danbooru'),
  pixiv('pixiv', 'Pixiv'),
  x('x', 'X');

  const RemoteSourceKind(this.id, this.label);

  final String id;
  final String label;

  static RemoteSourceKind fromId(String id) {
    return RemoteSourceKind.values.firstWhere(
      (kind) => kind.id == id,
      orElse: () => RemoteSourceKind.danbooru,
    );
  }
}

enum RemoteFeedKind {
  home('home', 'rRecommended1214'),
  following('following', 'rFollowingFeed926'),
  ranking('ranking', 'rRankings1044'),
  search('search', 'rSearch465');

  const RemoteFeedKind(this.id, this.labelKey);

  final String id;
  final String labelKey;
  String get label => pluginTextFallback(labelKey);
}

enum RemoteRankingMode {
  daily('day', 'rDaily1016', false),
  male('day_male', 'rForMen1036', false),
  female('day_female', 'rForWomen1043', false),
  original('week_original', 'rOriginalWorks1328', false),
  rookie('week_rookie', 'rRookies1289', false),
  weekly('week', 'rWeekly1018', false),
  monthly('month', 'rMonthly1017', false),
  ai('day_ai', 'rankingAi', false),
  aiR18('day_r18_ai', 'rankingAiRestricted', true),
  r18Daily('day_r18', 'rRDaily1464', true),
  r18Weekly('week_r18', 'rRWeekly1465', true),
  r18GWeekly('week_r18g', 'rRGWeekly1466', true);

  const RemoteRankingMode(this.apiValue, this.labelKey, this.restricted);

  final String apiValue;
  final String labelKey;
  String get label => pluginTextFallback(labelKey);
  final bool restricted;
}

enum RemotePreviewQuality { medium, large, original }

enum RemoteSearchTarget {
  partialTags('partial_match_for_tags', 'rPartialTagMatch758'),
  exactTags('exact_match_for_tags', 'rExactTagMatch759'),
  titleCaption('title_and_caption', 'rTitleAndBody762');

  const RemoteSearchTarget(this.apiValue, this.labelKey);

  final String apiValue;
  final String labelKey;
  String get label => pluginTextFallback(labelKey);
}

enum RemoteWorkTypeFilter {
  illustration('illust', 'rIllustrations778'),
  manga('manga', 'rManga998');

  const RemoteWorkTypeFilter(this.apiValue, this.labelKey);

  final String apiValue;
  final String labelKey;
  String get label => pluginTextFallback(labelKey);
}

enum RemoteImportState {
  remoteOnly('rRemote1334'),
  mapped('rMapped1311'),
  importable('rImportable965'),
  imported('rImported1306'),
  subscribed('rSubscribed1307');

  const RemoteImportState(this.labelKey);

  final String labelKey;
  String get label => pluginTextFallback(labelKey);
}

class RemoteSourceCapabilities {
  const RemoteSourceCapabilities({
    required this.anonymousBrowse,
    required this.accountBrowse,
    required this.remoteFavoriteRead,
    required this.localImport,
    required this.creatorMapping,
    this.homeFeed = false,
    this.followingFeed = false,
    this.ranking = false,
    this.relatedWorks = false,
    this.officialPaidApi = false,
    this.remoteFavoriteWrite = false,
    this.followingCreators = false,
    this.trendingTags = false,
    this.creatorBookmarks = false,
    this.followCreatorWrite = false,
    this.creatorWorkTypes = false,
    this.illustrationSeries = false,
    this.comments = false,
  });

  final bool anonymousBrowse;
  final bool accountBrowse;
  final bool remoteFavoriteRead;
  final bool localImport;
  final bool creatorMapping;
  final bool homeFeed;
  final bool followingFeed;
  final bool ranking;
  final bool relatedWorks;
  final bool officialPaidApi;
  final bool remoteFavoriteWrite;
  final bool followingCreators;
  final bool trendingTags;
  final bool creatorBookmarks;
  final bool followCreatorWrite;
  final bool creatorWorkTypes;
  final bool illustrationSeries;
  final bool comments;
}

class RemotePageCursor {
  const RemotePageCursor({
    required this.page,
    this.nextPage,
    this.raw,
  });

  final int page;
  final int? nextPage;
  final String? raw;

  bool get hasMore => nextPage != null || (raw != null && raw!.isNotEmpty);
}

class RemoteSearchPage {
  const RemoteSearchPage({
    required this.items,
    required this.cursor,
    this.warning,
  });

  final List<RemoteWork> items;
  final RemotePageCursor cursor;
  final String? warning;
}

class RemoteSourceAccount {
  const RemoteSourceAccount({
    required this.source,
    required this.id,
    required this.label,
    this.username,
    this.url,
    this.worksLookupKey,
  });

  final RemoteSourceKind source;
  final String id;
  final String label;
  final String? username;
  final String? url;
  final String? worksLookupKey;

  String get effectiveWorksLookupKey {
    final explicit = worksLookupKey?.trim();
    return explicit == null || explicit.isEmpty ? id : explicit;
  }
}

class RemoteCreator {
  const RemoteCreator({
    required this.source,
    required this.id,
    required this.name,
    this.displayName,
    this.siteUsername,
    this.sourceUrl,
    this.profileUrl,
    this.avatarUrl,
    this.backgroundUrl,
    this.description,
    this.totalWorks,
    this.totalManga,
    this.totalBookmarks,
    this.totalFollowing,
    this.danbooruArtistId,
    this.danbooruArtistName,
    this.canonicalCreatorKey,
    this.mappingConfidence,
    this.isFollowed = false,
    this.sourceAccounts = const [],
    this.raw,
  });

  final RemoteSourceKind source;
  final String id;
  final String name;
  final String? displayName;
  final String? siteUsername;
  final String? sourceUrl;
  final String? profileUrl;
  final String? avatarUrl;
  final String? backgroundUrl;
  final String? description;
  final int? totalWorks;
  final int? totalManga;
  final int? totalBookmarks;
  final int? totalFollowing;
  final int? danbooruArtistId;
  final String? danbooruArtistName;
  final String? canonicalCreatorKey;
  final double? mappingConfidence;
  final bool isFollowed;
  final List<RemoteSourceAccount> sourceAccounts;
  final Map<String, dynamic>? raw;

  String get title {
    final cleanDisplay = displayName?.trim();
    if (cleanDisplay != null && cleanDisplay.isNotEmpty) {
      return cleanDisplay;
    }
    final cleanName = name.trim();
    return cleanName.isEmpty ? pluginTextFallback('rUnknownCreator1240') : cleanName;
  }

  String get canonicalKey {
    final explicit = canonicalCreatorKey?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    final danbooruName = danbooruArtistName?.trim();
    if (danbooruName != null && danbooruName.isNotEmpty) {
      return 'danbooru:$danbooruName';
    }
    return '${source.id}:$id';
  }
}

class RemoteCreatorPage {
  const RemoteCreatorPage({
    required this.items,
    required this.cursor,
    this.warning,
  });

  final List<RemoteCreator> items;
  final RemotePageCursor cursor;
  final String? warning;
}

class RemoteSeriesSummary {
  const RemoteSeriesSummary({
    required this.id,
    required this.title,
    this.caption,
    this.coverUrl,
    this.workCount,
    this.creator,
  });

  final String id;
  final String title;
  final String? caption;
  final String? coverUrl;
  final int? workCount;
  final RemoteCreator? creator;
}

class RemoteSeriesPage {
  const RemoteSeriesPage({
    required this.items,
    required this.cursor,
    this.series,
  });

  final List<RemoteWork> items;
  final RemotePageCursor cursor;
  final RemoteSeriesSummary? series;
}

class RemoteCommentAuthor {
  const RemoteCommentAuthor({
    required this.id,
    required this.name,
    this.account,
    this.avatarUrl,
  });

  final String id;
  final String name;
  final String? account;
  final String? avatarUrl;
}

class RemoteComment {
  const RemoteComment({
    required this.id,
    required this.text,
    this.postedAt,
    this.author,
    this.parent,
    this.hasReplies = false,
    this.stampUrl,
  });

  final String id;
  final String text;
  final String? postedAt;
  final RemoteCommentAuthor? author;
  final RemoteComment? parent;
  final bool hasReplies;
  final String? stampUrl;
}

class RemoteCommentPage {
  const RemoteCommentPage({
    required this.items,
    required this.cursor,
    this.total,
  });

  final List<RemoteComment> items;
  final RemotePageCursor cursor;
  final int? total;
}

class RemoteAsset {
  const RemoteAsset({
    required this.id,
    required this.previewUrl,
    this.originalUrl,
    this.width,
    this.height,
    this.mimeType,
    this.thumbnailMimeType,
    this.kind,
    this.squareMediumUrl,
    this.mediumUrl,
    this.largeUrl,
  });

  final String id;
  final String previewUrl;
  final String? originalUrl;
  final int? width;
  final int? height;
  final String? mimeType;
  final String? thumbnailMimeType;
  final String? kind;
  final String? squareMediumUrl;
  final String? mediumUrl;
  final String? largeUrl;

  String urlFor(RemotePreviewQuality quality) {
    return switch (quality) {
      RemotePreviewQuality.medium => mediumUrl ?? previewUrl,
      RemotePreviewQuality.large => largeUrl ?? mediumUrl ?? previewUrl,
      RemotePreviewQuality.original =>
        originalUrl ?? largeUrl ?? mediumUrl ?? previewUrl,
    };
  }
}

class RemoteAnimationFrame {
  const RemoteAnimationFrame({required this.file, required this.delayMs});

  final String file;
  final int delayMs;
}

class RemoteAnimation {
  const RemoteAnimation({required this.archiveUrl, required this.frames});

  final String archiveUrl;
  final List<RemoteAnimationFrame> frames;
}

class RemoteTag {
  const RemoteTag({
    required this.name,
    this.category,
    this.translatedName,
  });

  final String name;
  final String? category;
  final String? translatedName;
}

class RemoteWorkStats {
  const RemoteWorkStats({
    this.likes,
    this.bookmarks,
    this.reposts,
    this.replies,
    this.views,
  });

  final int? likes;
  final int? bookmarks;
  final int? reposts;
  final int? replies;
  final int? views;
}

class RemoteWork {
  const RemoteWork({
    required this.source,
    required this.id,
    required this.title,
    required this.pageUrl,
    required this.assets,
    required this.tags,
    this.sourceWorkId,
    this.canonicalCreatorKey,
    this.creator,
    this.rating,
    this.postedAt,
    this.description,
    this.stats,
    this.importState = RemoteImportState.remoteOnly,
    this.localWorkId,
    this.isFavorite = false,
    this.isMapped = false,
    this.isSubscribed = false,
    this.animation,
    this.series,
    this.totalComments,
    this.isAiGenerated = false,
    this.raw,
  });

  final RemoteSourceKind source;
  final String id;
  final String title;
  final String pageUrl;
  final List<RemoteAsset> assets;
  final List<RemoteTag> tags;
  final String? sourceWorkId;
  final String? canonicalCreatorKey;
  final RemoteCreator? creator;
  final String? rating;
  final String? postedAt;
  final String? description;
  final RemoteWorkStats? stats;
  final RemoteImportState importState;
  final String? localWorkId;
  final bool isFavorite;
  final bool isMapped;
  final bool isSubscribed;
  final RemoteAnimation? animation;
  final RemoteSeriesSummary? series;
  final int? totalComments;
  final bool isAiGenerated;
  final Map<String, dynamic>? raw;

  RemoteWork copyWith({bool? isFavorite, RemoteAnimation? animation}) {
    return RemoteWork(
      source: source,
      id: id,
      title: title,
      pageUrl: pageUrl,
      assets: assets,
      tags: tags,
      sourceWorkId: sourceWorkId,
      canonicalCreatorKey: canonicalCreatorKey,
      creator: creator,
      rating: rating,
      postedAt: postedAt,
      description: description,
      stats: stats,
      importState: importState,
      localWorkId: localWorkId,
      isFavorite: isFavorite ?? this.isFavorite,
      isMapped: isMapped,
      isSubscribed: isSubscribed,
      animation: animation ?? this.animation,
      series: series,
      totalComments: totalComments,
      isAiGenerated: isAiGenerated,
      raw: raw,
    );
  }

  RemoteAsset? get primaryAsset => assets.isEmpty ? null : assets.first;

  String get creatorKey {
    final explicit = canonicalCreatorKey?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    return creator?.canonicalKey ?? '${source.id}:unknown';
  }
}

class RemoteCreatorBundle {
  const RemoteCreatorBundle({
    required this.creator,
    required this.worksBySource,
    this.warning,
  });

  final RemoteCreator creator;
  final Map<RemoteSourceKind, List<RemoteWork>> worksBySource;
  final String? warning;

  List<RemoteWork> get allWorks =>
      worksBySource.values.expand((works) => works).toList();
}

class RemoteCredentials {
  const RemoteCredentials({
    this.danbooruUsername,
    this.danbooruApiKey,
    this.pixivAccessToken,
    this.pixivRefreshToken,
    this.pixivAccessTokenExpiresAt,
    this.pixivUserId,
    this.pixivName,
    this.pixivAccount,
    this.pixivAvatarUrl,
    this.pixivXRestrict,
    this.pixivCookie,
    this.xBearerToken,
    this.xCostAcknowledged = false,
  });

  final String? danbooruUsername;
  final String? danbooruApiKey;
  final String? pixivAccessToken;
  final String? pixivRefreshToken;
  final DateTime? pixivAccessTokenExpiresAt;
  final String? pixivUserId;
  final String? pixivName;
  final String? pixivAccount;
  final String? pixivAvatarUrl;
  final int? pixivXRestrict;
  final String? pixivCookie;
  final String? xBearerToken;
  final bool xCostAcknowledged;

  bool get hasDanbooruAuth =>
      danbooruUsername?.trim().isNotEmpty == true &&
      danbooruApiKey?.trim().isNotEmpty == true;

  bool get hasPixivAuth => hasPixivOAuth;

  bool get hasLegacyPixivCookie => pixivCookie?.trim().isNotEmpty == true;

  bool get hasPixivOAuth =>
      pixivAccessToken?.trim().isNotEmpty == true ||
      pixivRefreshToken?.trim().isNotEmpty == true;

  bool get hasFreshPixivAccessToken {
    final token = pixivAccessToken?.trim();
    if (token == null || token.isEmpty) {
      return false;
    }
    final expiresAt = pixivAccessTokenExpiresAt;
    if (expiresAt == null) {
      return true;
    }
    final refreshWindow =
        DateTime.now().toUtc().add(const Duration(minutes: 2));
    return expiresAt.isAfter(refreshWindow);
  }

  bool get hasXAuth => xBearerToken?.trim().isNotEmpty == true;

  bool get hasXReadyAuth => hasXAuth && xCostAcknowledged;

  bool get hasAnyRemoteAuth => hasDanbooruAuth || hasPixivAuth || hasXReadyAuth;

  bool hasAuthFor(RemoteSourceKind source) {
    return switch (source) {
      RemoteSourceKind.danbooru => hasDanbooruAuth,
      RemoteSourceKind.pixiv => hasPixivAuth,
      RemoteSourceKind.x => hasXReadyAuth,
    };
  }
}

class RemoteSourceException implements Exception {
  const RemoteSourceException(this.source, this.message, {this.statusCode, this.messageKey, this.messageArgs = const {}});
  final String? messageKey;
  final Map<String,dynamic> messageArgs;

  final RemoteSourceKind source;
  final String message;
  final int? statusCode;

  @override
  String toString() {
    final status = statusCode == null ? '' : pluginTextFallback('sourceErrorHttpStatus', {'p0': statusCode});
    return pluginTextFallback('rRequestFailed716', {'p0': source.label, 'p1': status, 'p2': message});
  }
}

String sanitizeRemoteError(Object error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.transformTimeout =>
        pluginTextFallback('rRequestTimedOutCheckNetworkOrProxy1068'),
      DioExceptionType.connectionError => pluginTextFallback('rNetworkConnectionFailedCheckNetworkOrProxy1219'),
      DioExceptionType.badCertificate => pluginTextFallback('rCertificateValidationFailed738'),
      DioExceptionType.cancel => pluginTextFallback('rRequestCancelled1071'),
      DioExceptionType.badResponse =>
        status == null ? pluginTextFallback('rSiteReturnedAnUnrecognizedResponse1343') : pluginTextFallback('rSiteRequestFailedHttp1344', {'p0': status}),
      DioExceptionType.unknown => pluginTextFallback('rNetworkRequestFailedTryAgainLater1221'),
    };
  }
  final sanitized = error
      .toString()
      .replaceAll(RegExp(r'PHPSESSID=[^;\s]+'), 'PHPSESSID=***')
      .replaceAll(RegExp(r'Bearer\s+[A-Za-z0-9._~+/=-]+'), 'Bearer ***')
      .replaceAll(RegExp(r'access_token["=: ]+[^,\s}]+'), 'access_token=***')
      .replaceAll(RegExp(r'api_key=[^&\s]+'), 'api_key=***')
      .replaceAll(RegExp(r'code=[^&\s]+'), 'code=***')
      .replaceAll(RegExp(r'refresh_token["=: ]+[^,\s}]+'), 'refresh_token=***')
      .replaceAll(RegExp(r'cookie["=: ]+[^,\n}]+'), 'cookie=***')
      .replaceAll(RegExp(r'xBearerToken["=: ]+[^,\s}]+'), 'xBearerToken=***');
  return sanitized.length <= 240
      ? sanitized
      : '${sanitized.substring(0, 237)}...';
}
