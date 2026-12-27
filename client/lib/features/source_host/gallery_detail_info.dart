import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../shared/widgets/wow_components.dart';
import 'gallery_rich_text.dart';
import '../../plugins/source_registry.dart';

class GalleryWorkBody extends StatefulWidget {
  const GalleryWorkBody(
    this.text, {
    this.baseUrl,
    this.label,
    this.linkColor,
    this.registry,
    this.reference,
    this.interactive = true,
    super.key,
  });
  final String text;
  final String? baseUrl, label;
  final Color? linkColor;
  final SourceRegistry? registry;
  final WorkRef? reference;
  final bool interactive;

  @override
  State<GalleryWorkBody> createState() => _GalleryWorkBodyState();
}

class _GalleryWorkBodyState extends State<GalleryWorkBody> {
  bool _expanded = false;

  bool get _collapsible {
    final trimmed = widget.text.trim();
    return trimmed.length > 260 || '\n'.allMatches(trimmed).length >= 5;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.text.trim().isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final collapsible = _collapsible;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.label != null && widget.label!.trim().isNotEmpty) ...[
              Text(
                widget.label!,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
            ],
            AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : WowDesignTokens.fastMotion,
              curve: WowDesignTokens.emphasizedDecelerate,
              alignment: Alignment.topLeft,
              child: GalleryRichText(
                widget.text,
                baseUrl: widget.baseUrl,
                linkColor: widget.linkColor,
                registry: widget.registry,
                reference: widget.reference,
                interactive: widget.interactive,
                maxLines: collapsible && !_expanded ? 5 : null,
                overflow: collapsible && !_expanded
                    ? TextOverflow.ellipsis
                    : null,
              ),
            ),
            if (collapsible)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        hostLabel(_expanded ? '收起简介' : '展开简介'),
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      Icon(
                        _expanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: scheme.primary,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class GalleryWorkInformation extends StatelessWidget {
  const GalleryWorkInformation(this.work, {super.key});
  final SourceWork work;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    final stats = jsonMap(work.data['stats']);
    final date = DateTime.tryParse('${work.data['postedAt']}');
    final posted = date == null
        ? work.data['postedAt']?.toString()
        : HostStrings.date(date);
    final asset = work.assets.firstOrNull;
    final width = asset?['width'] is num ? asset!['width'] as num : null;
    final height = asset?['height'] is num ? asset!['height'] as num : null;
    Widget statistic(IconData icon, String name, dynamic value) => Semantics(
      container: true,
      excludeSemantics: true,
      label: '$name ${HostStrings.value(value)}',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              '${[ht('hRating362'), ht('hUpvote622'), ht('hDownvote194')].contains(name) ? '$name ' : ''}${HostStrings.value(value)}',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              if (stats['views'] != null)
                statistic(
                  Icons.remove_red_eye_outlined,
                  ht('hBrowse323'),
                  stats['views'],
                ),
              if (stats['bookmarks'] != null)
                statistic(
                  Icons.favorite_border,
                  ht('hFavorite449'),
                  stats['bookmarks'],
                ),
              if (posted != null)
                statistic(
                  Icons.access_time,
                  work.data['timestampKind'] == 'indexed'
                      ? ht('hCollected452')
                      : ht('hPublish192'),
                  posted,
                ),
              for (final entry in {
                'score': ht('hRating362'),
                'upvotes': ht('hUpvote622'),
                'downvotes': ht('hDownvote194'),
                'likes': ht('hLike521'),
                'replies': ht('hReply250'),
                'reposts': ht('hRepost671'),
              }.entries)
                if (stats[entry.key] != null)
                  statistic(
                    entry.key == 'score'
                        ? Icons.how_to_vote_outlined
                        : entry.key == 'upvotes'
                        ? Icons.thumb_up_outlined
                        : entry.key == 'downvotes'
                        ? Icons.thumb_down_outlined
                        : entry.key == 'likes'
                        ? Icons.thumb_up_outlined
                        : entry.key == 'replies'
                        ? Icons.chat_bubble_outline
                        : Icons.repeat,
                    entry.value,
                    stats[entry.key],
                  ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              SelectableText(
                'ID: ${work.id}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.secondary,
                ),
              ),
              if (width != null &&
                  height != null &&
                  width.isFinite &&
                  height.isFinite &&
                  width > 0 &&
                  height > 0)
                SelectableText(
                  '${width.toInt()} × ${height.toInt()}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.secondary,
                  ),
                ),
              if (work.pageCount > 1)
                Text(
                  ht('hPages29', [work.pageCount]),
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class GalleryDetailTag extends StatelessWidget {
  const GalleryDetailTag(
    this.name, {
    this.translation,
    this.category,
    required this.onTap,
    required this.onLongPress,
    super.key,
  });
  final String name;
  final String? translation;
  final String? category;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    return Semantics(
      button: onTap != null || onLongPress != null,
      hint: onLongPress == null
          ? null
          : ht('hHoldToFavoriteCopyOrBlockTags628'),
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          enableFeedback: false,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                Text(
                  '#$name',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: resolveReadableBadgeAccent(
                      theme.colorScheme.primary,
                      theme.colorScheme.surfaceContainerHighest,
                    ),
                  ),
                ),
                if (category != null)
                  Text(category!, style: theme.textTheme.labelSmall),
                if (translation != null &&
                    translation!.isNotEmpty &&
                    translation != name)
                  Text(translation!, style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
