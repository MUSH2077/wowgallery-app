import '../../../core/host_strings.dart';
import '../../../shared/widgets/wow_toast.dart';
import '../../../shared/widgets/wow_markdown.dart';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../../core/design_tokens.dart';
import '../../../core/paged_feed_controller.dart';
import '../../../core/visual_quality_tier.dart';
import '../../../shared/widgets/motion/wow_motion.dart';
import '../../../shared/widgets/wow_components.dart';
import '../../../shared/widgets/wow_hierarchy_rails.dart';
import '../../../shared/widgets/shaders/wow_2d_shaders.dart';
import '../gallery_preview_origin.dart';
import 'surface_controller.dart';
import 'surface_spec.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

typedef SurfaceActionCallback = Future<void> Function(SurfaceActionSpec action);
typedef SurfaceMediaActionCallback =
    Future<void> Function(
      SurfaceActionSpec action,
      GalleryPreviewOrigin? origin,
    );
typedef SurfaceImageBuilder =
    Widget Function(
      BuildContext context,
      SurfaceImageRef image, {
      String? itemId,
      BoxFit fit,
      bool isAvatar,
    });

/// Virtualized Sliver renderer for plugin-declared 2D surfaces.
/// Applies host theme tokens, dynamic color, and tier-aware 2D glass shaders.
class SurfaceRenderer extends StatelessWidget {
  const SurfaceRenderer({
    super.key,
    required this.controller,
    required this.onAction,
    this.onMediaAction,
    this.imageBuilder,
    this.tier = VisualQualityTier.tier2High,
    this.showDiagnostics = false,
  });

  final SurfaceController controller;
  final SurfaceActionCallback onAction;
  final SurfaceMediaActionCallback? onMediaAction;
  final SurfaceImageBuilder? imageBuilder;
  final VisualQualityTier tier;
  final bool showDiagnostics;

  Future<void> _dispatchMediaAction(
    SurfaceActionSpec action,
    GalleryPreviewOrigin? origin,
  ) {
    final isMedia =
        action.type == 'open_detail' ||
        action.type == 'open_reader' ||
        action.type == 'open_player';
    if (isMedia && onMediaAction != null) {
      return onMediaAction!(action, origin);
    }
    origin?.dispose();
    return onAction(action);
  }

