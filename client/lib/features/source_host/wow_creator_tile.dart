import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_components.dart';
import 'creator_library_actions.dart';
import 'creator_list_import.dart';
import 'creator_route_preview.dart';
import 'creator_selection_overlay.dart';
import 'gallery_catalog.dart';
import 'gallery_creator_display.dart';
import 'gallery_detail_link.dart';
import 'gallery_interactions.dart';
import 'source_branding.dart';
import 'source_widgets.dart';

/// Declarative layout variants for [WowCreatorTile] — the single canonical
/// creator display primitive across creator lists, work detail, video detail,
/// single-source search, and global search.
enum WowCreatorTileVariant {
  /// Full creator card with optional preview works strip, metrics bar,
  /// drag-select overlay integration, and adaptive action buttons.
  card,

  /// Embedded horizontal author row for Work Detail & Video Detail pages.
  /// Shares the exact same identity tag, metrics, avatar, and action controls
  /// as [card], and supports `registry == null` snapshot placeholders during
  /// Hero flight transitions.
  detailRow,

  /// Compact vertical preview tile used in Global Search aggregate shelves.
  compactCard,
}

/// Scoped Hero tag for circular creator avatars shared between creator lists,
/// work detail author bars, and creator profile headers.
String creatorAvatarHeroTag(String instanceId, String creatorId) =>
    'wow-creator-avatar:$instanceId:$creatorId';

final Expando<Map<Object, State>> _creatorHeroClaimsByRoute =
    Expando<Map<Object, State>>('creatorHeroClaimsByRoute');

/// Wraps [child] in a circular [Hero] only for the first mounted widget
/// claiming [tag] on the current [ModalRoute]. Prevents duplicate Hero tag
/// assertions when the same creator appears multiple times on one route.
class CreatorAvatarHero extends StatefulWidget {
  const CreatorAvatarHero({
    required this.tag,
    required this.child,
    this.shuttleChild,
    super.key,
  });

  final Object tag;
  final Widget child;

  /// Pure visual clone used inside the `Overlay` during Hero flight so
  /// interactive wrappers (`InkWell`, `Tooltip`, `GalleryViewerLink`) never
  /// enter a `Material`-less flight overlay.
  final Widget? shuttleChild;

  @override
  State<CreatorAvatarHero> createState() => _CreatorAvatarHeroState();
}

class _CreatorAvatarHeroState extends State<CreatorAvatarHero> {
  ModalRoute<dynamic>? _route;
  Object? _claimedTag;

  void _release() {
    final route = _route;
    final tag = _claimedTag;
    if (route != null && tag != null) {
      final claims = _creatorHeroClaimsByRoute[route];
      if (identical(claims?[tag], this)) {
        claims!.remove(tag);
      }
    }
    _route = null;
    _claimedTag = null;
  }

  bool _ensureClaim(ModalRoute<dynamic>? route, Object tag) {
    if (route == null) {
      _release();
      return false;
    }
    if (identical(_route, route) && _claimedTag == tag) {
      final claims = _creatorHeroClaimsByRoute[route];
      if (identical(claims?[tag], this)) return true;
    }
    _release();
    final claims = _creatorHeroClaimsByRoute[route] ??= <Object, State>{};
    final existing = claims[tag];
    if (existing == null || !existing.mounted) {
      claims[tag] = this;
      _route = route;
      _claimedTag = tag;
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _release();
      return widget.child;
    }
    final route = ModalRoute.of(context);
    final claimed = _ensureClaim(route, widget.tag);
    if (!claimed) return widget.child;
    return Hero(
      tag: widget.tag,
      flightShuttleBuilder:
          (
            BuildContext flightContext,
            Animation<double> animation,
            HeroFlightDirection flightDirection,
            BuildContext fromHeroContext,
            BuildContext toHeroContext,
          ) {
            final fromState = fromHeroContext
                .findAncestorStateOfType<_CreatorAvatarHeroState>();
            final toState = toHeroContext
                .findAncestorStateOfType<_CreatorAvatarHeroState>();
            final preferred = flightDirection == HeroFlightDirection.push
                ? toState?.widget.shuttleChild ?? fromState?.widget.shuttleChild
                : fromState?.widget.shuttleChild ??
                      toState?.widget.shuttleChild;
            final fallbackHero =
                (flightDirection == HeroFlightDirection.push
                        ? toHeroContext.widget
                        : fromHeroContext.widget)
                    as Hero;
            return Material(
              type: MaterialType.transparency,
              child: ClipOval(child: preferred ?? fallbackHero.child),
            );
          },
      child: widget.child,
    );
  }
}

