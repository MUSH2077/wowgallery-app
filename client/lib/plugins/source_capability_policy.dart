import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'source_operation_policy.dart';

/// Semantic capability domains exposed to users per source instance.
enum CapabilityDomain {
  remoteWrite('remote_write'),
  browseFeed('browse_feed'),
  search('search'),
  commentsRead('comments_read'),
  creatorProfile('creator_profile'),
  creatorMapping('creator_mapping'),
  mixedParticipation('mixed_participation'),
  relationsWiki('relations_wiki'),
  mediaDownload('media_download'),
  personalRemote('personal_remote');

  const CapabilityDomain(this.id);
  final String id;

  static CapabilityDomain? fromId(String id) {
    for (final value in values) {
      if (value.id == id) return value;
    }
    return null;
  }

  String label(bool isZh) => switch (this) {
    remoteWrite => isZh ? '远端交互与写入' : 'Remote Writes & Actions',
    browseFeed => isZh ? '作品流与分区浏览' : 'Browse & Feeds',
    search => isZh ? '站内搜索与联想' : 'Search & Suggestions',
    commentsRead => isZh ? '评论与回复阅读' : 'Comments Reading',
    creatorProfile => isZh ? '创作者主页与作品' : 'Creator Profiles & Works',
    creatorMapping => isZh ? '跨站作者映射' : 'Creator Mapping',
    mixedParticipation => isZh ? '首页混排与更新追踪' : 'Mixed Feed & Updates',
    relationsWiki => isZh ? '作品关系、图池与百科' : 'Relations, Pools & Wiki',
    mediaDownload => isZh ? '原图与视频下载保存' : 'Media Download & Save',
    personalRemote => isZh ? '远端个人与动态分区' : 'Remote Personal & Activity',
  };

  String description(bool isZh) => switch (this) {
    remoteWrite =>
      isZh
          ? '收藏、关注、点赞、评论发送与远端编辑操作'
          : 'Favorites, follows, votes, posting comments, and remote edits',
    browseFeed =>
      isZh ? '来源内部的作品列表与浏览分区' : 'Source work feeds and browsing entries',
    search =>
      isZh
          ? '站内关键词搜索、标签联想与热门标签'
          : 'In-source search, tag suggestions, and trending tags',
    commentsRead =>
      isZh ? '读取作品评论区与楼中楼回复' : 'Read work comments and comment replies',
    creatorProfile =>
      isZh ? '打开作者主页、作者作品与作者收藏列表' : 'Open creator pages, works, and favorites',
    creatorMapping =>
      isZh
          ? '匿名或在线查询跨平台作者账号映射'
          : 'Cross-site creator identity and link mapping',
    mixedParticipation =>
      isZh
          ? '参与首页关注混排与新作品检查'
          : 'Participate in home mixed feed and update checks',
    relationsWiki =>
      isZh
          ? '相关作品、系列、图池、父子关系与标签百科'
          : 'Related works, series, pools, parent/child, and wiki notes',
    mediaDownload =>
      isZh
          ? '允许下载原图/视频到本地或离线保存（不影响在线预览）'
          : 'Allow downloading or saving media locally (preview remains available)',
    personalRemote =>
      isZh
          ? '拉取远端个人中心、收藏夹与动态分区'
          : 'Load remote personal hub, collections, and activity tabs',
  };
}

/// Host-only lifecycle operations that are never blocked by capability toggles
/// so settings, auth inspection, and declaration loading always remain usable.
bool isHostLifecycleOperation(SourceDescription? raw, String operation) {
  if (const {
    'describe',
    'accountInfo',
    'beginAuth',
    'completeAuth',
    'refreshAuth',
    'identityAuth',
    'pollAuth',
    'cancelAuth',
    'signOut',
    'revokeAuth',
  }.contains(operation)) {
    return true;
  }
  if (raw != null) {
    final auth = raw.auth.data;
    if (operation == auth['refreshOperation'] ||
        operation == auth['identityOperation'] ||
        operation == auth['statusOperation']) {
      return true;
    }
  }
  return false;
}

const Set<String> _kSearchOps = {
  'search',
  'searchSuggestions',
  'trendingTags',
  'relatedTags',
  'tagAliases',
  'tagImplicationsOut',
  'tagImplicationsIn',
};

const Set<String> _kCommentReadOps = {'comments', 'commentReplies'};

const Set<String> _kCreatorProfileOps = {
  'creator',
  'getCreator',
  'creatorWorks',
  'creatorVideos',
  'creatorBookmarks',
  'creatorFavorites',
};

