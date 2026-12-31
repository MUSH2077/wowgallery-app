import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Legacy effects must be blocked even before a declaration is available.
bool isLegacyWriteOperation(String operation) => const {
  'like',
  'vote',
  'bookmark',
  'subscribe',
  'subscriptionAction',
  'setFavoriteFolders',
  'videoWatchLater',
  'videoFavorite',
  'favorite',
  'editFavorite',
  'editFollow',
  'follow',
  'watchSeries',
  'creatorFavorite',
  'sendComment',
  'deleteComment',
  'likeComment',
  'saveBlacklist',
  'saveFollowingGroup',
  'deleteFollowingGroup',
  'saveFavoriteGroup',
  'deleteFavoriteGroup',
  'setFavoriteGroupMembership',
  'setSpecialFollow',
  'setFollowingGroups',
}.contains(operation);

/// Classification independent of the site's action bindings.
bool requiresIsolationByName(SourceDescription description, String operation) =>
    operation.endsWith('Auth') ||
    operation == 'describe' ||
    operation == 'imageSearch' ||
    operation == 'imageSearchPage' ||
    operation == description.auth.data['refreshOperation'] ||
    isLegacyWriteOperation(operation);

/// Operations that cannot be treated as plain, coalescible reads.
/// This is a negative check. Callers still need a matching declaration and
/// authorization for the concrete capability, target and request.
bool requiresIsolatedExecution(
  SourceDescription description,
  String operation,
) =>
    requiresIsolationByName(description, operation) ||
    description.interactions.any((v) => v.operation == operation) ||
    description.externalActions.any((v) => v.submit == operation) ||
    description.boundActions.any((v) => v.operation == operation && v.writes) ||
    (description.commentEditor.isNotEmpty &&
        (description.commentEditor['operation'] ?? 'sendComment') == operation);

/// SDK 1 canonical setters use an absolute value and an explicit auth denial.
/// Confirmed, uploaded or newly aliased writes never inherit legacy retries.
bool canRepeatAfterAuth(SourceDescription d, String operation) {
  if (operation == 'favorite' &&
      d.capabilities.supports(operation) &&
      !d.boundActions.any((a) => a.operation == operation && a.writes) &&
      !d.interactions.any((v) => v.operation == operation) &&
      !d.externalActions.any((v) => v.submit == operation) &&
      d.commentEditor['operation'] != operation) {
    return true;
  }
  return isDeclaredRead(d, operation);
}

bool isDeclaredRead(SourceDescription d, String operation) =>
    d.capabilities.supports(operation) &&
    !requiresIsolatedExecution(d, operation) &&
    (const {
          'getWork',
          'getCreator',
          'creator',
          'resolveCreator',
          'resolveMedia',
          'browse',
          'search',
          'searchSuggestions',
          'related',
          'series',
          'pool',
          'poolWorks',
          'pgcSeason',
          'comments',
          'commentReplies',
          'creatorWorks',
          'creatorVideos',
          'accountInfo',
          'bookmarkInfo',
          'followInfo',
          'favoriteGroups',
          'favoriteGroupWorks',
          'bookmarkTags',
          'followingUsers',
          'followingCreators',
          'followingGroups',
          'subscriptions',
          'imageFavoriteItems',
          'videoFavoriteFolders',
          'videoFavoriteFolderItems',
          'followingGroupMembers',
          'creatorBookmarks',
          'creatorFavorites',
          'trendingTags',
          'annotations',
        }.contains(operation) ||
        d.interactions.any((v) => v.read == operation) ||
        d.boundActions.any(
          (v) => v.read == operation || v.page && v.operation == operation,
        ) ||
        d.capabilities.browseSpecs.any(
          (spec) => spec['operation'] == operation,
        ) ||
        d.creatorIntegration.streams.any((v) => v.operation == operation) ||
        [
          d.auth.data['identityOperation'],
          d.visibility['operation'],
          d.playback.operation,
          d.playback.formatsOperation,
          d.playback.subtitlesOperation,
          d.playback.communitySegmentsOperation,
          d.playback.danmakuOperation,
          d.playback.episodeDirectoryOperation,
          d.commentFeed['operation'],
          d.commentFeed['repliesOperation'],
        ].contains(operation));

/// Refresh an existing host state field only. The plugin cannot select arbitrary
/// patch paths. Explicit bindings need an authoritative boolean in the result.
enum SourceMutation {
  favorite('work', 'isFavorite'),
  follow('creator', 'isFollowed'),
  watchSeries('series', 'isWatched');

