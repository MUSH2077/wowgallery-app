import '../../core/haptics.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import 'gallery_creator_display.dart';
import 'source_branding.dart';
import 'source_identity_icon.dart';
import 'creator_route_preview.dart';
import 'source_widgets.dart';

/// Shared capability-driven account identity model for the unified personal
/// page template. Never exposes credentials or secrets.
class SourcePersonalAccountSummary {
  const SourcePersonalAccountSummary({
    required this.displayName,
    this.accountId,
    this.identityLabel,
    this.avatarUrl,
    this.level,
    this.signedIn = false,
  });

  final String displayName;
  final String? accountId;
  final String? identityLabel;
  final String? avatarUrl;
  final int? level;
  final bool signedIn;
}

/// Resolves a concise semantic icon for a personal destination using only its
/// declared icon token, kind, and generic entry/id metadata.
IconData personalDestinationIcon(
  SourceDestination destination,
  SourceDescription description,
) {
  if (destination.kind == 'history') return Icons.history_rounded;
  // SDK 1 reused the bookmark glyph for these three distinct destinations.
  final token = destination.icon == 'bookmark'
      ? switch (destination.id) {
          'watchLater' => 'watchLater',
          'bangumiFollow' => 'season',
          'videoFavorites' => 'videoLibrary',
          _ => destination.icon,
        }
      : destination.icon;
  final glyph = switch (token) {
    'history' => Icons.history_rounded,
    'watchLater' => Icons.watch_later_outlined,
    'season' => Icons.live_tv_rounded,
    'videoLibrary' => Icons.video_library_outlined,
    'subscriptions' => Icons.subscriptions_outlined,
    'activity' => Icons.timeline_rounded,
    'creators' => Icons.people_outline_rounded,
    'bookmark' || 'favorites' => Icons.bookmarks_outlined,
    'gallery' => Icons.photo_library_outlined,
    'collections' => Icons.folder_special_outlined,
    'tags' => Icons.sell_outlined,
    _ => null,
  };
  if (glyph != null) return glyph;
  final firstEntry = destination.entries.firstOrNull;
  final template = description.capabilities.template(firstEntry);
  return switch (template) {
    'collections' => Icons.folder_special_outlined,
    'creators' => Icons.people_outline_rounded,
    'tags' => Icons.sell_outlined,
    _ => Icons.grid_view_rounded,
  };
}

/// Builds a concise capability-driven subtitle for a personal destination card.
String personalDestinationSubtitle(
  SourceDestination destination,
  SourceDescription description, {
  required bool isZh,
}) {
  if (destination.kind == 'history') {
    return isZh ? '本机浏览记录' : 'Local history';
  }
  if (destination.entries.length > 1) {
    final labels = [
      for (final entryId in destination.entries)
        for (final entry in description.capabilities.entries)
          if (entry['id'] == entryId && '${entry['label'] ?? ''}'.isNotEmpty)
            '${entry['label']}',
    ];
    if (labels.length > 1) {
      return labels.take(3).join(' · ');
    }
  }
  final firstEntry = destination.entries.firstOrNull;
  final id = destination.id.toLowerCase();
  if (id.contains('history')) {
    return isZh ? '远端观看记录' : 'Remote history';
  }
  if (id.contains('watchlater') || id.contains('watch_later')) {
    return isZh ? '待看视频列表' : 'Queued to watch';
  }
  if (id.contains('bangumi')) {
    return isZh ? '追番与追剧' : 'Followed series';
  }
  final template = description.capabilities.template(firstEntry);
  return switch (template) {
    'collections' => isZh ? '收藏夹与合集' : 'Folders & lists',
    'creators' => isZh ? '关注与创作者' : 'Creators',
    'tags' => isZh ? '标签与分类' : 'Tags',
    _ => isZh ? '内容列表' : 'Items',
  };
}

