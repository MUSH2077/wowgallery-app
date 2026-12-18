import 'package:wowgallery/plugins/source_media_policy.dart';
import 'package:wowgallery/plugins/source_user_backup.dart';
import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';
import '../../plugins/playback_capabilities.dart';

import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Explicit read/write access classification for a plugin capability or action.
enum CapabilityAccess {
  read,
  write,
  readWrite,
  local,
  transfer,
  permission,
  action,
}

/// Filter modes for the host Plugin Capabilities index screen.
enum CapabilityFilter { all, supportedOnly, readOnly, writeOnly }

/// A single fine-grained leaf capability under a parent/subgroup hierarchy.
class CapabilityLeaf {
  const CapabilityLeaf({
    required this.id,
    required this.title,
    required this.access,
    required this.supported,
    this.detail,
    this.declared = true,
    this.technicalIds = const [],
  });

  final String id;
  final String title;
  final CapabilityAccess access;
  final bool supported;
  // A disabled binding can be explained. Missing legacy candidates are
  // not part of this plugin and must not inflate its feature list.
  final bool declared;
  final String? detail;
  final List<String> technicalIds;

  bool get hasRead =>
      access == CapabilityAccess.read || access == CapabilityAccess.readWrite;
  bool get hasWrite =>
      access == CapabilityAccess.write || access == CapabilityAccess.readWrite;

  bool matches(CapabilityFilter filter) => switch (filter) {
    CapabilityFilter.all => declared,
    CapabilityFilter.supportedOnly => supported,
    CapabilityFilter.readOnly => supported && access == CapabilityAccess.read,
    CapabilityFilter.writeOnly => supported && hasWrite,
  };
}

/// A parent or child group node in the hierarchical plugin capability tree.
class CapabilityGroup {
  const CapabilityGroup({
    required this.id,
    required this.title,
    required this.icon,
    this.leaves = const [],
    this.subgroups = const [],
  });

  final String id;
  final String title;
  final IconData icon;
  final List<CapabilityLeaf> leaves;
  final List<CapabilityGroup> subgroups;

  Iterable<CapabilityLeaf> get allLeaves sync* {
    yield* leaves;
    for (final subgroup in subgroups) {
      yield* subgroup.allLeaves;
    }
  }

  int get totalCount => allLeaves.length;
  int get supportedCount => allLeaves.where((leaf) => leaf.supported).length;
  int get supportedReadCount =>
      allLeaves.where((leaf) => leaf.supported && leaf.hasRead).length;
  int get supportedWriteCount =>
      allLeaves.where((leaf) => leaf.supported && leaf.hasWrite).length;

  CapabilityGroup? filtered(CapabilityFilter filter) {
    final nextLeaves = leaves.where((leaf) => leaf.matches(filter)).toList();
    final nextSubgroups = <CapabilityGroup>[
      for (final sub in subgroups)
        if (sub.filtered(filter) case final kept?) kept,
    ];
    if (nextLeaves.isEmpty && nextSubgroups.isEmpty) return null;
    return CapabilityGroup(
      id: id,
      title: title,
      icon: icon,
      leaves: nextLeaves,
      subgroups: nextSubgroups,
    );
  }
}

/// Full hierarchical capability profile built from a plugin's cached
/// [SourceDescription] and optional local [PluginManifest].
class PluginCapabilityProfile {
  const PluginCapabilityProfile({required this.groups});

  final List<CapabilityGroup> groups;

  Iterable<CapabilityLeaf> get allLeaves sync* {
    for (final group in groups) {
      yield* group.allLeaves;
    }
  }

  int get totalCount => allLeaves.length;
  int get supportedCount => allLeaves.where((leaf) => leaf.supported).length;
  int get supportedReadCount =>
      allLeaves.where((leaf) => leaf.supported && leaf.hasRead).length;
  int get supportedWriteCount =>
      allLeaves.where((leaf) => leaf.supported && leaf.hasWrite).length;

  List<CapabilityGroup> filteredGroups(CapabilityFilter filter) => [
    for (final group in groups)
      if (group.filtered(filter) case final kept?) kept,
  ];