/// Canonical circular creator avatar shared across all creator surfaces
/// (list cards, work detail rows, search previews, and video overlays).
class WowCreatorAvatar extends StatelessWidget {
  const WowCreatorAvatar({
    required this.registry,
    required this.instanceId,
    required this.creator,
    this.workRef,
    this.size = 48,
    this.selectable,
    this.heroTag,
    super.key,
  });

  final SourceRegistry? registry;
  final String instanceId;
  final Map<String, dynamic> creator;
  final WorkRef? workRef;
  final double size;
  final SelectableCreator? selectable;
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    Widget avatar;
    if (registry != null && selectable != null) {
      avatar = SelectableCreatorAvatar(
        registry: registry!,
        creator: selectable!,
        size: size,
      );
    } else {
      final avatarUrl = creator['avatarUrl'];
      final avatarResource = creator['avatarResource'];
      final hasImage =
          registry != null && (avatarUrl != null || avatarResource != null);
      final creatorId = '${creator['lookupKey'] ?? creator['id'] ?? ''}';
      final ref = creatorId.isNotEmpty
          ? AssetRef(
              CreatorRef(instanceId, creatorId),
              'avatar',
              quality: 'thumbnail',
            )
          : workRef != null
          ? AssetRef(workRef!, 'avatar', quality: 'thumbnail')
          : AssetRef(
              CreatorRef(instanceId, '${creator['id'] ?? ''}'),
              'avatar',
              quality: 'thumbnail',
            );
      final decodeWidth = creatorAvatarDecodeWidth(context);
      final placeholder = ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Icon(Icons.person_outline, size: size * 0.52),
      );
      final rawVisual = hasImage
          ? SourceImage(
              registry: registry!,
              ref: ref,
              asset: {
                'thumbnailUrl': avatarUrl,
                'thumbnailResource': avatarResource,
              },
              fit: BoxFit.cover,
              cacheWidth: decodeWidth,
              fadeSlowThumbnail: false,
              loadingPlaceholder: placeholder,
            )
          : CircleAvatar(
              radius: size / 2,
              child: Icon(Icons.person_outline, size: size * 0.52),
            );
      avatar = SizedBox.square(
        dimension: size,
        child: ClipOval(child: rawVisual),
      );
      if (heroTag == null) return avatar;
      final avatarHint =
          avatarResource is Map<String, dynamic> && avatarResource.isNotEmpty
          ? avatarResource
          : (avatarUrl is String && avatarUrl.startsWith('http')
                ? {'kind': 'http', 'locator': avatarUrl}
                : null);
      return CreatorAvatarHero(
        tag: heroTag!,
        shuttleChild: buildCreatorAvatarShuttle(
          context,
          registry: registry,
          ref: ref,
          hint: avatarHint,
          size: size,
        ),
        child: avatar,
      );
    }
    if (heroTag == null) return avatar;
    return CreatorAvatarHero(
      tag: heroTag!,
      shuttleChild: avatar,
      child: avatar,
    );
  }
}