const Set<String> _kCreatorMappingOps = {
  'discoverCreatorLinks',
  'resolveCreator',
};

const Set<String> _kMixedOps = {
  'followingUsers',
  'followingCreators',
  'followingGroups',
  'followingGroupMembers',
  'subscriptions',
};

const Set<String> _kRelationsWikiOps = {
  'related',
  'series',
  'pool',
  'pools',
  'poolWorks',
  'postPools',
  'parentWork',
  'childWorks',
  'pgcSeason',
  'wiki',
  'commentary',
  'notes',
  'annotations',
};

const Set<String> _kPersonalReadOps = {
  'bookmarkInfo',
  'followInfo',
  'favoriteGroups',
  'favoriteGroupWorks',
  'bookmarkTags',
  'imageFavoriteItems',
  'videoFavoriteFolders',
  'videoFavoriteFolderItems',
};

/// Returns all declared operations in [raw] that belong to [domain].
Set<String> operationsForDomain(
  SourceDescription raw,
  CapabilityDomain domain,
) {
  final ops = raw.capabilities.operations;
  final matched = <String>{};
  switch (domain) {
    case CapabilityDomain.remoteWrite:
      for (final op in ops) {
        if (!isHostLifecycleOperation(raw, op) &&
            requiresIsolatedExecution(raw, op)) {
          matched.add(op);
        }
      }
      for (final interaction in raw.interactions) {
        if (!isHostLifecycleOperation(raw, interaction.operation)) {
          matched.add(interaction.operation);
        }
      }
      for (final action in raw.externalActions) {
        final submit = action.submit;
        if (submit != null && !isHostLifecycleOperation(raw, submit)) {
          matched.add(submit);
        }
      }
      for (final action in raw.boundActions) {
        final op = action.operation;
        if (action.writes && op != null && !isHostLifecycleOperation(raw, op)) {
          matched.add(op);
        }
      }
      if (raw.commentEditor.isNotEmpty) {
        final op = '${raw.commentEditor['operation'] ?? 'sendComment'}';
        if (!isHostLifecycleOperation(raw, op)) matched.add(op);
      }
    case CapabilityDomain.browseFeed:
      if (ops.contains('browse')) matched.add('browse');
    case CapabilityDomain.search:
      for (final op in ops) {
        if (_kSearchOps.contains(op)) matched.add(op);
      }
    case CapabilityDomain.commentsRead:
      for (final op in ops) {
        if (_kCommentReadOps.contains(op)) matched.add(op);
      }
      final feedOp = raw.commentFeed['operation'];
      if (feedOp is String && ops.contains(feedOp)) matched.add(feedOp);
      final replyOp = raw.commentFeed['repliesOperation'];
      if (replyOp is String && ops.contains(replyOp)) matched.add(replyOp);
    case CapabilityDomain.creatorProfile:
      for (final op in ops) {
        if (_kCreatorProfileOps.contains(op)) matched.add(op);
      }
    case CapabilityDomain.creatorMapping:
      for (final op in ops) {
        if (_kCreatorMappingOps.contains(op)) matched.add(op);
      }
      final discoveryOp = raw.creatorIntegration.discoveryOperation;
      if (discoveryOp != null && ops.contains(discoveryOp)) {
        matched.add(discoveryOp);
      }
    case CapabilityDomain.mixedParticipation:
      for (final op in ops) {
        if (_kMixedOps.contains(op)) matched.add(op);
      }
      for (final stream in raw.creatorIntegration.streams) {
        if (ops.contains(stream.operation)) matched.add(stream.operation);
      }
    case CapabilityDomain.relationsWiki:
      for (final op in ops) {
        if (_kRelationsWikiOps.contains(op)) matched.add(op);
      }
    case CapabilityDomain.mediaDownload:
      // Media download is governed via SourceMediaPolicy projection & downloads gate.
      break;
    case CapabilityDomain.personalRemote:
      for (final op in ops) {
        if (_kPersonalReadOps.contains(op)) matched.add(op);
      }
  }
  return matched;
}

/// Summary of one capability domain for a specific source instance.
@immutable
class CapabilityDomainInspection {
  const CapabilityDomainInspection({
    required this.domain,
    required this.supported,
    required this.enabled,
    required this.lockedByReadOnly,
    required this.operations,
  });

  final CapabilityDomain domain;
  final bool supported;
  final bool enabled;
  final bool lockedByReadOnly;
  final List<String> operations;
}

