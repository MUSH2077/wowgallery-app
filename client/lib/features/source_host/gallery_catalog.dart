import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import 'source_widgets.dart';
import 'gallery_detail_link.dart';
import 'gallery_actions.dart';
import 'gallery_creator_display.dart';
import 'gallery_interactions.dart';
import 'source_branding.dart';
import 'creator_library_actions.dart';
import 'creator_list_import.dart';
import 'creator_selection_overlay.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import '../../shared/widgets/wow_toast.dart';

String galleryDate(dynamic value) {
  final date = DateTime.tryParse('$value');
  return date == null
      ? (value == null ? '' : '$value')
      : HostStrings.date(date);
}

class GalleryFollowButton extends StatefulWidget {
  const GalleryFollowButton(
    this.registry,
    this.instanceId,
    this.creator, {
    this.settings,
    this.compact = false,
    super.key,
  });
  final SourceRegistry registry;
  final String instanceId;
  final Map<String, dynamic> creator;
  final Map<String, dynamic>? settings;
  final bool compact;
  @override
  State<GalleryFollowButton> createState() => _GalleryFollowButtonState();
}

class _GalleryFollowButtonState extends State<GalleryFollowButton> {
  bool _busy = false;
  Future<void> _follow(
    Map<String, dynamic> current, {
    bool edit = false,
  }) async {
    if (_busy || !GalleryInteractionScope.isReady(context)) return;
    setState(() => _busy = true);
    try {
      current = widget.registry.gallery.entity(
        widget.instanceId,
        'creator',
        current,
      );
      final interaction = galleryTargetInteractions(
        widget.registry.cachedDescription(widget.instanceId),
        'follow',
        scope: 'creator',
      ).firstOrNull;
      if (!edit && interaction != null) {
        await performGalleryInteraction(
          context,
          widget.registry,
          widget.instanceId,
          '${current['id']}',
          interaction,
          entity: current,
        );
        return;
      }
      if (edit) {
        await showGalleryAction(
          context,
          widget.registry,
          CreatorRef(widget.instanceId, '${current['id']}'),
          widget.settings!,
          initialValues: const {'value': true},
          entity: current,
        );
      } else {
        await widget.registry.call(widget.instanceId, 'follow', {
          'id': current['id'],
          'value': current['isFollowed'] != true,
        });
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return ListenableBuilder(
      listenable: widget.registry.gallery,
      builder: (context, _) {
        final current = widget.registry.gallery.entity(
          widget.instanceId,
          'creator',
          widget.creator,
        );
        final interaction = galleryTargetInteractions(
          widget.registry.cachedDescription(widget.instanceId),
          'follow',
          scope: 'creator',
        ).firstOrNull;
        if (interaction != null) {
          return GalleryInteractionButton(
            widget.registry,
            widget.instanceId,
            '${current['id']}',
            interaction,
            entity: current,
            compact: widget.compact,
          );
        }
        final followed = current['isFollowed'] == true;
        final enabled = !_busy && GalleryInteractionScope.isReady(context);
        final label = _busy
            ? ht('hProcessing123')
            : followed
            ? ht('hFollowing577')
            : ht('hFollow229');
        return SourceActionTheme(
          widget.instanceId,
          child: Builder(
            builder: (context) {
              final theme = Theme.of(context);
              final scheme = theme.colorScheme;
              final ctaBg =
                  theme.filledButtonTheme.style?.backgroundColor?.resolve({}) ??
                  scheme.primary;
              final ctaFg = sourceContrast(ctaBg);
              final needsDarkEdge =
                  ctaBg.computeLuminance() < 0.04 &&
                  theme.brightness == Brightness.dark;
              final bg = followed ? scheme.surfaceContainerHighest : ctaBg;
              final fg = followed ? scheme.onSurfaceVariant : ctaFg;
              final border = followed
                  ? BorderSide(color: scheme.outlineVariant, width: 1)
                  : needsDarkEdge
                  ? BorderSide(color: scheme.outlineVariant, width: 1)
                  : BorderSide.none;
              final disableAnim = MediaQuery.disableAnimationsOf(context);
              final iconData = followed
                  ? Icons.how_to_reg_rounded
                  : Icons.person_add_alt_1_rounded;
              final buttonStyle = FilledButton.styleFrom(
                backgroundColor: bg,
                foregroundColor: fg,
                side: border,
                elevation: 0,
                minimumSize: const Size(48, 48),
                padding: widget.compact
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              );
              return WowPressScale(
                enabled: enabled,
                child: Tooltip(
                  message: label,
                  child: FilledButton(
                    onPressed: enabled ? () => _follow(current) : null,
                    onLongPress: !enabled || widget.settings == null
                        ? null
                        : () => _follow(current, edit: true),
                    style: buttonStyle.copyWith(enableFeedback: false),
                    child: WowActivationBurst(
                      active: followed,
                      color: scheme.primary,
                      particles: true,
                      child: AnimatedSwitcher(
                        duration: disableAnim
                            ? Duration.zero
                            : WowDesignTokens.standardMotion,
                        child: widget.compact
                            ? Semantics(
                                key: ValueKey(followed),
                                label: label,
                                child: Icon(iconData, size: 21),
                              )
                            : Row(
                                key: ValueKey((followed, _busy)),
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(iconData, size: 18),
                                  const SizedBox(width: 6),
                                  Text(
                                    label,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class GalleryCreatorCard extends StatefulWidget {
  const GalleryCreatorCard(
    this.registry,
    this.instanceId,
    this.creator, {
    this.canFollow = false,
    this.followSettings,
    super.key,
  });
  final SourceRegistry registry;
  final String instanceId;
  final Map<String, dynamic> creator;
  final bool canFollow;
  final Map<String, dynamic>? followSettings;

  @override
  State<GalleryCreatorCard> createState() => _GalleryCreatorCardState();
}

class _GalleryCreatorCardState extends State<GalleryCreatorCard> {
  final GlobalKey _avatarKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final registry = widget.registry;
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
        final instance = registry.store.instances
            .where((item) => item.id == instanceId)
            .firstOrNull;
        final publicIdentity = galleryCreatorPublicIdentity(
          creator,
          instanceId: instanceId,
          pluginId: instance?.pluginId,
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
            context.push(
              creatorPath(
                instanceId,
                '${creator['lookupKey'] ?? creator['id']}',
              ),
            );
          }
        }

        final actionsRow = Wrap(
          spacing: 8,
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AuthorLibraryButton(
              registry,
              CreatorRef(
                instanceId,
                '${creator['lookupKey'] ?? creator['id'] ?? ''}',
              ),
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
                          child: SelectableCreatorAvatar(
                            registry: registry,
                            creator: selectable,
                            size: 48,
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
                  Container(
                    key: const ValueKey('creator-card-metrics'),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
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
                                Icon(
                                  metric.icon,
                                  size: 13,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 4),
                              ],
                              Text(
                                metric.value,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onSurface,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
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
                  ),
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

class GallerySeriesCard extends StatelessWidget {
  const GallerySeriesCard(
    this.registry,
    this.instanceId,
    this.data, {
    this.onTap,
    this.action,
    super.key,
  });
  final SourceRegistry registry;
  final String instanceId;
  final Map<String, dynamic> data;
  final VoidCallback? onTap;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: onTap,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (data['coverUrl'] != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: SizedBox(
                        width: 90,
                        height: 120,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SourceImage(
                            registry: registry,
                            ref: AssetRef(
                              WorkRef(instanceId, 'series-${data['id']}'),
                              'cover',
                              quality: 'thumbnail',
                            ),
                            asset: {
                              'thumbnailUrl': data['coverUrl'],
                              'thumbnailResource': data['coverResource'],
                            },
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${data['title'] ?? ht('hSeries522')}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (data['count'] != null)
                          Text(ht('hWorks13', [data['count']])),
                        if (data['updatedAt'] != null)
                          Text(
                            ht('hUpdated219', [galleryDate(data['updatedAt'])]),
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        if (data['maskText'] != null)
                          Text('${data['maskText']}'),
                        if (data['description'] != null)
                          Text(
                            sourcePlainText('${data['description']}'),
                            maxLines: onTap == null ? null : 3,
                            overflow: onTap == null
                                ? null
                                : TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (jsonMap(data['creator']).isNotEmpty)
                  TextButton(
                    onPressed: () => context.push(
                      creatorPath(instanceId, '${data['creator']['id']}'),
                    ),
                    child: Text('${data['creator']['name']}'),
                  ),
                if (data['latestWorkId'] != null)
                  TextButton.icon(
                    onPressed: () => context.push(
                      workPath(WorkRef(instanceId, '${data['latestWorkId']}')),
                    ),
                    icon: const Icon(Icons.skip_next),
                    label: Text(ht('hLatestChapter684')),
                  ),
                if (action != null) action!,
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class GalleryTagCard extends StatelessWidget {
  const GalleryTagCard(
    this.registry,
    this.instanceId,
    this.tag, {
    required this.onTap,
    super.key,
  });
  final SourceRegistry registry;
  final String instanceId;
  final Map<String, dynamic> tag;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Card(
      child: InkWell(
        onTap: onTap,
        child: Row(
          children: [
            if (jsonMap(tag['work']).isNotEmpty)
              SizedBox(
                width: 108,
                height: 108,
                child: GalleryCatalogPreview(
                  registry,
                  SourceWork.fromJson(instanceId, jsonMap(tag['work'])),
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${tag['label'] ?? tag['name']}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (tag['translatedName'] != null)
                      Text('${tag['translatedName']}'),
                    if (tag['count'] != null)
                      Text(
                        '${HostStrings.value(tag['count'])} ${tag['countLabel'] ?? ht('rExtraBookmarks16')}',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                  ],
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.chevron_right),
            ),
          ],
        ),
      ),
    );
  }
}

class GalleryCatalogPreview extends StatelessWidget {
  const GalleryCatalogPreview(this.registry, this.work, {super.key});
  final SourceRegistry registry;
  final SourceWork work;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return ListenableBuilder(
      listenable: registry.gallery,
      builder: (context, _) => registry.hidden(work)
          ? const Center(child: Icon(Icons.hide_image_outlined))
          : GalleryRestrictedPreview(
              registry,
              work,
              child: SourceArtwork(
                registry,
                work,
                showBadges:
                    registry.gallery.display(work.instanceId)['showBadges'] !=
                    false,
                quality:
                    '${registry.gallery.display(work.instanceId)['previewQuality']}',
                fixed: true,
              ),
            ),
    );
  }
}
