import 'package:wowgallery/plugins/source_operation_policy.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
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
    final work = jsonMap(data['work']);
    if (work.isNotEmpty &&
        registry.hidden(
          registry.gallery.present(SourceWork.fromJson(instanceId, work)),
        )) {
      return Card(
        key: ValueKey('ordered/$instanceId/${data['id']}'),
        child: ListTile(
          leading: const Icon(Icons.visibility_off_outlined),
          title: Text(ht('hOrderedEntryHidden')),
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
    final assets = jsonMaps(work['assets']);
    final preview = assets.isEmpty ? jsonMap(data['preview']) : assets.first;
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
    return Card(
      key: ValueKey('ordered/$instanceId/${data['id']}'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: submitLabel.isEmpty ? open : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (typeLabel.isNotEmpty)
                Text(typeLabel, style: Theme.of(context).textTheme.labelMedium),
              if (title.isNotEmpty)
                Text(
                  sourcePlainText(title),
                  style: header
                      ? Theme.of(context).textTheme.titleLarge
                      : Theme.of(context).textTheme.titleMedium,
                ),
              if (creatorName.isNotEmpty)
                Text(
                  '${data['creatorLabel'] ?? ''} $creatorName'.trim(),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              if (preview.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: SizedBox(
                    height: 160,
                    width: double.infinity,
                    child: GalleryRestrictedPreview(
                      registry,
                      SourceWork.fromJson(instanceId, work),
                      child: SourceImage(
                        registry: registry,
                        ref: AssetRef(
                          WorkRef(instanceId, '$workId'),
                          '${preview['id'] ?? 'cover'}',
                          quality: 'thumbnail',
                        ),
                        asset: preview,
                      ),
                    ),
                  ),
                ),
              if (body.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(body),
                ),
              if (notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(notice),
                ),
              if (actions.isNotEmpty)
                Wrap(
                  spacing: 8,
                  children: [
                    for (final action in actions)
                      TextButton(
                        onPressed: () => onAction!(action),
                        child: Text('${action['label'] ?? action['id']}'),
                      ),
                  ],
                ),
              if (submitLabel.isNotEmpty && open != null)
                TextButton.icon(
                  onPressed: open,
                  icon: const Icon(Icons.visibility_outlined),
                  label: Text(submitLabel),
                ),
              if (open != null && submitLabel.isEmpty)
                Align(
                  alignment: Alignment.centerRight,
                  child: Icon(
                    url != null && data['contentType'] != 'work'
                        ? Icons.open_in_new
                        : Icons.chevron_right,
                    semanticLabel: title,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