  /// Builds the multi-level capability tree strictly from local declarations
  /// without issuing any network or plugin runtime calls.
  static PluginCapabilityProfile build({
    required SourceDescription? description,
    required PluginManifest? manifest,
    required bool isZh,
  }) {
    final ops = description?.capabilities.operations ?? const <String>{};
    bool hasAny(Iterable<String> names) => names.any(ops.contains);
    List<String> present(Iterable<String> names) => [
      for (final name in names)
        if (ops.contains(name)) name,
    ];

    final entries =
        description?.capabilities.entries ?? const <Map<String, dynamic>>[];
    bool hasEntry(bool Function(Map<String, dynamic>) test) =>
        entries.any(test);

    final groups = <CapabilityGroup>[];

    if (description != null) {
      final backupLists = SourceUserBackup.availableListIds(description);
      final trackedOps = <String>{};
      CapabilityLeaf opLeaf({
        required String id,
        required String zh,
        required String en,
        required CapabilityAccess access,
        required List<String> candidates,
        bool? supportedOverride,
        String? detail,
      }) {
        final matched = present(candidates);
        trackedOps.addAll(matched);
        final bindings = description.interactions.where(
          (item) => matched.contains(item.operation),
        );
        final available =
            bindings.isEmpty ||
            bindings.any(
              (item) =>
                  item.enabled &&
                  (item.read.isEmpty || ops.contains(item.read)),
            );
        return CapabilityLeaf(
          id: id,
          title: isZh ? zh : en,
          access: access,
          supported: available && (supportedOverride ?? matched.isNotEmpty),
          detail: available ? detail : bindings.first.disabledReason,
          declared: matched.isNotEmpty || supportedOverride == true,
          technicalIds: matched,
        );
      }

      // 1. Browse & Discovery
      final searchTargets = description.search.targets;
      final discoveryLeaves = <CapabilityLeaf>[
        opLeaf(
          id: 'browse',
          zh: '主页 / 目录流浏览',
          en: 'Home & catalog feed browsing',
          access: CapabilityAccess.read,
          candidates: const ['browse'],
        ),
        for (final entry in entries)
          if (entry['id'] case final String id)
            CapabilityLeaf(
              id: 'entry:$id',
              title: '${entry['label'] ?? id}',
              access: CapabilityAccess.read,
              supported:
                  entry['enabled'] != false &&
                  ops.contains(entry['operation'] ?? 'browse'),
              technicalIds: [id, '${entry['operation'] ?? 'browse'}'],
            ),
        opLeaf(
          id: 'getWork',
          zh: '作品完整详情读取',
          en: 'Work detail inspection',
          access: CapabilityAccess.read,
          candidates: const ['getWork'],
        ),
        opLeaf(
          id: 'related',
          zh: '关联作品 / 相关推荐',
          en: 'Related & recommended works',
          access: CapabilityAccess.read,
          candidates: const ['related'],
        ),
        opLeaf(
          id: 'series',
          zh: '系列 / 图池 / 番剧合集',
          en: 'Series, pools & season episodes',
          access: CapabilityAccess.read,
          candidates: const ['series', 'pool', 'pools'],
        ),
      ];

      final searchLeaves = <CapabilityLeaf>[
        opLeaf(
          id: 'search',
          zh: '关键词 / 条件搜索',
          en: 'Keyword & filtered search',
          access: CapabilityAccess.read,
          candidates: const ['search'],
          detail: searchTargets.isEmpty
              ? null
              : (isZh
                    ? '支持对象：${searchTargets.map((t) => t.label).join(' / ')}'
                    : 'Targets: ${searchTargets.map((t) => t.label).join(' / ')}'),
        ),
        opLeaf(
          id: 'tagTools',
          zh: '标签联想 / 热门标签 / 标签详情',
          en: 'Tag autocomplete, trending & wiki',
          access: CapabilityAccess.read,
          candidates: const [
            'tagSuggestions',
            'trendingTags',
            'tagInfo',
            'tagRelations',
          ],
        ),
        if (description.search.inputs.isNotEmpty ||
            description.search.urlQueries.isNotEmpty)
          CapabilityLeaf(
            id: 'directInput',
            title: isZh ? '直达链接 / ID 识别跳转' : 'Direct URL & ID recognition',
            access: CapabilityAccess.read,
            supported:
                description.search.inputs.isNotEmpty ||
                description.search.urlQueries.isNotEmpty,
          ),
        if (manifest?.role == SourcePluginRole.imageSearch ||
            hasAny(const ['imageSearch', 'imageSearchPage']))
          opLeaf(
            id: 'imageSearch',
            zh: '以图搜图检索与翻页',
            en: 'Reverse image search & paging',
            access: CapabilityAccess.transfer,
            supportedOverride:
                ops.contains('imageSearch') &&
                description.imageSearch != null &&
                (manifest == null ||
                    manifest.role == SourcePluginRole.imageSearch &&
                        ImageSearchReviewPurpose.search.allowsProvider(
                          manifest.imageSearchProvider,
                        )),
            candidates: const ['imageSearch', 'imageSearchPage'],
          ),
      ];

      groups.add(
        CapabilityGroup(
          id: 'discovery',
          title: isZh ? '内容发现与浏览' : 'Browse & Discovery',
          icon: Icons.explore_outlined,
          subgroups: [
            CapabilityGroup(
              id: 'discovery.feeds',
              title: isZh ? '列表与详情' : 'Feeds & Details',
              icon: Icons.grid_view_outlined,
              leaves: discoveryLeaves,
            ),
            CapabilityGroup(
              id: 'discovery.search',
              title: isZh ? '搜索与标签' : 'Search & Tags',
              icon: Icons.search,
              leaves: searchLeaves,
            ),
          ],
        ),
      );

      // 2. Media & Playback
      final playback = PlaybackCapabilities(description);
      final videoLeaves = <CapabilityLeaf>[];
      if (playback.supported) {
        final operation = description.playback.operation;
        videoLeaves.add(
          opLeaf(
            id: 'playback',
            zh: '视频播放',
            en: 'Video playback',
            access: CapabilityAccess.read,
            candidates: [operation],
          ),
        );
      }
      for (final feature in VideoFeature.values) {
        final operation = playback.operation(feature);
        if (operation == null) continue;
        final (id, zh, en) = switch (feature) {
          VideoFeature.formats => ('mediaFormats', '视频画质与编码', 'Video formats'),
          VideoFeature.save => (
            'prepareVideoSave',
            '准备视频保存',
            'Prepare video export',
          ),
          VideoFeature.danmaku => (
            'videoDanmaku',
            '视频弹幕读取',
            'Video danmaku stream',
          ),
          VideoFeature.subtitles => (
            'videoSubtitles',
            '外挂字幕读取',
            'Subtitle tracks',
          ),
          VideoFeature.segments => (
            'videoCommunitySegments',
            '社区片段',
            'Community segments',
          ),
          VideoFeature.episodes => (
            'episodeDirectory',
            '选集目录',
            'Episode directory',
          ),
        };
        videoLeaves.add(
          opLeaf(
            id: id,
            zh: zh,
            en: en,
            access: feature == VideoFeature.save
                ? CapabilityAccess.local
                : CapabilityAccess.read,
            candidates: [operation],
            supportedOverride: feature == VideoFeature.save
                ? playback.offersSave
                : null,
          ),
        );
      }
      final policy = SourceMediaPolicy(description);
      final mediaImageLeaves = <CapabilityLeaf>[
        if (policy.explicit &&
            manifest?.permissions.contains('download') == true &&
            ops.contains('resolveMedia') &&
            const [
              'image',
              'animation',
            ].any((k) => policy.allows(k, SourceMediaUse.download)))
          CapabilityLeaf(
            id: 'mediaDownload',
            title: isZh ? '保存图片或动图' : 'Save images or animations',
            access: CapabilityAccess.transfer,
            supported: true,
            technicalIds: const ['mediaPolicy.uses.download'],
          ),
        opLeaf(
          id: 'resolveMedia',
          zh: '媒体资源与原图解析',
          en: 'Media & original asset resolution',
          access: CapabilityAccess.read,
          candidates: const ['resolveMedia'],
        ),
        opLeaf(
          id: 'annotations',
          zh: '图片注记 / 翻译框读取',
          en: 'Image notes & annotations',
          access: CapabilityAccess.read,
          candidates: const ['annotations', 'workAnnotations'],
          supportedOverride:
              hasAny(const ['annotations', 'workAnnotations']) ||
              (manifest?.requiredHostCapabilities.contains(
                    'media.annotations',
                  ) ??
                  false),
        ),
      ];
      final mediaSubgroups = <CapabilityGroup>[
        CapabilityGroup(
          id: 'media.image',
          title: isZh ? '图片、动图与保存' : 'Images, Animation & Download',
          icon: Icons.image_outlined,
          leaves: mediaImageLeaves,
        ),
        if (videoLeaves.isNotEmpty)
          CapabilityGroup(
            id: 'media.video',
            title: isZh ? '视频播放与扩展轨' : 'Video Playback & Tracks',
            icon: Icons.smart_display_outlined,
            leaves: videoLeaves,
          ),
      ];
      groups.add(
        CapabilityGroup(
          id: 'media',
          title: isZh ? '媒体解析与播放' : 'Media & Playback',
          icon: Icons.perm_media_outlined,
          subgroups: mediaSubgroups,
        ),
      );

      // 3. Creators & Social Relations
      final creatorReadLeaves = <CapabilityLeaf>[
        opLeaf(
          id: 'creator',
          zh: '创作者资料读取',
          en: 'Creator profile details',
          access: CapabilityAccess.read,
          candidates: const ['creator'],
        ),
        opLeaf(
          id: 'creatorWorks',
          zh: '创作者作品 / 视频列表',
          en: 'Creator works & videos',
          access: CapabilityAccess.read,
          candidates: [
            'creatorWorks',
            'creatorVideos',
            for (final stream in description.creatorStreams) stream.operation,
          ],
        ),
        opLeaf(
          id: 'creatorFavorites',
          zh: '创作者公开收藏读取',
          en: 'Creator public favorites',
          access: CapabilityAccess.read,
          candidates: const ['creatorBookmarks', 'creatorFavorites'],
        ),
        opLeaf(
          id: 'resolveCreator',
          zh: '主页链接解析作者身份',
          en: 'Resolve creator from profile URL',
          access: CapabilityAccess.read,
          candidates: const ['resolveCreator'],
        ),
        opLeaf(
          id: 'discoverCreatorLinks',
          zh: '跨站作者映射发现',
          en: 'Cross-site creator mapping discovery',
          access: CapabilityAccess.read,
          candidates: [
            if (description.creatorIntegration.discoveryOperation != null)
              description.creatorIntegration.discoveryOperation!,
            'discoverCreatorLinks',
          ],
        ),
      ];
      final socialReadLeaves = <CapabilityLeaf>[
        opLeaf(
          id: 'following',
          zh: '关注动态 / 新作流',
          en: 'Following activity feed',
          access: CapabilityAccess.read,
          candidates: const ['following'],
          supportedOverride:
              ops.contains('following') ||
              hasEntry((e) => '${e['id']}' == 'following'),
        ),
        opLeaf(
          id: 'followingCreators',
          zh: '关注作者列表读取',
          en: 'Followed creators list',
          access: CapabilityAccess.read,
          candidates: const [
            'followingCreators',
            'followingUsers',
            'creatorFollowing',
          ],
        ),
        opLeaf(
          id: 'creatorFans',
          zh: '粉丝列表读取',
          en: 'Followers / fans list',
          access: CapabilityAccess.read,
          candidates: const ['creatorFans'],
        ),
        opLeaf(
          id: 'followingGroups',
          zh: '关注分组与成员读取',
          en: 'Following groups & members',
          access: CapabilityAccess.read,
          candidates: const ['followingGroups', 'followingGroupMembers'],
        ),
      ];
      final followCanRead = ops.contains('followInfo');
      final socialWriteLeaves = <CapabilityLeaf>[
        opLeaf(
          id: 'follow',
          zh: '关注 / 取消关注作者',
          en: 'Follow & unfollow creators',
          access: followCanRead
              ? CapabilityAccess.readWrite
              : CapabilityAccess.write,
          candidates: const ['follow', 'followInfo'],
          supportedOverride: ops.contains('follow'),
        ),
        opLeaf(
          id: 'specialFollow',
          zh: '特别关注状态设置',
          en: 'Special follow status toggle',
          access: CapabilityAccess.readWrite,
          candidates: const [
            'setSpecialFollow',
            'specialFollowInfo',
            'confirmSpecialFollow',
          ],
          supportedOverride: ops.contains('setSpecialFollow'),
        ),
        opLeaf(
          id: 'setFollowingGroups',
          zh: '调整作者所属关注分组',
          en: 'Assign creator to following groups',
          access: CapabilityAccess.readWrite,
          candidates: const [
            'setFollowingGroups',
            'followingGroupForm',
            'confirmFollowingGroups',
          ],
          supportedOverride: ops.contains('setFollowingGroups'),
        ),
        opLeaf(
          id: 'manageFollowingGroups',
          zh: '创建 / 改名 / 删除关注分组',
          en: 'Create, rename & delete following groups',
          access: CapabilityAccess.write,
          candidates: const [
            'saveFollowingGroup',
            'deleteFollowingGroup',
            'followingGroupInfo',
            'confirmFollowingGroup',
            'followingGroupDeletionInfo',
            'confirmFollowingGroupDeletion',
          ],
          supportedOverride: hasAny(const [
            'saveFollowingGroup',
            'deleteFollowingGroup',
          ]),
        ),
      ];
      groups.add(
        CapabilityGroup(
          id: 'creators',
          title: isZh ? '创作者与社交关系' : 'Creators & Social',
          icon: Icons.people_outline,
          subgroups: [
            CapabilityGroup(
              id: 'creators.profile',
              title: isZh ? '创作者资料与跨站发现' : 'Profiles & Cross-Site Discovery',
              icon: Icons.person_search_outlined,
              leaves: creatorReadLeaves,
            ),
            CapabilityGroup(
              id: 'creators.socialRead',
              title: isZh ? '关注流与关系读取' : 'Following & Lists (Read)',
              icon: Icons.rss_feed_outlined,
              leaves: socialReadLeaves,
            ),
            CapabilityGroup(
              id: 'creators.socialWrite',
              title: isZh ? '关系变更写入' : 'Relationship Actions (Write)',
              icon: Icons.person_add_alt_1_outlined,
              leaves: socialWriteLeaves,
            ),
          ],
        ),
      );

      // 4. Interactions, Collections & Comments
      final favCanRead = hasAny(const [
        'bookmarkInfo',
        'videoFavoriteInfo',
        'favoriteInfo',
      ]);
      final likeCanRead = hasAny(const ['likeInfo', 'videoLikeInfo']);
      final collectionLeaves = <CapabilityLeaf>[
        opLeaf(
          id: 'favoritesRead',
          zh: '个人收藏 / 收藏夹读取',
          en: 'Read remote favorites & folders',
          access: CapabilityAccess.read,
          candidates: const [
            'favorites',
            'imageFavoriteItems',
            'videoFavoriteFolders',
            'videoFavoriteFolderItems',
          ],
          supportedOverride:
              hasAny(const [
                'favorites',
                'imageFavoriteItems',
                'videoFavoriteFolders',
                'videoFavoriteFolderItems',
              ]) ||
              hasEntry((e) => '${e['id']}' == 'favorites'),
        ),
        opLeaf(
          id: 'favoriteWrite',
          zh: '作品 / 视频收藏与取消收藏',
          en: 'Bookmark / favorite works & videos',
          access: favCanRead
              ? CapabilityAccess.readWrite
              : CapabilityAccess.write,
          candidates: const [
            'favorite',
            'bookmark',
            'videoFavorite',
            'bookmarkInfo',
            'videoFavoriteInfo',
            'confirmVideoFavorite',
          ],
          supportedOverride: hasAny(const [
            'favorite',
            'bookmark',
            'videoFavorite',
          ]),
        ),
        if (hasEntry((e) => e['id'] == 'watchLater'))
          CapabilityLeaf(
            id: 'watchLaterList',
            title: isZh ? '稍后再看列表浏览' : 'Browse Watch Later list',
            access: CapabilityAccess.read,
            supported: hasEntry((e) => '${e['id']}' == 'watchLater'),
            technicalIds: const ['entries:watchLater'],
          ),
        opLeaf(
          id: 'watchLater',
          zh: '稍后再看加入 / 移出',
          en: 'Add or remove Watch Later',
          access: CapabilityAccess.readWrite,
          candidates: const [
            'videoWatchLater',
            'videoWatchLaterInfo',
            'confirmVideoWatchLater',
          ],
          supportedOverride: ops.contains('videoWatchLater'),
        ),
        opLeaf(
          id: 'seasonFollow',
          zh: '追番 / 追剧状态管理',
          en: 'Follow / unfollow anime & series',
          access: CapabilityAccess.readWrite,
          candidates: const [
            'seasonFollow',
            'seasonFollowInfo',
            'confirmSeasonFollow',
          ],
          supportedOverride: ops.contains('seasonFollow'),
        ),
        opLeaf(
          id: 'like',
          zh: '作品 / 视频点赞',
          en: 'Like works & videos',
          access: likeCanRead
              ? CapabilityAccess.readWrite
              : CapabilityAccess.write,
          candidates: const [
            'like',
            'videoLike',
            'likeInfo',
            'videoLikeInfo',
            'confirmVideoLike',
          ],
          supportedOverride: hasAny(const ['like', 'videoLike']),
        ),
        opLeaf(
          id: 'videoCoin',
          zh: '视频投币',
          en: 'Give coins to videos',
          access: CapabilityAccess.readWrite,
          candidates: const ['videoCoin', 'videoCoinInfo', 'confirmVideoCoin'],
          supportedOverride: ops.contains('videoCoin'),
        ),
        opLeaf(
          id: 'videoTriple',
          zh: '一键三连（点赞 + 投币 + 收藏）',
          en: 'Triple action (Like + Coin + Favorite)',
          access: CapabilityAccess.readWrite,
          candidates: const [
            'videoTriple',
            'videoTripleInfo',
            'confirmVideoTriple',
          ],
          supportedOverride: ops.contains('videoTriple'),
        ),
      ];

      final comments = SourceComments(description);
      final editor = description.commentEditor;
      final send = editor['operation'] as String? ?? 'sendComment';
      final canSend = comments.send != null;
      final upload = jsonMap(editor['imageUpload']);
      final commentLeaves = <CapabilityLeaf>[
        opLeaf(
          id: 'commentsRead',
          zh: '评论列表与回复串读取',
          en: 'Read comments & reply threads',
          access: CapabilityAccess.read,
          candidates: [
            comments.read ?? 'comments',
            if (comments.replies case final replies?) replies,
          ],
          supportedOverride: comments.read != null,
        ),
        opLeaf(
          id: 'commentHelpers',
          zh: '评论表情包与 @提及联想',
          en: 'Comment emotes & @mention suggestions',
          access: CapabilityAccess.read,
          candidates: const ['commentEmotes', 'commentMentions'],
        ),
        opLeaf(
          id: 'sendComment',
          zh: '发表评论与回复',
          en: 'Post comments & replies',
          access: CapabilityAccess.write,
          candidates: [send],
          supportedOverride: canSend,
        ),
        if (upload.isNotEmpty)
          CapabilityLeaf(
            id: 'commentImageUpload',
            title: isZh ? '评论附带图片上传' : 'Upload images in comments',
            access: CapabilityAccess.transfer,
            supported:
                canSend &&
                (manifest?.permissions.contains('commentUpload') ?? false),
            technicalIds: const ['commentUpload'],
          ),
        opLeaf(
          id: 'likeComment',
          zh: '评论点赞 / 取消点赞',
          en: 'Like & unlike comments',
          access: CapabilityAccess.readWrite,
          candidates: const ['likeComment', 'commentState'],
          supportedOverride: ops.contains('likeComment'),
        ),
        opLeaf(
          id: 'deleteComment',
          zh: '删除本人评论',
          en: 'Delete own comments',
          access: CapabilityAccess.write,
          candidates: const ['deleteComment', 'commentExistence'],
          supportedOverride: ops.contains('deleteComment'),
        ),
      ];

      // Collect any plugin-specific declared interactions or actions not already tracked.
      final extraLeaves = <CapabilityLeaf>[];
      final seenExtra = <String>{};
      for (final interaction in description.interactions) {
        if (trackedOps.contains(interaction.operation)) continue;
        if (!seenExtra.add('interaction:${interaction.id}')) continue;
        extraLeaves.add(
          CapabilityLeaf(
            id: 'interaction:${interaction.id}',
            title: interaction.label,
            access: CapabilityAccess.readWrite,
            supported:
                interaction.enabled &&
                ops.contains(interaction.operation) &&
                (interaction.read.isEmpty || ops.contains(interaction.read)),
            detail: interaction.enabled ? null : interaction.disabledReason,
            technicalIds: [interaction.read, interaction.operation],
          ),
        );
      }
      for (final action in description.actions) {
        final binding = SourceActionBinding(action);
        final op = binding.operation;
        final read = binding.read;
        final id = '${action['id'] ?? op ?? ''}';
        if (id.isEmpty) continue;
        if (op != null && trackedOps.contains(op)) continue;
        if (binding.page && (op == comments.read || id == 'comments')) continue;
        if (!seenExtra.add('action:$id')) continue;
        final label = '${action['label'] ?? id}';
        final access = binding.writes
            ? (read == null
                  ? CapabilityAccess.write
                  : CapabilityAccess.readWrite)
            : action['page'] == true
            ? CapabilityAccess.read
            : CapabilityAccess.action;
        extraLeaves.add(
          CapabilityLeaf(
            id: 'action:$id',
            title: label,
            access: access,
            supported:
                binding.declaredBy(description) &&
                (!binding.page || !requiresIsolatedExecution(description, op!)),
            detail: action['disabledReason'] as String?,
            technicalIds: [if (read != null) read, if (op != null) op],
          ),
        );
      }

      for (final action in description.externalActions) {
        extraLeaves.add(
          CapabilityLeaf(
            id: 'external:${action.id}',
            title: action.label,
            access: action.submit == null
                ? CapabilityAccess.read
                : CapabilityAccess.readWrite,
            supported:
                ops.contains(action.prepare) &&
                (action.submit == null || ops.contains(action.submit)),
            technicalIds: [
              action.prepare,
              if (action.submit != null) action.submit!,
            ],
          ),
        );
      }
      groups.add(
        CapabilityGroup(
          id: 'interactions',
          title: isZh ? '互动、收藏与评论' : 'Interactions, Favorites & Comments',
          icon: Icons.favorite_outline,
          subgroups: [
            CapabilityGroup(
              id: 'interactions.library',
              title: isZh ? '收藏、稍后再看与点赞' : 'Favorites, Watch Later & Likes',
              icon: Icons.bookmark_border,
              leaves: collectionLeaves,
            ),
            CapabilityGroup(
              id: 'interactions.comments',
              title: isZh ? '评论与回复' : 'Comments & Replies',
              icon: Icons.chat_bubble_outline,
              leaves: commentLeaves,
            ),
            if (extraLeaves.isNotEmpty)
              CapabilityGroup(
                id: 'interactions.extra',
                title: isZh ? '其他站点扩展行为' : 'Additional Site Actions',
                icon: Icons.extension_outlined,
                leaves: extraLeaves,
              ),
          ],
        ),
      );

      // 5. Account & Sandbox Permissions
      final accountLeaves = <CapabilityLeaf>[
        opLeaf(
          id: 'authWrite',
          zh: '账号登录 / 令牌刷新 / 退出',
          en: 'Sign in, token refresh & sign out',
          access: CapabilityAccess.action,
          candidates: const [
            'beginAuth',
            'completeAuth',
            'pollAuth',
            'refreshAuth',
            'logout',
          ],
        ),
        opLeaf(
          id: 'authRead',
          zh: '账号身份与状态校验',
          en: 'Account identity verification',
          access: CapabilityAccess.read,
          candidates: const ['accountInfo', 'identityAuth'],
        ),
        if (backupLists.isNotEmpty)
          CapabilityLeaf(
            id: 'accountBackup',
            title: isZh ? '账号远程收藏/关注备份导出' : 'Account backup export',
            access: CapabilityAccess.local,
            supported: true,
            technicalIds: [for (final list in backupLists) 'backup:$list'],
          ),
      ];

      final settingsLeaves = <CapabilityLeaf>[
        for (final field in description.settings.fields)
          if (field['label'] case final String label when label.isNotEmpty)
            CapabilityLeaf(
              id: 'setting:${field['key']}',
              title: label,
              access: CapabilityAccess.local,
              supported: true,
              technicalIds: ['${field['key']}'],
            ),
      ];
      final permissionLeaves = _manifestPermissionLeaves(manifest, isZh: isZh);
      groups.add(
        CapabilityGroup(
          id: 'account',
          title: isZh ? '账号授权与沙箱底层权限' : 'Account & Sandbox Permissions',
          icon: Icons.verified_user_outlined,
          subgroups: [
            CapabilityGroup(
              id: 'account.session',
              title: isZh ? '认证与账号数据' : 'Auth & Account Data',
              icon: Icons.key_outlined,
              leaves: accountLeaves,
            ),
            if (settingsLeaves.isNotEmpty)
              CapabilityGroup(
                id: 'account.settings',
                title: isZh ? '插件设置' : 'Plugin settings',
                icon: Icons.tune,
                leaves: settingsLeaves,
              ),
            if (permissionLeaves.isNotEmpty)
              CapabilityGroup(
                id: 'account.sandbox',
                title: isZh
                    ? '插件沙箱底层授权（Manifest）'
                    : 'Sandbox Grants (Manifest)',
                icon: Icons.shield_outlined,
                leaves: permissionLeaves,
              ),
          ],
        ),
      );
    } else if (manifest != null) {
      final permissionLeaves = _manifestPermissionLeaves(manifest, isZh: isZh);
      if (permissionLeaves.isNotEmpty) {
        groups.add(
          CapabilityGroup(
            id: 'account.sandboxOnly',
            title: isZh ? '沙箱底层权限（静态清单）' : 'Sandbox Grants (Static Manifest)',
            icon: Icons.shield_outlined,
            leaves: permissionLeaves,
          ),
        );
      }
    }

    return PluginCapabilityProfile(
      groups: [
        for (final group in groups)
          if (group.filtered(CapabilityFilter.all) case final declared?)
            declared,
      ],
    );
  }