/// Resolves the best-effort public account summary for a source instance.
Future<SourcePersonalAccountSummary> loadPersonalAccountSummary(
  SourceRegistry registry,
  String instanceId,
  SourceDescription description, {
  PluginCancellation? cancellation,
}) async {
  final instance = registry.store.metadata(instanceId);
  final sourceName = instance?.name ?? instanceId;
  SourceAccountSummary summary;
  try {
    summary = await registry.accountSummary(
      instanceId,
      description,
      refresh: true,
      cancellation: cancellation,
    );
  } on PluginExecutionException catch (error) {
    if (error.code != 'auth_changed' && !(cancellation?.isCancelled ?? false)) {
      rethrow;
    }
    return SourcePersonalAccountSummary(displayName: sourceName);
  }
  final accountId = summary.id;
  final displayName = summary.name;
  final identityLabel = accountId.isEmpty
      ? null
      : galleryCreatorPublicIdentity(
          {
            'id': accountId,
            'name': displayName.isEmpty ? sourceName : displayName,
          },
          instanceId: instanceId,
          pluginId: instance?.pluginId,
        );

  return SourcePersonalAccountSummary(
    displayName: displayName.isEmpty ? sourceName : displayName,
    accountId: accountId.isEmpty ? null : accountId,
    identityLabel: identityLabel,
    avatarUrl: summary.avatarUrl,
    level: summary.level,
    signedIn: summary.state == SourceAccountState.verified,
  );
}

/// Unified personal space hub rendered for sources with multiple personal
/// destinations (e.g., Bilibili's 6 personal sections or AutoGallery's 3).
class SourcePersonalHub extends ConsumerStatefulWidget {
  const SourcePersonalHub({
    required this.registry,
    required this.instanceId,
    required this.description,
    required this.destinations,
    required this.onOpenDestination,
    required this.onOpenSettings,
    this.onRefresh,
    super.key,
  });

  final SourceRegistry registry;
  final String instanceId;
  final SourceDescription description;
  final List<SourceDestination> destinations;
  final ValueChanged<SourceDestination> onOpenDestination;
  final VoidCallback onOpenSettings;
  final Future<void> Function()? onRefresh;

  @override
  ConsumerState<SourcePersonalHub> createState() => _SourcePersonalHubState();
}

