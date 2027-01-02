import 'package:wowgallery/plugins/source_operation_policy.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/work_cover.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../shared/widgets/wow_components.dart';
import 'gallery_detail_preview.dart';
import 'gallery_episode_picker.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

/// A source-authored ordered document. Entries stay in the records stream,
/// including text, unavailable content and repeated references to the same work.
class GalleryOrderedRecord extends StatelessWidget {
  const GalleryOrderedRecord(
    this.registry,
    this.instanceId,
    this.description,
    this.record, {
    this.onAction,
    this.episodeDirectory,
    super.key,
  });

  final SourceRegistry registry;
  final String instanceId;
  final SourceDescription description;
  final Map<String, dynamic> record;
  final Future<void> Function(Map<String, dynamic>)? onAction;
  final GalleryEpisodeDirectory? episodeDirectory;

  static bool supports(Map<String, dynamic> record) => const {
    'orderedCollection',
    'orderedHeader',
    'orderedEntry',
  }.contains(record['kind']);

  Uri? _link(Object? value) {
    final uri = Uri.tryParse('$value');
    return uri != null &&
            ['https', 'http'].contains(uri.scheme) &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final data = registry.presentUi(instanceId, record);
    final header = data['kind'] != 'orderedEntry';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final work = jsonMap(data['work']);
    final entryWork = SourceWork.fromJson(instanceId, work);
    if (work.isNotEmpty &&
        registry.hidden(registry.gallery.present(entryWork))) {
      return Padding(
        key: ValueKey('ordered/$instanceId/${data['id']}'),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: GalleryPanel(
          radius: WowDesignTokens.controlRadius,
          backgroundColor: tokens.subtle.withValues(alpha: 0.7),
          borderColor: tokens.border.withValues(alpha: 0.5),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(
                  Icons.visibility_off_outlined,
                  size: 18,
                  color: tokens.muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    ht('hOrderedEntryHidden'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final creator = jsonMap(data['creator']);
    final url = _link(data['url']);
    final operation = data['browseOperation'];
    final workId = work['id'];
    VoidCallback? open;
    if (operation is String && description.capabilities.supports(operation)) {
      open = () => context.push(
        browsePath(instanceId, operation, {
          'id': data['collectionId'] ?? data['id'],
          ...jsonMap(data['parameters']),
        }),
      );
    } else if (data['contentType'] == 'work' &&
        workId is String &&
        workId.isNotEmpty &&
        description.capabilities.supports('getWork')) {
      // Never turn a collection cover into a fully loaded artwork snapshot.
      open = () {
        final ref = WorkRef(instanceId, workId);
        final directory = episodeDirectory;
        context.push(
          workPath(ref),
          extra: directory?.canOpen(registry, ref) == true
              ? GalleryDetailRouteData(episodeDirectory: directory)
              : null,
        );
      };
    } else if (url != null) {
      open = () async {
        try {
          if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
            throw FormatException(ht('hCouldNotOpenTheOriginalArticle520'));
          }
        } catch (error) {
          if (context.mounted) {
            showWowToast(context, sourceError(error), tone: WowToastTone.error);
          }
        }
      };
    }
    final preview = entryWork.displayCover ?? jsonMap(data['preview']);
    final title = '${data['title'] ?? work['title'] ?? ''}';
    final body = '${data['text'] ?? data['description'] ?? ''}';
    final creatorName = '${creator['name'] ?? ''}';
    final typeLabel = '${data['typeLabel'] ?? ''}';
    final notice = '${data['notice'] ?? ''}';
    final submitLabel = '${data['submitLabel'] ?? ''}';
    final actions = onAction == null
        ? <Map<String, dynamic>>[]
        : jsonMaps(data['actions'])
              .where(
                (action) => sourceActionAvailable(
                  description,
                  action,
                  entity: data,
                  workId: '${data['id'] ?? ''}',
                ),
              )
              .toList();
    final trailingIcon = url != null && data['contentType'] != 'work'
        ? Icons.open_in_new_rounded
        : Icons.chevron_right_rounded;
    final hasActions =
        actions.isNotEmpty || (submitLabel.isNotEmpty && open != null);

    Widget buildActionRow() => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final action in actions)
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(48, 36),
                tapTargetSize: MaterialTapTargetSize.padded,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                side: BorderSide(color: tokens.border.withValues(alpha: 0.75)),
                shape: const StadiumBorder(),
              ),
              onPressed: () => onAction!(action),
              child: Text('${action['label'] ?? action['id']}'),
            ),
          if (submitLabel.isNotEmpty && open != null)
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(48, 36),
                tapTargetSize: MaterialTapTargetSize.padded,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: const StadiumBorder(),
              ),
              onPressed: open,
              icon: const Icon(Icons.visibility_outlined, size: 16),
              label: Text(submitLabel),
            ),
        ],
      ),
    );

    Widget buildNoticeBox() => Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: tokens.subtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: tokens.border.withValues(alpha: 0.5),
          width: 0.6,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 14, color: tokens.muted),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              notice,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.muted,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );

    Widget buildThumbnail({required double width, required double height}) =>
        Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: tokens.subtle,
            borderRadius: BorderRadius.circular(
              header
                  ? WowDesignTokens.controlRadius
                  : WowDesignTokens.tileRadius,
            ),
            border: Border.all(
              color: tokens.border.withValues(alpha: 0.6),
              width: 0.6,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: GalleryRestrictedPreview(
            registry,
            entryWork,
            child: SourceImage(
              registry: registry,
              ref: AssetRef(
                WorkRef(instanceId, '$workId'),
                '${preview['id'] ?? 'cover'}',
                quality: 'thumbnail',
              ),
              asset: preview,
              fit: BoxFit.cover,
            ),
          ),
        );

    // 1. Header / Collection editorial hero panel
    if (header) {
      final content = Padding(
        padding: const EdgeInsets.all(WowDesignTokens.space12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (preview.isNotEmpty) ...[
                  buildThumbnail(width: 96, height: 120),
                  const SizedBox(width: WowDesignTokens.space12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (typeLabel.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: WowStatusBadge(
                            label: typeLabel,
                            color: scheme.primary,
                          ),
                        ),
                      if (title.isNotEmpty)
                        Text(
                          sourcePlainText(title),
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: tokens.text,
                            height: 1.25,
                          ),
                        ),
                      if (creatorName.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Row(
                            children: [
                              Icon(
                                Icons.person_outline_rounded,
                                size: 15,
                                color: tokens.muted,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  '${data['creatorLabel'] ?? ''} $creatorName'
                                      .trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.muted,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                if (open != null && submitLabel.isEmpty)
                  Icon(trailingIcon, color: tokens.muted, semanticLabel: title),
              ],
            ),
            if (body.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  body,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.text.withValues(alpha: 0.88),
                    height: 1.45,
                  ),
                ),
              ),
            if (notice.isNotEmpty) buildNoticeBox(),
            if (hasActions) buildActionRow(),
          ],
        ),
      );
      return Padding(
        key: ValueKey('ordered/$instanceId/${data['id']}'),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: GalleryPanel(
          radius: WowDesignTokens.cardRadius,
          backgroundColor: tokens.surface,
          borderColor: tokens.border.withValues(alpha: 0.65),
          child: submitLabel.isEmpty && open != null
              ? InkWell(
                  onTap: open,
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.cardRadius,
                  ),
                  child: content,
                )
              : content,
        ),
      );
    }

    // 2. Text-only section divider or inset callout (no preview, no tap target)
    if (preview.isEmpty && open == null && !hasActions) {
      final isSectionHeading =
          title.isNotEmpty && body.isEmpty && notice.isEmpty;
      if (isSectionHeading) {
        return Padding(
          key: ValueKey('ordered/$instanceId/${data['id']}'),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Row(
            children: [
              Container(
                width: 3.5,
                height: 16,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  sourcePlainText(title),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
              ),
              if (typeLabel.isNotEmpty)
                WowStatusBadge(label: typeLabel, color: tokens.muted),
            ],
          ),
        );
      }
      return Padding(
        key: ValueKey('ordered/$instanceId/${data['id']}'),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: tokens.subtle.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
            border: Border.all(
              color: tokens.border.withValues(alpha: 0.55),
              width: 0.6,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (typeLabel.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: WowStatusBadge(label: typeLabel, color: tokens.muted),
                ),
              if (title.isNotEmpty)
                Text(
                  sourcePlainText(title),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
              if (creatorName.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '${data['creatorLabel'] ?? ''} $creatorName'.trim(),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ),
              if (body.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(top: title.isNotEmpty ? 4 : 0),
                  child: Text(
                    body,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.text.withValues(alpha: 0.86),
                      height: 1.45,
                    ),
                  ),
                ),
              if (notice.isNotEmpty) buildNoticeBox(),
            ],
          ),
        ),
      );
    }

    // 3. Ordered entry horizontal editorial media card
    final entryContent = Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (preview.isNotEmpty) ...[
                buildThumbnail(width: 120, height: 92),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (typeLabel.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: WowStatusBadge(
                          label: typeLabel,
                          color: scheme.primary,
                        ),
                      ),
                    if (title.isNotEmpty)
                      Text(
                        sourcePlainText(title),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: tokens.text,
                          height: 1.3,
                        ),
                      ),
                    if (creatorName.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '${data['creatorLabel'] ?? ''} $creatorName'.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                      ),
                    if (body.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          body,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                            height: 1.35,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (open != null && submitLabel.isEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 6),
                  child: Icon(
                    trailingIcon,
                    size: 20,
                    color: tokens.muted,
                    semanticLabel: title,
                  ),
                ),
            ],
          ),
          if (notice.isNotEmpty) buildNoticeBox(),
          if (hasActions) buildActionRow(),
        ],
      ),
    );

    return Padding(
      key: ValueKey('ordered/$instanceId/${data['id']}'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: GalleryPanel(
        radius: WowDesignTokens.controlRadius,
        backgroundColor: tokens.surface,
        borderColor: tokens.border.withValues(alpha: 0.6),
        child: submitLabel.isEmpty && open != null
            ? InkWell(
                onTap: open,
                borderRadius: BorderRadius.circular(
                  WowDesignTokens.controlRadius,
                ),
                child: entryContent,
              )
            : entryContent,
      ),
    );
  }
}