/// Per-instance declarative capability policy stored exclusively on the host.
@immutable
class SourceCapabilityPolicy {
  const SourceCapabilityPolicy({
    this.readOnly = false,
    this.disabledDomains = const {},
    this.disabledOperations = const {},
    this.disabledEntries = const {},
  });

  factory SourceCapabilityPolicy.fromJson(Map<String, dynamic> json) {
    Set<String> readSet(Object? raw) => raw is List
        ? raw.whereType<String>().where((s) => s.isNotEmpty).toSet()
        : const {};
    return SourceCapabilityPolicy(
      readOnly: json['readOnly'] == true,
      disabledDomains: readSet(json['disabledDomains']),
      disabledOperations: readSet(json['disabledOperations']),
      disabledEntries: readSet(json['disabledEntries']),
    );
  }

  final bool readOnly;
  final Set<String> disabledDomains;
  final Set<String> disabledOperations;
  final Set<String> disabledEntries;

  bool get isDefault =>
      !readOnly &&
      disabledDomains.isEmpty &&
      disabledOperations.isEmpty &&
      disabledEntries.isEmpty;

  bool isDomainDisabled(CapabilityDomain domain) =>
      disabledDomains.contains(domain.id) ||
      (readOnly && domain == CapabilityDomain.remoteWrite);

  bool get allowsMediaDownload =>
      !disabledDomains.contains(CapabilityDomain.mediaDownload.id);

  /// Computes every plugin operation disabled by this policy against [raw].
  Set<String> resolveBlockedOperations(SourceDescription raw) {
    if (isDefault) return const {};
    final blocked = <String>{
      for (final op in disabledOperations)
        if (!isHostLifecycleOperation(raw, op)) op,
    };
    for (final domain in CapabilityDomain.values) {
      if (!isDomainDisabled(domain)) continue;
      blocked.addAll(operationsForDomain(raw, domain));
    }
    blocked.removeWhere((op) => isHostLifecycleOperation(raw, op));
    return blocked;
  }

  /// Computes every browse entry ID disabled by this policy against [raw].
  Set<String> resolveBlockedEntries(SourceDescription raw) {
    if (isDefault) return const {};
    final blocked = <String>{...disabledEntries};
    if (isDomainDisabled(CapabilityDomain.browseFeed)) {
      for (final entry in raw.capabilities.entries) {
        final id = entry['id'];
        if (id is String) blocked.add(id);
      }
    }
    if (isDomainDisabled(CapabilityDomain.personalRemote)) {
      for (final dest in raw.navigation.destinations) {
        if (dest.kind == 'browse' &&
            dest.scope == 'remote' &&
            (dest.section == 'personal' || dest.section == 'activity')) {
          blocked.addAll(dest.entries);
        }
      }
    }
    return blocked;
  }

  /// Runtime execution gate used by [_SourceOperationExecutor].
  bool allowsOperation(SourceDescription? raw, String operation) {
    if (isDefault) return true;
    if (isHostLifecycleOperation(raw, operation)) return true;
    if (disabledOperations.contains(operation)) return false;
    // Legacy effects may run before a complete declaration is cached.
    // An absent operation in a partial declaration cannot authorize a write.
    if (isDomainDisabled(CapabilityDomain.remoteWrite) &&
        const {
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
        }.contains(operation)) {
      return false;
    }
    return raw == null || !resolveBlockedOperations(raw).contains(operation);
  }

  SourceCapabilityPolicy copyWith({
    bool? readOnly,
    Set<String>? disabledDomains,
    Set<String>? disabledOperations,
    Set<String>? disabledEntries,
  }) => SourceCapabilityPolicy(
    readOnly: readOnly ?? this.readOnly,
    disabledDomains: disabledDomains ?? this.disabledDomains,
    disabledOperations: disabledOperations ?? this.disabledOperations,
    disabledEntries: disabledEntries ?? this.disabledEntries,
  );

  Map<String, dynamic> toJson() => {
    if (readOnly) 'readOnly': true,
    if (disabledDomains.isNotEmpty)
      'disabledDomains': (disabledDomains.toList()..sort()),
    if (disabledOperations.isNotEmpty)
      'disabledOperations': (disabledOperations.toList()..sort()),
    if (disabledEntries.isNotEmpty)
      'disabledEntries': (disabledEntries.toList()..sort()),
  };

  @override
  bool operator ==(Object other) =>
      other is SourceCapabilityPolicy &&
      readOnly == other.readOnly &&
      setEquals(disabledDomains, other.disabledDomains) &&
      setEquals(disabledOperations, other.disabledOperations) &&
      setEquals(disabledEntries, other.disabledEntries);