class _SourcePersonalHubState extends ConsumerState<SourcePersonalHub> {
  SourcePersonalAccountSummary? _account;
  PluginCancellation? _cancellation;
  String? _sessionContext;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAccount());
  }

  @override
  void didUpdateWidget(covariant SourcePersonalHub oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextContext = widget.registry.browseSessionContext(widget.instanceId);
    if (oldWidget.instanceId != widget.instanceId ||
        oldWidget.description != widget.description ||
        _sessionContext != nextContext) {
      _account = null;
      unawaited(_loadAccount());
    }
  }

  @override
  void dispose() {
    _cancellation?.cancel();
    super.dispose();
  }

  Future<void> _loadAccount() async {
    _cancellation?.cancel();
    final token = PluginCancellation();
    _cancellation = token;
    _sessionContext = widget.registry.browseSessionContext(widget.instanceId);
    final summary = await loadPersonalAccountSummary(
      widget.registry,
      widget.instanceId,
      widget.description,
      cancellation: token,
    );
    if (!mounted ||
        token.isCancelled ||
        _sessionContext !=
            widget.registry.browseSessionContext(widget.instanceId)) {
      return;
    }
    setState(() => _account = summary);
  }

  Future<void> _handleRefresh() async {
    await widget.onRefresh?.call();
    await _loadAccount();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final brand = ref
        .watch(sourceBrandingProvider(widget.instanceId))
        .asData
        ?.value;
    final brandColors = SourceBrandColors.resolve(theme, brand);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final canOpenOwnSpace =
        _account?.accountId != null &&
        widget.description.capabilities.supports('creator');

    return RefreshIndicator(
      onRefresh: _handleRefresh,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 300 && textScale <= 1.5
              ? 2
              : 1;
          return CustomScrollView(
            key: const ValueKey('source-personal-hub'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  WowDesignTokens.space16,
                  WowDesignTokens.space12,
                  WowDesignTokens.space16,
                  WowDesignTokens.space16,
                ),
                sliver: SliverToBoxAdapter(
                  child: _PersonalIdentityHeroCard(
                    registry: widget.registry,
                    instanceId: widget.instanceId,
                    account: _account,
                    brandColors: brandColors,
                    sectionCount: widget.destinations.length,
                    onTapProfile: canOpenOwnSpace
                        ? () {
                            unawaited(WowHaptics.selectionClick());
                            context.push(
                              creatorPath(
                                widget.instanceId,
                                _account!.accountId!,
                              ),
                              extra: CreatorRoutePreview.capture(
                                registry: widget.registry,
                                ref: CreatorRef(
                                  widget.instanceId,
                                  _account!.accountId!,
                                ),
                                creator: {
                                  'id': _account!.accountId!,
                                  'displayName': _account!.displayName,
                                  if (_account!.avatarUrl != null)
                                    'avatarUrl': _account!.avatarUrl,
                                },
                              ),
                            );
                          }
                        : null,
                    onOpenSettings: () {
                      unawaited(WowHaptics.selectionClick());
                      widget.onOpenSettings();
                    },
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  WowDesignTokens.space16,
                  0,
                  WowDesignTokens.space16,
                  WowDesignTokens.space8,
                ),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      Text(
                        isZh ? '我的空间' : 'Personal space',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: tokens.muted,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        isZh
                            ? '${widget.destinations.length} 个分区'
                            : '${widget.destinations.length} sections',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: tokens.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: wowScrollPadding(
                  context,
                  const EdgeInsets.fromLTRB(
                    WowDesignTokens.space16,
                    0,
                    WowDesignTokens.space16,
                    WowDesignTokens.space24,
                  ),
                ),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: WowDesignTokens.space12,
                    crossAxisSpacing: WowDesignTokens.space12,
                    mainAxisExtent: columns == 1
                        ? (82 * textScale.clamp(1.0, 2.0))
                        : (106 * textScale.clamp(1.0, 1.5)),
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final destination = widget.destinations[index];
                    return _PersonalDestinationTile(
                      destination: destination,
                      description: widget.description,
                      brandColors: brandColors,
                      isZh: isZh,
                      compactRow: columns == 1,
                      onTap: () {
                        unawaited(WowHaptics.selectionClick());
                        widget.onOpenDestination(destination);
                      },
                    );
                  }, childCount: widget.destinations.length),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PersonalIdentityHeroCard extends StatelessWidget {
  const _PersonalIdentityHeroCard({
    required this.registry,
    required this.instanceId,
    required this.account,
    required this.brandColors,
    required this.sectionCount,
    required this.onTapProfile,
    required this.onOpenSettings,
  });

  final SourceRegistry registry;
  final String instanceId;
  final SourcePersonalAccountSummary? account;
  final SourceBrandColors brandColors;
  final int sectionCount;
  final VoidCallback? onTapProfile;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final dark = theme.brightness == Brightness.dark;
    final sourceName = registry.store.metadata(instanceId)?.name ?? instanceId;
    final displayName = account?.displayName ?? sourceName;
    final accentFg = sourceContrast(
      brandColors.background,
      preferred: brandColors.foreground,
    );

    final cardBody = Container(
      key: const ValueKey('personal-hub-identity-card'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              brandColors.background.withValues(alpha: dark ? 0.30 : 0.48),
              tokens.surface,
            ),
            tokens.surface,
          ],
        ),
        borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
        border: Border.all(
          color: brandColors.foreground.withValues(alpha: 0.24),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
          onTap: onTapProfile,
          child: Padding(
            padding: const EdgeInsets.all(WowDesignTokens.space16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _PersonalAvatar(
                  registry: registry,
                  instanceId: instanceId,
                  avatarUrl: account?.avatarUrl,
                  brandColors: brandColors,
                  accentFg: accentFg,
                  size: 54,
                ),
                const SizedBox(width: WowDesignTokens.space12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (account?.identityLabel != null)
                            SourceIdentityTag(
                              instanceId,
                              account!.identityLabel!,
                              key: const ValueKey('personal-hub-identity-tag'),
                              maxWidth: 160,
                            ),
                          if (account?.level != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.subtle,
                                borderRadius: BorderRadius.circular(
                                  WowDesignTokens.pillRadius,
                                ),
                              ),
                              child: Text(
                                'Lv.${account!.level}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          if (account?.identityLabel == null)
                            Text(
                              sourceName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.muted,
                              ),
                            ),
                        ],
                      ),
                      if (onTapProfile != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          isZh ? '点击查看个人主页' : 'Tap to view profile',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: WowDesignTokens.space8),
                IconButton(
                  key: const ValueKey('personal-hub-settings-button'),
                  tooltip: ht('hSettings433'),
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: onOpenSettings,
                  icon: Icon(
                    Icons.manage_accounts_outlined,
                    color: tokens.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return onTapProfile == null
        ? cardBody
        : WowPressScale(enabled: true, child: cardBody);
  }
}

class _PersonalAvatar extends StatelessWidget {
  const _PersonalAvatar({
    required this.registry,
    required this.instanceId,
    required this.avatarUrl,
    required this.brandColors,
    required this.accentFg,
    required this.size,
  });

  final SourceRegistry registry;
  final String instanceId;
  final String? avatarUrl;
  final SourceBrandColors brandColors;
  final Color accentFg;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (avatarUrl != null && avatarUrl!.isNotEmpty) {
      return ClipOval(
        child: SizedBox.square(
          dimension: size,
          child: SourceImage(
            registry: registry,
            ref: AssetRef(
              WorkRef(instanceId, '__personal_account__'),
              'avatar',
              quality: 'thumbnail',
            ),
            asset: {'thumbnailUrl': avatarUrl},
            fit: BoxFit.cover,
          ),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: brandColors.background,
        shape: BoxShape.circle,
        border: Border.all(
          color: brandColors.foreground.withValues(alpha: 0.35),
        ),
      ),
      child: SourceIdentityIcon(instanceId, size: size * 0.52),
    );
  }
}

class _PersonalDestinationTile extends StatelessWidget {
  const _PersonalDestinationTile({
    required this.destination,
    required this.description,
    required this.brandColors,
    required this.isZh,
    required this.compactRow,
    required this.onTap,
  });

  final SourceDestination destination;
  final SourceDescription description;
  final SourceBrandColors brandColors;
  final bool isZh;
  final bool compactRow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final iconData = personalDestinationIcon(destination, description);
    final subtitle = personalDestinationSubtitle(
      destination,
      description,
      isZh: isZh,
    );
    final iconFg = sourceContrast(
      brandColors.background,
      preferred: brandColors.foreground,
    );

    final iconBox = Container(
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: brandColors.background,
        borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
        border: Border.all(
          color: brandColors.foreground.withValues(alpha: 0.28),
        ),
      ),
      child: Icon(iconData, size: 20, color: iconFg),
    );

    return WowPressScale(
      child: Semantics(
        button: true,
        label: destination.label,
        child: Material(
          key: ValueKey('personal-hub-tile:${destination.id}'),
          color: tokens.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
            side: BorderSide(color: tokens.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(WowDesignTokens.space12),
              child: compactRow
                  ? Row(
                      children: [
                        iconBox,
                        const SizedBox(width: WowDesignTokens.space12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                destination.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: tokens.muted,
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            iconBox,
                            const Spacer(),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: tokens.muted,
                            ),
                          ],
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              destination.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: tokens.muted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact identity banner placed above single-destination personal feeds
/// (e.g., Pixiv favorites, Danbooru favorites, X saved) so users still see
/// unified personal context with zero extra taps.
class SourcePersonalIdentityBanner extends ConsumerStatefulWidget {
  const SourcePersonalIdentityBanner({
    required this.registry,
    required this.instanceId,
    required this.description,
    required this.onOpenSettings,
    super.key,
  });

  final SourceRegistry registry;
  final String instanceId;
  final SourceDescription description;
  final VoidCallback onOpenSettings;

  @override
  ConsumerState<SourcePersonalIdentityBanner> createState() =>
      _SourcePersonalIdentityBannerState();
}

class _SourcePersonalIdentityBannerState
    extends ConsumerState<SourcePersonalIdentityBanner> {
  SourcePersonalAccountSummary? _account;
  PluginCancellation? _cancellation;
  String? _sessionContext;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant SourcePersonalIdentityBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextContext = widget.registry.browseSessionContext(widget.instanceId);
    if (oldWidget.instanceId != widget.instanceId ||
        _sessionContext != nextContext) {
      _account = null;
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _cancellation?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    _cancellation?.cancel();
    final token = PluginCancellation();
    _cancellation = token;
    _sessionContext = widget.registry.browseSessionContext(widget.instanceId);
    final summary = await loadPersonalAccountSummary(
      widget.registry,
      widget.instanceId,
      widget.description,
      cancellation: token,
    );
    if (!mounted ||
        token.isCancelled ||
        _sessionContext !=
            widget.registry.browseSessionContext(widget.instanceId)) {
      return;
    }
    setState(() => _account = summary);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final brand = ref
        .watch(sourceBrandingProvider(widget.instanceId))
        .asData
        ?.value;
    final brandColors = SourceBrandColors.resolve(theme, brand);
    final accentFg = sourceContrast(
      brandColors.background,
      preferred: brandColors.foreground,
    );
    final sourceName =
        widget.registry.store.metadata(widget.instanceId)?.name ??
        widget.instanceId;
    final displayName = _account?.displayName ?? sourceName;
    final canOpenOwnSpace =
        _account?.accountId != null &&
        widget.description.capabilities.supports('creator');

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WowDesignTokens.space16,
        WowDesignTokens.space8,
        WowDesignTokens.space16,
        WowDesignTokens.space8,
      ),
      child: Material(
        key: const ValueKey('personal-inline-identity-banner'),
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
          side: BorderSide(color: tokens.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: canOpenOwnSpace
              ? () {
                  unawaited(WowHaptics.selectionClick());
                  context.push(
                    creatorPath(widget.instanceId, _account!.accountId!),
                  );
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: WowDesignTokens.space12,
              vertical: WowDesignTokens.space8,
            ),
            child: Row(
              children: [
                _PersonalAvatar(
                  registry: widget.registry,
                  instanceId: widget.instanceId,
                  avatarUrl: _account?.avatarUrl,
                  brandColors: brandColors,
                  accentFg: accentFg,
                  size: 36,
                ),
                const SizedBox(width: WowDesignTokens.space12),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (_account?.identityLabel != null)
                        SourceIdentityTag(
                          widget.instanceId,
                          _account!.identityLabel!,
                          maxWidth: 140,
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: ht('hSettings433'),
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: Icon(
                    Icons.manage_accounts_outlined,
                    size: 20,
                    color: tokens.muted,
                  ),
                  onPressed: () {
                    unawaited(WowHaptics.selectionClick());
                    widget.onOpenSettings();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Clean sign-in prompt card shown on the personal tab when account-only
/// destinations are unavailable until the user signs in.
class SourcePersonalSignedOutCard extends ConsumerWidget {
  const SourcePersonalSignedOutCard({
    required this.registry,
    required this.instanceId,
    required this.onOpenSettings,
    super.key,
  });

  final SourceRegistry registry;
  final String instanceId;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final brand = ref.watch(sourceBrandingProvider(instanceId)).asData?.value;
    final brandColors = SourceBrandColors.resolve(theme, brand);
    final sourceName = registry.store.metadata(instanceId)?.name ?? instanceId;
    final ctaFg = sourceContrast(brandColors.foreground);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(WowDesignTokens.space24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Container(
            key: const ValueKey('personal-signed-out-card'),
            padding: const EdgeInsets.all(WowDesignTokens.space24),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: brandColors.background,
                    shape: BoxShape.circle,
                  ),
                  child: SourceIdentityIcon(instanceId, size: 30),
                ),
                const SizedBox(height: WowDesignTokens.space16),
                Text(
                  sourceName,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: WowDesignTokens.space8),
                Text(
                  ht('hSourceSignIn'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.muted,
                  ),
                ),
                const SizedBox(height: WowDesignTokens.space20),
                WowPressScale(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: brandColors.foreground,
                      foregroundColor: ctaFg,
                      minimumSize: const Size(160, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          WowDesignTokens.pillRadius,
                        ),
                      ),
                    ),
                    onPressed: () {
                      unawaited(WowHaptics.selectionClick());
                      onOpenSettings();
                    },
                    icon: const Icon(Icons.person_outline_rounded, size: 20),
                    label: Text(ht('hSourceSignIn')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a unified action sheet to jump directly between personal subpages
/// without returning to the personal hub first.
Future<SourceDestination?> showPersonalSubpageSwitcher(
  BuildContext context, {
  required SourceDescription description,
  required List<SourceDestination> destinations,
  required String? currentDestinationId,
}) {
  final isZh = HostStrings.locale.languageCode == 'zh';
  return showWowActionSheet<SourceDestination>(
    context: context,
    builder: (sheetContext) {
      final scheme = Theme.of(sheetContext).colorScheme;
      return WowActionSheet(
        title: isZh ? '切换个人分区' : 'Switch personal section',
        sections: [
          WowActionSection(
            children: [
              for (final dest in destinations)
                ListTile(
                  key: ValueKey('personal-switcher-item:${dest.id}'),
                  leading: Icon(
                    personalDestinationIcon(dest, description),
                    color: dest.id == currentDestinationId
                        ? scheme.primary
                        : null,
                  ),
                  title: Text(
                    dest.label,
                    style: dest.id == currentDestinationId
                        ? TextStyle(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          )
                        : null,
                  ),
                  subtitle: Text(
                    personalDestinationSubtitle(dest, description, isZh: isZh),
                  ),
                  trailing: dest.id == currentDestinationId
                      ? Icon(Icons.check_rounded, color: scheme.primary)
                      : null,
                  onTap: () => Navigator.of(sheetContext).pop(dest),
                ),
            ],
          ),
        ],
      );
    },
  );
}