  static List<CapabilityLeaf> _manifestPermissionLeaves(
    PluginManifest? manifest, {
    required bool isZh,
  }) {
    if (manifest == null || manifest.permissions.isEmpty) return const [];
    const catalog = <String, ({String zh, String en})>{
      'http': (
        zh: '受控网络请求（仅限声明域名）',
        en: 'Scoped HTTP requests (declared domains only)',
      ),
      'auth': (
        zh: '登录认证流程（WebView / OAuth / 扫码）',
        en: 'Interactive auth flow (WebView / OAuth / QR)',
      ),
      'secrets': (
        zh: '实例隔离安全凭据存储',
        en: 'Instance-isolated secure credential storage',
      ),
      'download': (
        zh: '保存媒体文件到本地图库/下载目录',
        en: 'Save media files to local storage',
      ),
      'media': (zh: '读取设备相册媒体库', en: 'Read device media gallery'),
      'documents': (
        zh: '读取用户授权目录文件',
        en: 'Read authorized document directories',
      ),
      'webdav': (zh: 'WebDAV 远端目录读取', en: 'Read WebDAV remote directories'),
      'smb': (zh: 'SMB 局域网共享目录读取', en: 'Read SMB LAN shared directories'),
      'upload': (
        zh: '受控单次图片上传（以图搜图）',
        en: 'Scoped single-image upload (reverse search)',
      ),
      'commentUpload': (zh: '评论配图上传', en: 'Upload images inside comments'),
      'compute': (zh: '受限本地计算任务', en: 'Bounded local compute'),
    };
    final sorted = manifest.permissions.toList()..sort();
    return [
      for (final permission in sorted)
        CapabilityLeaf(
          id: 'perm:$permission',
          title: isZh
              ? (catalog[permission]?.zh ?? '权限：$permission')
              : (catalog[permission]?.en ?? 'Permission: $permission'),
          access: CapabilityAccess.permission,
          supported: true,
          technicalIds: [permission],
        ),
    ];
  }
}
