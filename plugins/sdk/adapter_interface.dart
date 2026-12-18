abstract class RemoteSourceAdapter {
  const RemoteSourceAdapter();

  RemoteSourceKind get source;

  RemoteSourceCapabilities get capabilities;

  RemoteSourceException _unsupported(String messageKey) {
    final args = <String, dynamic>{'p0': source.label};
    return RemoteSourceException(source, pluginTextFallback(messageKey, args),
        messageKey: messageKey, messageArgs: args);
  }

  Future<RemoteSearchPage> search({
    required String query,
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
    bool includeNsfw = false,
    RemoteSearchTarget target = RemoteSearchTarget.partialTags,
  });

  Future<RemoteWork> getWork({
    required String id,
    required RemoteCredentials credentials,
  });

  Future<RemoteSearchPage> homeFeed({
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
    bool includeNsfw = false,
  }) {
    return search(
      query: '',
      credentials: credentials,
      cursor: cursor,
      includeNsfw: includeNsfw,
    );
  }

  Future<RemoteSearchPage> followingFeed({
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
    bool includeNsfw = false,
  }) {
    throw _unsupported('rDoesNotSupportFollowingFeedsYet725');
  }

  Future<RemoteSearchPage> ranking({
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
    bool includeNsfw = false,
    RemoteRankingMode mode = RemoteRankingMode.daily,
    DateTime? date,
  }) {
    throw _unsupported('rDoesNotSupportRankingsYet727');
  }

  Future<RemoteSearchPage> bookmarks({
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
    bool private = false,
  }) {
    throw _unsupported('rDoesNotSupportReadingRemoteFavoritesYet724');
  }

  Future<RemoteCreatorPage> followingCreators({
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
    bool private = false,
  }) {
    throw _unsupported('rDoesNotSupportFollowingListsYet726');
  }

  Future<List<RemoteTag>> trendingTags({
    required RemoteCredentials credentials,
  }) {
    return Future.value(const []);
  }

  Future<void> setFavorite({
    required String workId,
    required bool favorite,
    required RemoteCredentials credentials,
    bool private = false,
  }) {
    throw _unsupported('rDoesNotSupportChangingRemoteFavoritesYet731');
  }

  Future<RemoteCreator> creatorDetail({
    required String id,
    required RemoteCredentials credentials,
  }) {
    throw _unsupported('rDoesNotSupportCreatorProfilesYet722');
  }

  Future<RemoteSearchPage> creatorWorks({
    required String creatorId,
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
    bool includeNsfw = false,
    RemoteWorkTypeFilter type = RemoteWorkTypeFilter.illustration,
  }) {
    throw _unsupported('rDoesNotSupportCreatorWorksYet723');
  }

  Future<RemoteSearchPage> creatorBookmarks({
    required String creatorId,
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
    bool private = false,
  }) {
    throw _unsupported('rDoesNotSupportCreatorFavoritesYet721');
  }

  Future<void> setCreatorFollow({
    required String creatorId,
    required bool follow,
    required RemoteCredentials credentials,
    bool private = false,
  }) {
    throw _unsupported('rDoesNotSupportChangingFollowsYet730');
  }

  Future<RemoteSearchPage> relatedWorks({
    required String workId,
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
    bool includeNsfw = false,
  }) {
    throw _unsupported('rDoesNotSupportRelatedWorksYet729');
  }

  Future<RemoteSeriesPage> seriesWorks({
    required String seriesId,
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
  }) {
    throw _unsupported('rDoesNotSupportIllustrationSeriesYet720');
  }

  Future<RemoteCommentPage> comments({
    required String workId,
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
  }) {
    throw _unsupported('rDoesNotSupportWorkCommentsYet732');
  }

  Future<RemoteCommentPage> commentReplies({
    required String commentId,
    required RemoteCredentials credentials,
    RemotePageCursor? cursor,
  }) {
    throw _unsupported('rDoesNotSupportCommentRepliesYet728');
  }

  Future<RemoteCreator?> resolveCreatorFromUrl({
    required String url,
    required RemoteCredentials credentials,
  }) async {
    return null;
  }
}
