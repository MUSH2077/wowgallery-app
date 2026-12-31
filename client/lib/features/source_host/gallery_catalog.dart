import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import 'source_widgets.dart';
import 'gallery_actions.dart';
import 'wow_creator_tile.dart';
import 'gallery_interactions.dart';
import 'source_branding.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import '../../shared/widgets/wow_toast.dart';

String galleryDate(dynamic value) {
  if (value == null) return '';
  final raw = '$value'.trim();
  if (raw.isEmpty) return '';
  final date = DateTime.tryParse(raw);
  return date == null ? raw : HostStrings.date(date);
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

/// Backwards-compatible alias forwarding directly to the canonical
/// [WowCreatorTile] (`WowCreatorTileVariant.card`).
class GalleryCreatorCard extends StatelessWidget {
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
  Widget build(BuildContext context) => WowCreatorTile(
    registry: registry,
    instanceId: instanceId,
    creator: creator,
    variant: WowCreatorTileVariant.card,
    canFollow: canFollow,
    followSettings: followSettings,
  );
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