  @override
  int get hashCode => Object.hash(
    readOnly,
    Object.hashAllUnordered(disabledDomains),
    Object.hashAllUnordered(disabledOperations),
    Object.hashAllUnordered(disabledEntries),
  );
}

/// Pure, deterministic JSON projection applied before [SourceDescription.fromJson]
/// so every unified frontend template automatically honors per-instance capability
/// switches while remaining 100% compliant with SDK 1.24.0 validation rules.
abstract final class SourceCapabilityProjector {
  static Map<String, dynamic> projectRawJson(
    Map<String, dynamic> rawJson,
    SourceDescription rawDescription,
    SourceCapabilityPolicy policy,
  ) {
    if (policy.isDefault) return rawJson;
    final projected = jsonMap(jsonDecode(jsonEncode(rawJson)));
    final blockedOps = policy.resolveBlockedOperations(rawDescription);
    final blockedEntries = policy.resolveBlockedEntries(rawDescription);

    // 1. Filter operations list.
    if (projected['operations'] is List) {
      projected['operations'] = [
        for (final op in projected['operations'] as List)
          if (op is String && !blockedOps.contains(op)) op,
      ];
    }

    // 2. Disable blocked entries cleanly (marks enabled: false so SDK keeps
    //    disabledEntries tracking without breaking references).
    final activeEntryIds = <String>{};
    if (projected['entries'] is List) {
      final nextEntries = <Map<String, dynamic>>[];
      for (final item in jsonMaps(projected['entries'])) {
        final id = item['id'];
        if (id is String && blockedEntries.contains(id)) {
          nextEntries.add({...item, 'enabled': false});
        } else {
          if (id is String && item['enabled'] != false) activeEntryIds.add(id);
          nextEntries.add(item);
        }
      }
      projected['entries'] = nextEntries;
    }

    // 3. Prune interactions, boundActions, externalActions, and page actions.
    if (projected['interactions'] is List) {
      projected['interactions'] = [
        for (final item in jsonMaps(projected['interactions']))
          if (!blockedOps.contains('${item['operation'] ?? ''}')) item,
      ];
    }
    if (projected['boundActions'] is List) {
      projected['boundActions'] = [
        for (final item in jsonMaps(projected['boundActions']))
          if (!blockedOps.contains('${item['operation'] ?? ''}')) item,
      ];
    }
    if (projected['externalActions'] is List) {
      projected['externalActions'] = [
        for (final item in jsonMaps(projected['externalActions']))
          if (!blockedOps.contains('${item['submit'] ?? ''}') &&
              !blockedOps.contains('${item['prepare'] ?? ''}'))
            item,
      ];
    }
    if (projected['actions'] is List) {
      projected['actions'] = [
        for (final item in jsonMaps(projected['actions']))
          if (!blockedOps.contains('${item['operation'] ?? ''}')) item,
      ];
    }

    // 4. Prune comment editor & comment feed.
    if (projected['commentEditor'] is Map &&
        (projected['commentEditor'] as Map).isNotEmpty) {
      final editor = jsonMap(projected['commentEditor']);
      final op = '${editor['operation'] ?? 'sendComment'}';
      if (policy.isDomainDisabled(CapabilityDomain.remoteWrite) ||
          blockedOps.contains(op)) {
        projected.remove('commentEditor');
      }
    }
    if (projected['commentFeed'] is Map &&
        (projected['commentFeed'] as Map).isNotEmpty) {
      final feed = jsonMap(projected['commentFeed']);
      final op = '${feed['operation'] ?? 'comments'}';
      if (policy.isDomainDisabled(CapabilityDomain.commentsRead) ||
          blockedOps.contains(op)) {
        projected.remove('commentFeed');
      }
    }

    // 5. Prune search declaration.
    if (projected['search'] is Map) {
      final search = jsonMap(projected['search']);
      if (blockedOps.contains('search')) {
        search['targets'] = <dynamic>[];
        search['suggestions'] = false;
      } else if (blockedOps.contains('searchSuggestions')) {
        search['suggestions'] = false;
      }
      projected['search'] = search;
    }

    // 6. Prune creator mapping & mixed feed streams.
    if (policy.isDomainDisabled(CapabilityDomain.creatorMapping) ||
        blockedOps.contains('discoverCreatorLinks')) {
      projected['creatorMapping'] = false;
      if (projected['creatorIntegration'] is Map) {
        final integration = jsonMap(projected['creatorIntegration']);
        integration.remove('discoveryOperation');
        projected['creatorIntegration'] = integration;
      }
    }
    if (policy.isDomainDisabled(CapabilityDomain.mixedParticipation) &&
        projected['creatorIntegration'] is Map) {
      final integration = jsonMap(projected['creatorIntegration']);
      integration['streams'] = <dynamic>[];
      projected['creatorIntegration'] = integration;
    }

    // 7. Enforce media download policy via SourceMediaPolicy.
    if (!policy.allowsMediaDownload) {
      final existing = jsonMap(projected['mediaPolicy']);
      final origin = existing['origin'] is String
          ? existing['origin'] as String
          : 'remote';
      final kinds = existing['kinds'] is List
          ? List<String>.from(existing['kinds'] as List)
          : const ['image', 'animation', 'video'];
      final existingUses = existing['uses'] is List
          ? List<String>.from(existing['uses'] as List)
          : const ['preview', 'download', 'offline', 'edit'];
      final filteredUses = existingUses
          .where((u) => u != 'download' && u != 'offline')
          .toList();
      if (!filteredUses.contains('preview')) filteredUses.insert(0, 'preview');
      projected['mediaPolicy'] = {
        ...existing,
        'origin': origin,
        'kinds': kinds,
        'uses': filteredUses,
      };
    }

    // 8. Prune navigation destinations whose entries are all disabled, while
    //    guaranteeing SDK 1.24.0's 1..16 destinations invariant.
    if (projected['navigation'] is Map) {
      final nav = jsonMap(projected['navigation']);
      if (nav['destinations'] is List) {
        final nextDests = <Map<String, dynamic>>[];
        final keptIds = <String>{};
        for (final dest in jsonMaps(nav['destinations'])) {
          if (dest['enabled'] == false) continue;
          final kind = dest['kind'] as String? ?? 'browse';
          final section = dest['section'] as String? ?? 'browse';
          final scope =
              dest['scope'] as String? ??
              (const {'history', 'settings'}.contains(kind)
                  ? 'local'
                  : 'remote');
          if (kind == 'browse') {
            if (policy.isDomainDisabled(CapabilityDomain.personalRemote) &&
                scope == 'remote' &&
                (section == 'personal' || section == 'activity')) {
              continue;
            }
            final rawEntries = List<String>.from(
              dest['entries'] as List? ?? const [],
            );
            final remainingEntries = rawEntries
                .where((e) => !blockedEntries.contains(e))
                .where(
                  (e) => activeEntryIds.isEmpty || activeEntryIds.contains(e),
                )
                .toList();
            if (rawEntries.isNotEmpty && remainingEntries.isEmpty) {
              continue;
            }
            nextDests.add({...dest, 'entries': remainingEntries});
            if (dest['id'] is String) keptIds.add(dest['id'] as String);
          } else {
            nextDests.add(dest);
            if (dest['id'] is String) keptIds.add(dest['id'] as String);
          }
        }
        if (nextDests.isEmpty) {
          nextDests.add({
            'id': 'settings',
            'label': '设置',
            'kind': 'settings',
            'icon': 'settings',
          });
          keptIds.add('settings');
        }
        nav['destinations'] = nextDests;
        final start = nav['startDestination'];
        if (start is String && !keptIds.contains(start)) {
          final firstBrowse = nextDests
              .where((d) => (d['kind'] ?? 'browse') == 'browse')
              .firstOrNull;
          if (firstBrowse != null && firstBrowse['id'] is String) {
            nav['startDestination'] = firstBrowse['id'];
          } else {
            nav.remove('startDestination');
          }
        }
        projected['navigation'] = nav;
      }
    }

    return projected;
  }