/// Single canonical creator UI component for WowGallery.
///
/// All creator rows, detail author bars, and search creator cards MUST render
/// through [WowCreatorTile] so typography, identity tags, explicit metrics,
/// library import buttons, and capability-aware follow buttons stay consistent
/// across every screen.
class WowCreatorTile extends StatefulWidget {
  const WowCreatorTile({
    required this.instanceId,
    required this.creator,
    this.registry,
    this.variant = WowCreatorTileVariant.card,
    this.workRef,
    this.canFollow = false,
    this.followSettings,
    this.showInformation = true,
    this.revealActions,
    this.onTap,
    super.key,
  });

  final SourceRegistry? registry;
  final String instanceId;
  final Map<String, dynamic> creator;
  final WowCreatorTileVariant variant;
  final WorkRef? workRef;
  final bool canFollow;
  final Map<String, dynamic>? followSettings;
  final bool showInformation;
  final Widget Function(Widget child)? revealActions;
  final VoidCallback? onTap;

  @override
  State<WowCreatorTile> createState() => _WowCreatorTileState();
}

class _WowCreatorTileState extends State<WowCreatorTile> {
  final GlobalKey _avatarKey = GlobalKey();

  String get _creatorId =>
      '${widget.creator['lookupKey'] ?? widget.creator['id'] ?? ''}';

  Object? get _avatarHeroTag =>
      widget.instanceId.isNotEmpty && _creatorId.isNotEmpty
      ? creatorAvatarHeroTag(widget.instanceId, _creatorId)
      : null;

  String? _pluginId() {
    final registry = widget.registry;
    if (registry == null) return null;
    return registry.store.instances
        .where((item) => item.id == widget.instanceId)
        .firstOrNull
        ?.pluginId;
  }

  void _defaultOpen(BuildContext context) {
    if (widget.onTap != null) {
      widget.onTap!();
      return;
    }
    if (widget.registry == null || _creatorId.isEmpty) return;
    final preview = CreatorRoutePreview.capture(
      registry: widget.registry,
      ref: CreatorRef(widget.instanceId, _creatorId),
      creator: widget.creator,
      fallbackWorkRef: widget.workRef,
    );
    context.push(creatorPath(widget.instanceId, _creatorId), extra: preview);
  }