  const SourceMutation(this.scope, this.field);
  final String scope, field;
  static SourceMutation? canonical(String operation) => switch (operation) {
    'favorite' || 'editFavorite' => favorite,
    'follow' || 'editFollow' => follow,
    'watchSeries' => watchSeries,
    _ => null,
  };
  static SourceMutation? resolve(SourceDescription d, String operation) {
    final known = canonical(operation);
    if (known != null) return known;
    final matches = d.boundActions
        .where((v) => v.operation == operation && v.data['mutation'] != null)
        .toList();
    if (matches.length != 1 || !matches.single.declaredBy(d)) return null;
    final a = matches.single;
    return values
        .where(
          (v) =>
              v.name == a.data['mutation'] &&
              (a.data['scope'] ?? 'work') == v.scope,
        )
        .firstOrNull;
  }
}

bool sourceActionAvailable(
  SourceDescription d,
  Map<String, dynamic> data, {
  String? scope,
  String? workId,
  Map<String, dynamic>? entity,
}) {
  final binding = SourceActionBinding(data);
  if (!binding.declaredBy(d) ||
      !binding.appliesTo(scope: scope, workId: workId, entity: entity)) {
    return false;
  }
  if (binding.page && requiresIsolatedExecution(d, binding.operation!)) {
    return false;
  }
  if (binding.read != null && requiresIsolatedExecution(d, binding.read!)) {
    return false;
  }
  final target = data['target'];
  if (target is! String || target.isEmpty) return true;
  return d.interactions
      .where(
        (v) =>
            v.scope == (scope ?? data['scope'] ?? 'work') &&
            (v.id == target || v.operation == target),
      )
      .every(
        (v) =>
            v.enabled &&
            d.capabilities.supports(v.operation) &&
            d.capabilities.supports(v.read) &&
            v.appliesTo(entity),
      );
}

/// Resolves each comments capability separately. A missing editor on SDK 1
/// may use the original sendComment operation. A rejected editor may not.
class SourceComments {
  const SourceComments(this.source, [this.workId]);
  final SourceDescription source;
  final String? workId;
  bool matches(Map<String, dynamic> data) =>
      workId == null || SourceActionBinding.matchesWork(data, workId);
  Map<String, dynamic> get feed =>
      matches(source.commentFeed) ? source.commentFeed : const {};
  Map<String, dynamic> get editor =>
      matches(source.commentEditor) ? source.commentEditor : const {};
  SourceActionBinding? get page => source.boundActions
      .where(
        (a) =>
            a.page &&
            (a.id == 'comments' ||
                a.id == 'comicComments' ||
                a.operation == 'comments' ||
                a.operation != null &&
                    a.operation == source.commentFeed['operation'] ||
                a.data['intent'] == 'comments'),
      )
      .firstOrNull;
  bool get applicable =>
      matches(source.commentFeed) && matches(page?.data ?? const {});
  bool get readOnly =>
      page?.data['readOnly'] == true || feed['readOnly'] == true;
  String? _read(Object? value) {
    final op = SourceActionBinding.reference(value);
    return op != null &&
            source.capabilities.supports(op) &&
            !requiresIsolatedExecution(source, op)
        ? op
        : null;
  }

  String? get read {
    if (!applicable || page?.enabled == false || feed['enabled'] == false) {
      return null;
    }
    final primary = page;
    if (primary != null && (primary.writes || primary.operation == null)) {
      return null;
    }
    return _read(
      feed.containsKey('operation')
          ? feed['operation']
          : primary?.operation ?? 'comments',
    );
  }

  String? get replies => read == null || feed['replies'] == false
      ? null
      : _read(
          feed.containsKey('repliesOperation')
              ? feed['repliesOperation']
              : 'commentReplies',
        );
  String? get send {
    if (!applicable ||
        !matches(source.commentEditor) ||
        readOnly ||
        page?.enabled == false ||
        feed['enabled'] == false ||
        editor['enabled'] == false) {
      return null;
    }
    final op = SourceActionBinding.reference(
      editor.containsKey('operation') ? editor['operation'] : 'sendComment',
    );
    return op != null && source.capabilities.supports(op) ? op : null;
  }

  bool get canReply =>
      send != null &&
      editor['replyMode'] != 'none' &&
      editor['replies'] != false;
  int get imageLimit {
    final limit = jsonMap(editor['imageUpload'])['limit'];
    return send != null && limit is int && limit > 0 && limit <= 9 ? limit : 0;
  }
}