  Color _toneColor(WowDesignTokens tokens, SurfaceSemanticTone tone) =>
      switch (tone) {
        SurfaceSemanticTone.accent => tokens.accent,
        SurfaceSemanticTone.muted => tokens.muted,
        SurfaceSemanticTone.danger => tokens.danger,
        SurfaceSemanticTone.normal => tokens.text,
      };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final tokens = WowDesignTokens.of(context);
        if (controller.phase == SurfaceLoadPhase.loading ||
            controller.phase == SurfaceLoadPhase.initial) {
          return const Center(child: CircularProgressIndicator());
        }
        if (controller.phase == SurfaceLoadPhase.error &&
            controller.view == null) {
          return _ErrorCard(
            message: controller.errorMessage ?? '无法加载插件页面',
            onRetry: () => controller.load(),
          );
        }
        final view = controller.view;
        if (view == null || view.body.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(WowDesignTokens.space24),
              child: Text(
                '暂无可展示内容',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: tokens.muted),
              ),
            ),
          );
        }

        final slivers = <Widget>[];
        if (showDiagnostics && controller.warnings.isNotEmpty) {
          slivers.add(
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: WowGlassSurface(
                  tier: tier,
                  padding: const EdgeInsets.all(10),
                  child: Text(
                    'Schema 诊断（${controller.warnings.length}）：${controller.warnings.first}',
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: tokens.warning),
                  ),
                ),
              ),
            ),
          );
        }
        if (view.header != null) {
          slivers.add(
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: _buildControlNode(context, view.header!, tokens),
              ),
            ),
          );
        }
        for (final node in view.body) {
          slivers.addAll(_buildBodySlivers(context, node, tokens));
        }
        slivers.add(
          SliverPadding(
            padding: wowScrollPadding(
              context,
              const EdgeInsets.only(bottom: 24),
            ),
          ),
        );

        SurfaceNodeSpec? findPaginatedNode(List<SurfaceNodeSpec> nodes) {
          for (final n in nodes) {
            if (n.pagination?.hasMore == true) return n;
            if (n.child != null) {
              final nested = findPaginatedNode([n.child!]);
              if (nested != null) return nested;
            }
          }
          return null;
        }

        final paginatedNode = findPaginatedNode(view.body);
        Widget scrollView = CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          scrollCacheExtent: const ScrollCacheExtent.viewport(0.45),
          slivers: slivers,
        );
        if (paginatedNode != null) {
          scrollView = NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (!controller.isLoadingMore &&
                  controller.paginationError == null &&
                  shouldPrefetchNextPage(notification.metrics)) {
                final page = paginatedNode.pagination!;
                controller.dispatchEvent(
                  page.event,
                  payload: {
                    'cursor': page.cursor,
                    'targetId': paginatedNode.id,
                  },
                  isPagination: true,
                );
              }
              return false;
            },
            child: scrollView,
          );
        }
        if (view.refreshable) {
          scrollView = RefreshIndicator(
            onRefresh: () => controller.load(keepPrevious: true),
            child: scrollView,
          );
        }

        return Stack(
          children: [
            scrollView,
            Positioned.fill(child: WowGalleryEdges(tier: tier)),
          ],
        );
      },
    );
  }

  List<Widget> _buildBodySlivers(
    BuildContext context,
    SurfaceNodeSpec node,
    WowDesignTokens tokens,
  ) {
    Widget animate(FlipViewMode mode, Widget sliver) => FlipLayoutSwitcher(
      mode: mode,
      itemKeys: node.items.map((item) => item.itemId),
      child: sliver,
    );
    Widget tile(int index) => WowFlipItem(
      id: node.items[index].itemId,
      child: _buildCard(context, node.items[index], tokens),
    );
    switch (node.type) {
      case 'section':
        final title = node.raw['title']?.toString() ?? '';
        final moreLabel = node.raw['moreLabel']?.toString() ?? '更多';
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (node.moreAction != null)
                    TextButton(
                      onPressed: () => onAction(node.moreAction!),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      child: Text(moreLabel),
                    ),
                ],
              ),
            ),
          ),
          if (node.child != null)
            ..._buildBodySlivers(context, node.child!, tokens),
        ];

      case 'horizontal_rail':
        final ar = (node.raw['itemAspectRatio'] as num?)?.toDouble() ?? 0.75;
        return [
          SliverToBoxAdapter(
            child: SizedBox(
              height: 210,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: node.items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) => SizedBox(
                  width: (156 * ar).clamp(112.0, 220.0),
                  child: _buildCard(context, node.items[index], tokens),
                ),
              ),
            ),
          ),
        ];

      case 'banner_carousel':
        return [
          SliverToBoxAdapter(
            child: SizedBox(
              height: 176,
              child: PageView.builder(
                controller: PageController(viewportFraction: 0.9),
                itemCount: node.items.length,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: _buildCard(context, node.items[index], tokens),
                ),
              ),
            ),
          ),
        ];

      case 'grid':
        final cols = _resolveColumns(context, node.raw['columns'], fallback: 2);
        final ar = (node.raw['itemAspectRatio'] as num?)?.toDouble() ?? 0.78;
        return [
          animate(
            FlipViewMode.grid,
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => tile(index),
                  childCount: node.items.length,
                ),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: ar,
                ),
              ),
            ),
          ),
          ..._buildPaginationSliver(context, node),
        ];

      case 'masonry_grid':
        final cols = _resolveColumns(context, node.raw['columns'], fallback: 2);
        return [
          animate(
            FlipViewMode.masonry,
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              sliver: SliverMasonryGrid.count(
                crossAxisCount: cols,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childCount: node.items.length,
                itemBuilder: (context, index) => tile(index),
              ),
            ),
          ),
          ..._buildPaginationSliver(context, node),
        ];

      case 'list':
        return [
          animate(
            FlipViewMode.list,
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              sliver: SliverList.separated(
                itemCount: node.items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final item = node.items[index];
                  return WowFlipItem(
                    id: item.itemId,
                    child: WowSpringPress(
                      enabled: item.onTap != null,
                      child: WowGlassSurface(
                        tier: tier,
                        child: Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            minVerticalPadding: 10,
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle:
                                item.subtitle == null || item.subtitle!.isEmpty
                                ? null
                                : Text(
                                    item.subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                            trailing: item.badge == null
                                ? null
                                : Chip(label: Text(item.badge!)),
                            onTap: item.onTap == null
                                ? null
                                : () => onAction(item.onTap!),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          ..._buildPaginationSliver(context, node),
        ];

      case 'hero_header':
        final rawHeroTag = node.raw['heroTag']?.toString().trim();
        final heroTag = rawHeroTag != null && rawHeroTag.isNotEmpty
            ? rawHeroTag
            : 'wow-surface-hero:${controller.surfaceId}:${node.id}';
        final rawAvatar = node.raw['avatar'];
        final avatarRef =
            SurfaceImageRef.tryParse(rawAvatar) ??
            (node.raw['avatarUrl'] is String &&
                    (node.raw['avatarUrl'] as String).isNotEmpty
                ? SurfaceImageRef(url: node.raw['avatarUrl'] as String)
                : rawAvatar is String && rawAvatar.isNotEmpty
                ? SurfaceImageRef(url: rawAvatar)
                : null);
        final avatarPlaceholder = CircleAvatar(
          radius: 26,
          backgroundColor: tokens.subtle,
          child: Text(
            (node.raw['title']?.toString() ?? '?').characters
                .take(1)
                .toString(),
          ),
        );
        final avatar = avatarRef != null && imageBuilder != null
            ? SizedBox.square(
                dimension: 52,
                child: ClipOval(
                  child: imageBuilder!(
                    context,
                    avatarRef,
                    itemId: node.raw['creatorId']?.toString() ?? node.id,
                    fit: BoxFit.cover,
                    isAvatar: true,
                  ),
                ),
              )
            : avatarPlaceholder;
        final disableAnimations = MediaQuery.disableAnimationsOf(context);
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: WowGlassSurface(
                tier: tier,
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    if (disableAnimations)
                      avatar
                    else
                      Hero(
                        tag: heroTag,
                        flightShuttleBuilder:
                            (_, _, direction, fromCtx, toCtx) {
                              final target =
                                  direction == HeroFlightDirection.push
                                  ? toCtx.widget as Hero
                                  : fromCtx.widget as Hero;
                              return Material(
                                type: MaterialType.transparency,
                                child: ClipOval(child: target.child),
                              );
                            },
                        child: avatar,
                      ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            node.raw['title']?.toString() ?? '',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          if (node.raw['subtitle'] != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                node.raw['subtitle'].toString(),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: tokens.muted),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (node.primaryAction != null)
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: () => onAction(node.primaryAction!),
                        child: Text(
                          (node.raw['primaryAction'] as Map?)?['label']
                                  ?.toString() ??
                              '操作',
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ];

      case 'stat_row':
        final stats = (node.raw['stats'] as List? ?? const []);
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: WowGlassSurface(
                tier: tier,
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 16,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    for (final s in stats.whereType<Map>())
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            s['value']?.toString() ?? '',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: _toneColor(
                                    tokens,
                                    SurfaceSemanticTone.parse(s['tone']),
                                  ),
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s['label']?.toString() ?? '',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: tokens.muted),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ];

      case 'tag_cloud':
        final tags = (node.raw['tags'] as List? ?? const []);
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in tags.whereType<Map>())
                    ActionChip(
                      label: Text(t['label']?.toString() ?? ''),
                      onPressed: () {
                        final act = SurfaceActionSpec.tryParse(
                          t['onTap'],
                          const [],
                        );
                        if (act != null) onAction(act);
                      },
                    ),
                ],
              ),
            ),
          ),
        ];

      case 'markdown_block':
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              // Surface actions are declared separately. Inline text cannot
              // grant navigation, authentication or arbitrary external URLs.
              child: WowMarkdown(
                data: node.raw['markdown']?.toString() ?? '',
                selectable: true,
                onLink: (_) => showWowToast(
                  context,
                  ht('hSurfaceLinkUnavailable'),
                  tone: WowToastTone.warning,
                ),
              ),
            ),
          ),
        ];

      case 'notice_banner':
        final tone = SurfaceSemanticTone.parse(node.raw['tone']);
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: WowGlassSurface(
                tier: tier,
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (node.raw['title'] != null)
                            Text(
                              node.raw['title'].toString(),
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(color: _toneColor(tokens, tone)),
                            ),
                          Text(node.raw['message']?.toString() ?? ''),
                        ],
                      ),
                    ),
                    if (node.onAction != null)
                      TextButton(
                        onPressed: () => onAction(node.onAction!),
                        child: Text(
                          node.raw['actionLabel']?.toString() ?? '处理',
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ];

      case 'form':
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: _buildFormNode(context, node, tokens),
            ),
          ),
        ];

      case 'filter_bar':
      case 'search_header':
      case 'tabs':
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: _buildControlNode(context, node, tokens),
            ),
          ),
        ];

      default:
        return const [];
    }
  }

  List<Widget> _buildPaginationSliver(
    BuildContext context,
    SurfaceNodeSpec node,
  ) {
    final page = node.pagination;
    if (page == null || !page.hasMore) return const [];
    final error = controller.paginationError;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Center(
            child: controller.isLoadingMore
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(120, 48),
                    ),
                    onPressed: () => controller.dispatchEvent(
                      page.event,
                      payload: {'cursor': page.cursor, 'targetId': node.id},
                      isPagination: true,
                    ),
                    child: Text(error != null ? '加载失败，点击重试' : '加载更多'),
                  ),
          ),
        ),
      ),
    ];
  }

  Widget _buildCard(
    BuildContext context,
    SurfaceMediaCardSpec card,
    WowDesignTokens tokens,
  ) {
    final aspectRatio = card.cover?.aspectRatio ?? 0.78;
    final coverPlaceholder = DecoratedBox(
      decoration: BoxDecoration(color: tokens.subtle),
      child: Center(
        child: Icon(Icons.photo_outlined, color: tokens.muted, size: 28),
      ),
    );
    final coverContent = card.cover != null && imageBuilder != null
        ? imageBuilder!(
            context,
            card.cover!,
            itemId: card.itemId,
            fit: BoxFit.cover,
            isAvatar: false,
          )
        : coverPlaceholder;
    final media = AspectRatio(
      aspectRatio: aspectRatio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          coverContent,
          if (card.badge != null)
            Positioned(
              top: 8,
              right: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.scrim,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Text(
                    card.badge!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return GalleryPreviewAnchor(
      media: ClipRRect(
        borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
        child: media,
      ),
      builder: (anchoredMedia, captureOrigin) => WowSpringPress(
        enabled: card.onTap != null,
        onTap: card.onTap == null
            ? null
            : () => _dispatchMediaAction(card.onTap!, captureOrigin()),
        child: WowGlassSurface(
          tier: tier,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: anchoredMedia),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (card.subtitle != null && card.subtitle!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          card.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: tokens.muted),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildControlNode(
    BuildContext context,
    SurfaceNodeSpec node,
    WowDesignTokens tokens,
  ) {
    final stateKey = node.raw['stateKey']?.toString() ?? 'value';
    if (node.type == 'filter_bar') {
      final selected =
          controller.state[stateKey]?.toString() ??
          node.raw['selected']?.toString();
      final options = (node.raw['options'] as List? ?? const [])
          .whereType<Map>()
          .toList();
      return WowSubScopeRail(
        compact: true,
        padding: EdgeInsets.zero,
        items: [
          for (final opt in options)
            WowScopeItem(
              id: opt['value']?.toString() ?? '',
              label: opt['label']?.toString() ?? '',
            ),
        ],
        selectedId: selected,
        onSelected: (val) {
          controller.setLocalStateValue(stateKey, val);
          final change = node.onChange;
          if (change != null && change.type == 'dispatch') {
            onAction(
              SurfaceActionSpec(
                type: 'dispatch',
                event: change.event,
                payload: {...change.payload, 'value': val},
              ),
            );
          }
        },
      );
    }
    if (node.type == 'tabs') {
      final selected =
          controller.state[stateKey]?.toString() ??
          node.raw['selected']?.toString();
      final tabs = (node.raw['tabs'] as List? ?? const [])
          .whereType<Map>()
          .toList();
      return WowEditorialTabStrip(
        compact: true,
        padding: EdgeInsets.zero,
        items: [
          for (final t in tabs)
            WowScopeItem(
              id: t['id']?.toString() ?? '',
              label: t['label']?.toString() ?? '',
            ),
        ],
        selectedId:
            selected ??
            (tabs.isNotEmpty ? tabs.first['id']?.toString() ?? '' : null),
        onSelected: (val) {
          controller.setLocalStateValue(stateKey, val);
          if (node.onChange != null && node.onChange!.type == 'dispatch') {
            onAction(
              SurfaceActionSpec(
                type: 'dispatch',
                event: node.onChange!.event,
                payload: {...node.onChange!.payload, 'value': val},
              ),
            );
          }
        },
      );
    }
    // search_header
    return _SurfaceSearchHeader(
      heroTag: 'wow-surface-search:${controller.surfaceId}:$stateKey',
      initialValue: controller.state[stateKey]?.toString() ?? '',
      placeholder: node.raw['placeholder']?.toString() ?? '搜索',
      onChanged: (value) => controller.setLocalStateValue(stateKey, value),
      onSubmitted: (value) {
        controller.setLocalStateValue(stateKey, value);
        if (node.onSubmit != null && node.onSubmit!.type == 'dispatch') {
          onAction(
            SurfaceActionSpec(
              type: 'dispatch',
              event: node.onSubmit!.event,
              payload: {...node.onSubmit!.payload, 'value': value},
            ),
          );
        }
      },
    );
  }

  Widget _buildFormNode(
    BuildContext context,
    SurfaceNodeSpec node,
    WowDesignTokens tokens,
  ) {
    final fields = (node.raw['fields'] as List? ?? const []);
    return WowGlassSurface(
      tier: tier,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (node.raw['title'] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                node.raw['title'].toString(),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          for (final rawField in fields.whereType<Map>())
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _buildFormField(context, rawField),
            ),
        ],
      ),
    );
  }

  Widget _buildFormField(BuildContext context, Map field) {
    final type = field['type']?.toString();
    final stateKey = field['stateKey']?.toString() ?? '';
    final label = field['label']?.toString() ?? '';
    switch (type) {
      case 'text_input':
        return TextFormField(
          initialValue:
              controller.state[stateKey]?.toString() ??
              field['value']?.toString() ??
              '',
          obscureText: field['obscure'] == true,
          decoration: InputDecoration(
            labelText: label,
            hintText: field['placeholder']?.toString(),
          ),
          onChanged: (v) => controller.setLocalStateValue(stateKey, v),
        );
      case 'switch':
        final current =
            controller.state[stateKey] as bool? ?? (field['value'] == true);
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          value: current,
          onChanged: (v) => controller.setLocalStateValue(stateKey, v),
        );
      case 'submit_button':
        final action = SurfaceActionSpec.tryParse(field['onTap'], const []);
        return FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: action == null ? null : () => onAction(action),
          child: Text(label),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  int _resolveColumns(
    BuildContext context,
    Object? raw, {
    required int fallback,
  }) {
    if (raw is int && raw >= 1 && raw <= 6) return raw;
    final width = MediaQuery.sizeOf(context).width;
    if (width >= WowDesignTokens.expandedBreakpoint) return 4;
    if (width >= WowDesignTokens.compactBreakpoint) return 3;
    return fallback;
  }
}

class _SurfaceSearchHeader extends StatefulWidget {
  const _SurfaceSearchHeader({
    required this.heroTag,
    required this.initialValue,
    required this.placeholder,
    required this.onChanged,
    required this.onSubmitted,
  });

  final String heroTag;
  final String initialValue;
  final String placeholder;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;

  @override
  State<_SurfaceSearchHeader> createState() => _SurfaceSearchHeaderState();
}

class _SurfaceSearchHeaderState extends State<_SurfaceSearchHeader> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void didUpdateWidget(_SurfaceSearchHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialValue != widget.initialValue &&
        _controller.text != widget.initialValue) {
      _controller.text = widget.initialValue;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WowSearchHero(
      tag: widget.heroTag,
      child: WowSearchBar(
        controller: _controller,
        hintText: widget.placeholder,
        onChanged: widget.onChanged,
        onSubmitted: () => widget.onSubmitted(_controller.text),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: tokens.danger, size: 36),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.tonal(
              style: FilledButton.styleFrom(minimumSize: const Size(120, 48)),
              onPressed: onRetry,
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}