  /// Inspects which semantic capability domains a plugin actually supports
  /// alongside their effective enabled state under [policy].
  static List<CapabilityDomainInspection> inspectDomains(
    SourceDescription raw,
    SourceCapabilityPolicy policy,
  ) {
    final results = <CapabilityDomainInspection>[];
    for (final domain in CapabilityDomain.values) {
      final ops = operationsForDomain(raw, domain).toList()..sort();
      final bool supported = switch (domain) {
        CapabilityDomain.mediaDownload => true,
        CapabilityDomain.creatorMapping =>
          raw.creatorIntegration.discoveryOperation != null ||
              raw.creatorIntegration.resolveOperation != null ||
              ops.isNotEmpty,
        CapabilityDomain.personalRemote =>
          ops.isNotEmpty ||
              raw.navigation.destinations.any(
                (d) =>
                    d.kind == 'browse' &&
                    d.scope == 'remote' &&
                    (d.section == 'personal' || d.section == 'activity'),
              ),
        CapabilityDomain.browseFeed =>
          ops.isNotEmpty || raw.capabilities.entries.isNotEmpty,
        _ => ops.isNotEmpty,
      };
      if (!supported) continue;
      final lockedByReadOnly =
          policy.readOnly && domain == CapabilityDomain.remoteWrite;
      results.add(
        CapabilityDomainInspection(
          domain: domain,
          supported: true,
          enabled: !policy.isDomainDisabled(domain),
          lockedByReadOnly: lockedByReadOnly,
          operations: ops,
        ),
      );
    }
    return results;
  }
}

