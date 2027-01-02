import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import 'source_widgets.dart';
import 'creator_route_preview.dart';
import 'gallery_viewer.dart';
import 'wow_creator_tile.dart' show CreatorAvatarHero, creatorAvatarHeroTag;

String creatorImageFailureReason(Object error) => error is SourceImageFailure
    ? '${ht(error.phase == SourceImageFailurePhase.decode ? 'hCreatorImageDecodeFailed' : 'hCreatorImageReadFailed')} · ${sourceError(error.cause)}'
    : sourceError(error);

/// Each image keeps the source that owns its media and viewing action.
class GalleryCreatorImage {
  const GalleryCreatorImage(
    this.ref,
    this.data, {
    this.status,
    this.sourceName,
    this.requestContext,
  });
  final CreatorRef? ref;
  final Map<String, dynamic> data;
  final String? status, sourceName, requestContext;
  bool hasMedia(String kind) {
    final url = data['${kind}Url'];
    return ref != null &&
        ((url is String && url.trim().isNotEmpty) ||
            jsonMap(data['${kind}Resource']).isNotEmpty);
  }
}

/// Keep a supplied cover visible independently of the creator's work filters.
class GalleryCreatorHeader extends StatefulWidget {
  const GalleryCreatorHeader(
    this.registry,
    this.creator,
    this.data, {
    this.avatarImage,
    this.headerImage,
    this.onAvatarLongPress,
    this.onHeaderLongPress,
    this.onAvatarImageResult,
    this.onHeaderImageResult,
    this.preserveImageSpace = false,
    this.enableAvatarHero = true,
    this.avatarHeroTag,
    super.key,
  });
  final SourceRegistry registry;
  final CreatorRef creator;
  final Map<String, dynamic> data;
  final GalleryCreatorImage? avatarImage, headerImage;
  final VoidCallback? onAvatarLongPress, onHeaderLongPress;
  final ValueChanged<Object?>? onAvatarImageResult, onHeaderImageResult;
  final bool preserveImageSpace;
  final bool enableAvatarHero;
  final Object? avatarHeroTag;

  @override
  State<GalleryCreatorHeader> createState() => _GalleryCreatorHeaderState();
}

class _GalleryCreatorHeaderState extends State<GalleryCreatorHeader> {
  // Stable GlobalKeys let Flutter reparent the exact live SourceImage Element
  // and decoded GPU pixels when `preview` upgrades to a settled creator whose
  // `mediaActions` wraps the image inside `GalleryViewerLink` — zero unmount,
  // zero placeholder flash, zero Hero jump.
  final GlobalKey _avatarImageKey = GlobalKey();
  final GlobalKey _coverImageKey = GlobalKey();