  Widget _buildMetricsStrip(
    BuildContext context,
    List<GalleryCreatorMetric> metrics, {
    bool compact = false,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (compact) {
      return Wrap(
        spacing: 10,
        runSpacing: 2,
        children: [
          for (final metric in metrics.take(3))
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (metric.icon != null) ...[
                  Icon(metric.icon, size: 12, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 3),
                ],
                Text(
                  metric.value,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 2),
                Text(
                  metric.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
        ],
      );
    }

    return Container(
      key: const ValueKey('creator-card-metrics'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Wrap(
        spacing: 14,
        runSpacing: 4,
        children: [
          for (final metric in metrics)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (metric.icon != null) ...[
                  Icon(metric.icon, size: 13, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                ],
                Text(
                  metric.value,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 3),
                Text(
                  metric.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return switch (widget.variant) {
      WowCreatorTileVariant.card => _buildCardVariant(context),
      WowCreatorTileVariant.detailRow => _buildDetailRowVariant(context),
      WowCreatorTileVariant.compactCard => _buildCompactCardVariant(context),
    };
  }

  Widget _buildDetailRowVariant(BuildContext context) {
    final registry = widget.registry;
    final instanceId = widget.instanceId;
    final creator = widget.creator;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final displayName = galleryCreatorDisplayName(creator);
    final rawPublicIdentity = galleryCreatorPublicIdentity(
      creator,
      instanceId: instanceId,
      pluginId: _pluginId(),
    );
    final publicIdentity =
        rawPublicIdentity != null &&
            rawPublicIdentity != displayName &&
            rawPublicIdentity != 'ID $displayName'
        ? rawPublicIdentity
        : null;
    final metrics = galleryCreatorCardMetrics(creator, isZh: isZh);
    final canOpen = registry != null && _creatorId.isNotEmpty;

    Widget? actionsWidget;
    if (registry != null && _creatorId.isNotEmpty) {
      final rawActions = Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          SizedBox(
            width: 84,
            height: 48,
            child: AuthorLibraryButton(
              registry,
              CreatorRef(instanceId, _creatorId),
              creator,
              compact: true,
            ),
          ),
          if (widget.canFollow) ...[
            const SizedBox(width: 8),
            SizedBox.square(
              dimension: 48,
              child: GalleryFollowButton(
                registry,
                instanceId,
                creator,
                compact: true,
                settings: widget.followSettings,
              ),
            ),
          ],
        ],
      );
      actionsWidget = widget.revealActions != null
          ? widget.revealActions!(rawActions)
          : rawActions;
    }

    return Padding(
      key: const ValueKey('wow-creator-detail-row'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          InkWell(
            customBorder: const CircleBorder(),
            onTap: canOpen ? () => _defaultOpen(context) : null,
            child: WowCreatorAvatar(
              registry: registry,
              instanceId: instanceId,
              creator: creator,
              workRef: widget.workRef,
              size: 48,
              heroTag: _avatarHeroTag,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: canOpen ? () => _defaultOpen(context) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (publicIdentity != null) ...[
                      const SizedBox(height: 3),
                      SourceIdentityTag(
                        instanceId,
                        publicIdentity,
                        key: const ValueKey('creator-detail-identity'),
                        maxWidth: 168,
                      ),
                    ],
                    if (metrics.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      _buildMetricsStrip(context, metrics, compact: true),
                    ] else if (publicIdentity == null &&
                        galleryCreatorHandle(creator) != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        galleryCreatorHandle(creator)!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(width: 140, height: 48, child: actionsWidget),
        ],
      ),
    );
  }

  Widget _buildCompactCardVariant(BuildContext context) {
    final instanceId = widget.instanceId;
    final creator = widget.creator;
    final theme = Theme.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final displayName = galleryCreatorDisplayName(creator);
    final publicIdentity = galleryCreatorPublicIdentity(
      creator,
      instanceId: instanceId,
      pluginId: _pluginId(),
    );
    final metrics = galleryCreatorCardMetrics(creator, isZh: isZh);

    return WowSurfaceCard(
      key: ValueKey('wow-creator-compact:$_creatorId'),
      padding: const EdgeInsets.all(10),
      onTap: () => _defaultOpen(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          WowCreatorAvatar(
            registry: widget.registry,
            instanceId: instanceId,
            creator: creator,
            size: textScale > 1.35 ? 48 : 56,
            heroTag: _avatarHeroTag,
          ),
          const SizedBox(height: 6),
          Text(
            displayName,
            maxLines: textScale > 1.35 ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (publicIdentity != null) ...[
            const SizedBox(height: 3),
            SourceIdentityTag(
              instanceId,
              publicIdentity,
              key: const ValueKey('creator-compact-identity'),
              maxWidth: 160,
            ),
          ],
          if (widget.showInformation && metrics.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              '${metrics.first.value} ${metrics.first.label}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: WowDesignTokens.of(context).muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCardVariant(BuildContext context) {
    final registry = widget.registry!;
    final instanceId = widget.instanceId;
    final creator = widget.creator;
    final canFollow = widget.canFollow;
    final followSettings = widget.followSettings;
    final selection = CreatorSelectionScope.maybeOf(context);
    final selectable = selectableCreatorFromMap(instanceId, creator);
    final selectionActive = selection?.active == true;

    void startSelection() {
      selection?.startDragSelect(selectable);
    }

    Widget card = LayoutBuilder(
      builder: (context, constraints) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final isZh = HostStrings.locale.languageCode == 'zh';
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final displayName = galleryCreatorDisplayName(creator);
        final publicIdentity = galleryCreatorPublicIdentity(
          creator,
          instanceId: instanceId,
          pluginId: _pluginId(),
        );
        final description = '${creator['description'] ?? ''}'
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        final metrics = galleryCreatorCardMetrics(creator, isZh: isZh);
        final previewWorks = jsonMaps(creator['previewWorks']);

        double labelWidth(String label) {
          final painter = TextPainter(
            text: TextSpan(text: label, style: theme.textTheme.labelLarge),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          final width = painter.width;
          painter.dispose();
          return width;
        }

        final fullActionWidth =
            labelWidth(
              ht('hAddCreatorToLibrary703'),
            ).clamp(labelWidth(ht('hInLibrary584')), double.infinity) +
            56 +
            (canFollow ? labelWidth(ht('hFollowing577')) + 48 : 0);
        final compactButtons =
            constraints.maxWidth < 400 ||
            textScale > 1.35 ||
            constraints.maxWidth < fullActionWidth + 220;
        final stackActionsBelow =
            constraints.maxWidth <
                (compactButtons
                    ? 200 + (canFollow ? 180 : 96)
                    : fullActionWidth + 220) ||
            textScale > 1.35;

        void openCreator() {
          if (selectionActive) {
            selection!.toggle(selectable);
          } else {
            _defaultOpen(context);
          }
        }

        final actionsRow = Wrap(
          spacing: 8,
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AuthorLibraryButton(
              registry,
              CreatorRef(instanceId, _creatorId),
              creator,
              compact: compactButtons,
              openAfterImport: false,
              enabled: !selectionActive,
            ),
            if (canFollow) ...[
              GalleryInteractionScope(
                ready:
                    !selectionActive &&
                    GalleryInteractionScope.isReady(context),
                child: GalleryFollowButton(
                  registry,
                  instanceId,
                  creator,
                  settings: followSettings,
                  compact: compactButtons,
                ),
              ),
            ],
          ],
        );

        return Card(
          key: ValueKey('wow-creator-card:$_creatorId'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  enableFeedback: false,
                  onLongPress: selection == null ? null : startSelection,
                  onTap: openCreator,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        KeyedSubtree(
                          key: _avatarKey,
                          child: WowCreatorAvatar(
                            registry: registry,
                            instanceId: instanceId,
                            creator: creator,
                            selectable: selectable,
                            size: 48,
                            heroTag: _avatarHeroTag,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Wrap(
                                spacing: 6,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                  if (publicIdentity != null)
                                    SourceIdentityTag(
                                      instanceId,
                                      publicIdentity,
                                      key: const ValueKey(
                                        'creator-card-identity',
                                      ),
                                      maxWidth: 152,
                                    ),
                                ],
                              ),
                              if (description.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  description,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (!stackActionsBelow) ...[
                          const SizedBox(width: 10),
                          actionsRow,
                        ],
                      ],
                    ),
                  ),
                ),
                if (stackActionsBelow) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: actionsRow,
                  ),
                ],
                if (previewWorks.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 124,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: previewWorks.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final work = SourceWork.fromJson(
                          instanceId,
                          previewWorks[index],
                        );
                        return GalleryDetailLink(
                          siblings: () => previewWorks.map(
                            (w) => SourceWork.fromJson(instanceId, w),
                          ),
                          registry: registry,
                          work: work,
                          media: GalleryCatalogPreview(registry, work),
                          builder: (media, open) => SizedBox(
                            width: 124,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: InkWell(
                                enableFeedback: false,
                                onLongPress: selection == null
                                    ? null
                                    : startSelection,
                                onTap: selectionActive
                                    ? () => selection!.toggle(selectable)
                                    : open,
                                child: media,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
                if (metrics.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _buildMetricsStrip(context, metrics),
                ],
              ],
            ),
          ),
        );
      },
    );

    if (selection != null) {
      card = CreatorSelectionCardWrapper(
        creator: selectable,
        avatarKey: _avatarKey,
        child: card,
      );
    }
    return card;
  }
}