/// Host-side per-instance capability policy store persisted in [SharedPreferences].
class SourceCapabilityPolicyStore extends ChangeNotifier {
  SourceCapabilityPolicyStore(this.preferences) {
    _load();
  }

  static const storageKey = 'wowgallery_instance_capability_policy_v1';

  final SharedPreferences preferences;
  final Map<String, SourceCapabilityPolicy> _policies = {};
  final Map<String, int> _revisions = {};
  int _globalVersion = 0;

  int get globalVersion => _globalVersion;

  int revision(String instanceId) => _revisions[instanceId] ?? 0;

  SourceCapabilityPolicy policyFor(String instanceId) =>
      _policies[instanceId] ?? const SourceCapabilityPolicy();

  bool hasCustomPolicy(String instanceId) => !policyFor(instanceId).isDefault;

  void _load() {
    final raw = preferences.getString(storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        if (entry.key is String && entry.value is Map) {
          final parsed = SourceCapabilityPolicy.fromJson(jsonMap(entry.value));
          if (!parsed.isDefault) {
            _policies[entry.key as String] = parsed;
          }
        }
      }
    } catch (_) {
      // Ignore corrupt payloads cleanly; defaults remain safe.
    }
  }

  Future<void> _persist() async {
    final payload = <String, dynamic>{
      for (final entry in _policies.entries)
        if (!entry.value.isDefault) entry.key: entry.value.toJson(),
    };
    if (payload.isEmpty) {
      await preferences.remove(storageKey);
    } else {
      await preferences.setString(storageKey, jsonEncode(payload));
    }
  }

  Future<void> setPolicy(String instanceId, SourceCapabilityPolicy next) async {
    final current = policyFor(instanceId);
    if (current == next) return;
    if (next.isDefault) {
      _policies.remove(instanceId);
    } else {
      _policies[instanceId] = next;
    }
    _revisions[instanceId] = revision(instanceId) + 1;
    _globalVersion++;
    await _persist();
    notifyListeners();
  }

  Future<void> setReadOnly(String instanceId, bool readOnly) =>
      setPolicy(instanceId, policyFor(instanceId).copyWith(readOnly: readOnly));

  Future<void> setDomainEnabled(
    String instanceId,
    CapabilityDomain domain,
    bool enabled,
  ) {
    final current = policyFor(instanceId);
    final nextDomains = {...current.disabledDomains};
    if (enabled) {
      nextDomains.remove(domain.id);
    } else {
      nextDomains.add(domain.id);
    }
    return setPolicy(
      instanceId,
      current.copyWith(disabledDomains: nextDomains),
    );
  }

  Future<void> setOperationEnabled(
    String instanceId,
    String operation,
    bool enabled,
  ) {
    final current = policyFor(instanceId);
    final nextOps = {...current.disabledOperations};
    if (enabled) {
      nextOps.remove(operation);
    } else {
      nextOps.add(operation);
    }
    return setPolicy(instanceId, current.copyWith(disabledOperations: nextOps));
  }

  Future<void> setEntryEnabled(
    String instanceId,
    String entryId,
    bool enabled,
  ) {
    final current = policyFor(instanceId);
    final nextEntries = {...current.disabledEntries};
    if (enabled) {
      nextEntries.remove(entryId);
    } else {
      nextEntries.add(entryId);
    }
    return setPolicy(
      instanceId,
      current.copyWith(disabledEntries: nextEntries),
    );
  }

  Future<void> reset(String instanceId) =>
      setPolicy(instanceId, const SourceCapabilityPolicy());

  Future<void> removeInstance(String instanceId) =>
      setPolicy(instanceId, const SourceCapabilityPolicy());
}