  Widget _buildImageContent(
    BuildContext context,
    String kind,
    GalleryCreatorImage image,
    VoidCallback? onLongPress,
    ValueChanged<Object?>? onImageResult,
  ) {
    final avatar = kind == 'avatar';
    final hasMedia = image.hasMedia(kind);
    final status =
        image.status ?? ht(avatar ? 'hCreatorNoAvatar' : 'hCreatorNoHeader');
    final source = image.ref;
    final avatarPlaceholder = avatar
        ? ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
          )
        : const _UnifiedCreatorBackdrop();
    if (!hasMedia) return _CreatorImagePlaceholder(avatar, status);
    return SourceImage(
      key: avatar ? _avatarImageKey : _coverImageKey,
      registry: widget.registry,
      ref: AssetRef(source!, kind, quality: 'thumbnail'),
      asset: {
        'thumbnailUrl': image.data['${kind}Url'],
        'thumbnailResource': image.data['${kind}Resource'],
      },
      fit: BoxFit.cover,
      retainFrameOnResize: true,
      cacheWidth: avatar ? creatorAvatarDecodeWidth(context) : null,
      fadeSlowThumbnail: !avatar,
      loadingPlaceholder: avatarPlaceholder,
      onImageResult: onImageResult,
      failureBuilder: onLongPress == null
          ? null
          : (error) => _CreatorImagePlaceholder(
              avatar,
              creatorImageFailureReason(error),
              failed: true,
            ),
    );
  }

  Widget _image(
    BuildContext context,
    String kind,
    GalleryCreatorImage image,
    VoidCallback? onLongPress,
    ValueChanged<Object?>? onImageResult,
  ) {
    final avatar = kind == 'avatar';
    final label = ht(avatar ? 'hCreatorAvatar705' : 'hCreatorHeaderImage704');
    final hint = onLongPress == null ? null : ht('hCreatorImageHoldHint');
    final hasMedia = image.hasMedia(kind);
    final status =
        image.status ?? ht(avatar ? 'hCreatorNoAvatar' : 'hCreatorNoHeader');
    final action = jsonMap(image.data['mediaActions'])[kind];
    final assetId = action is Map ? action['assetId'] : action;
    final source = image.ref;
    final canView =
        hasMedia && source != null && assetId is String && assetId.isNotEmpty;
    final viewerWork = canView
        ? SourceWork.fromJson(source.instanceId, {
            'id': action is Map ? action['workId'] ?? source.id : source.id,
            'title':
                '${image.data['name'] ?? widget.data['name'] ?? ''} · ${ht(avatar ? 'rAvatar486' : 'rHeaderImage485')}',
            'assets': [
              {'id': assetId},
            ],
          })
        : null;
    final viewHint = ht('hViewAndSave108', [
      ht(avatar ? 'rAvatar486' : 'rHeaderImage485'),
    ]);
    final tooltip = [
      if (image.status != null) image.status!,
      if (canView)
        viewHint
      else if (hasMedia)
        label
      else if (image.status == null)
        status,
      if (image.sourceName != null) image.sourceName!,
      if (hint != null) hint,
    ].join(' · ');
    final content = _buildImageContent(
      context,
      kind,
      image,
      onLongPress,
      onImageResult,
    );
    Widget interactive(Widget content, VoidCallback? onTap) => Semantics(
      label: label,
      value: image.sourceName,
      hint: [
        if (canView) viewHint,
        if (!hasMedia || image.status != null) status,
        if (hint != null) hint,
      ].join(' · '),
      image: hasMedia,
      onLongPress: onLongPress,
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: InkWell(
          excludeFromSemantics: onLongPress != null,
          enableFeedback: false,
          onLongPress: onLongPress,
          onTap: onTap,
          child: content,
        ),
      ),
    );
    if (viewerWork == null) return interactive(content, null);
    return GalleryViewerLink(
      registry: widget.registry,
      work: viewerWork,
      index: 0,
      media: content,
      applyBookmark: false,
      builder: interactive,
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final header =
        widget.headerImage ?? GalleryCreatorImage(widget.creator, widget.data);
    final avatar =
        widget.avatarImage ?? GalleryCreatorImage(widget.creator, widget.data);
    final hasCover =
        header.hasMedia('background') ||
        widget.preserveImageSpace ||
        widget.onHeaderLongPress != null ||
        header.status != null;
    final hasAvatar =
        avatar.hasMedia('avatar') ||
        widget.preserveImageSpace ||
        widget.onAvatarLongPress != null ||
        avatar.status != null;
    if (!hasCover && !hasAvatar) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SizedBox(
        // Always use the unified with-cover template whenever an avatar or
        // cover is shown so creator avatar Hero flights land at one exact
        // coordinate regardless of whether a plugin declares a header cover.
        height: hasAvatar ? 224 : 192,
        child: Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              bottom: hasAvatar ? 32 : 0,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: hasCover
                    ? _image(
                        context,
                        'background',
                        header,
                        widget.onHeaderLongPress,
                        widget.onHeaderImageResult,
                      )
                    : const _UnifiedCreatorBackdrop(),
              ),
            ),
            if (hasAvatar)
              Positioned(
                bottom: 0,
                left: 16,
                child: Container(
                  width: 88,
                  height: 88,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    shape: BoxShape.circle,
                  ),
                  child: () {
                    final avatarChild = ClipOval(
                      child: _image(
                        context,
                        'avatar',
                        avatar,
                        widget.onAvatarLongPress,
                        widget.onAvatarImageResult,
                      ),
                    );
                    final heroRef = avatar.ref ?? widget.creator;
                    final effectiveTag = widget.enableAvatarHero
                        ? (widget.avatarHeroTag ??
                              (heroRef.instanceId.isNotEmpty &&
                                      heroRef.id.isNotEmpty
                                  ? creatorAvatarHeroTag(
                                      heroRef.instanceId,
                                      heroRef.id,
                                    )
                                  : null))
                        : null;
                    if (effectiveTag == null) return avatarChild;
                    final avatarUrl = avatar.data['avatarUrl'];
                    final avatarResource = jsonMap(
                      avatar.data['avatarResource'],
                    );
                    final avatarHint = avatarResource.isNotEmpty
                        ? avatarResource
                        : (avatarUrl is String && avatarUrl.startsWith('http')
                              ? {'kind': 'http', 'locator': avatarUrl}
                              : null);
                    return CreatorAvatarHero(
                      tag: effectiveTag,
                      shuttleChild: buildCreatorAvatarShuttle(
                        context,
                        registry: widget.registry,
                        ref: AssetRef(heroRef, 'avatar', quality: 'thumbnail'),
                        hint: avatarHint,
                        size: 80,
                      ),
                      child: avatarChild,
                    );
                  }(),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Subtle, error-free backdrop reserved for creators without a declared header
/// cover so the header and avatar share one canonical position across plugins.
class _UnifiedCreatorBackdrop extends StatelessWidget {
  const _UnifiedCreatorBackdrop();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              scheme.primaryContainer.withValues(alpha: 0.22),
              scheme.surfaceContainerHighest,
            ),
            scheme.surfaceContainerLow,
          ],
        ),
      ),
    );
  }
}

class _CreatorImagePlaceholder extends StatelessWidget {
  const _CreatorImagePlaceholder(
    this.avatar,
    this.status, {
    this.failed = false,
  });
  final bool avatar;
  final String status;
  final bool failed;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: status,
      child: ColoredBox(
        color: colors.primaryContainer,
        child: Center(
          child: avatar
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      failed
                          ? Icons.broken_image_outlined
                          : Icons.person_outline,
                      size: failed ? 28 : 40,
                      color: colors.onPrimaryContainer,
                    ),
                    if (failed)
                      Text(
                        ht('hCreatorImageFailed'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colors.onPrimaryContainer,
                        ),
                      ),
                  ],
                )
              : Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.panorama_outlined,
                        size: 32,
                        color: colors.onPrimaryContainer,
                      ),
                      const SizedBox(height: 8),
                      Flexible(
                        child: Text(
                          status,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: colors.onPrimaryContainer),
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
