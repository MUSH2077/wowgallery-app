import 'package:wowgallery/plugins/source_operation_policy.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import 'source_widgets.dart';
import 'gallery_action_bar.dart';
import 'gallery_actions.dart';
import 'gallery_comments.dart';
import 'gallery_detail_info.dart';
import 'gallery_rich_text.dart';
import 'gallery_series_sheet.dart';
import 'gallery_viewer.dart';
import 'gallery_video.dart';
import 'gallery_inline_video.dart';
import '../../shared/widgets/wow_toast.dart';

/// Native skeletons stay intact; declared blocks fill named extension regions.
class GalleryRegion extends StatelessWidget {
  const GalleryRegion(
    this.registry,
    this.description,
    this.reference, {
    required this.name,
    required this.entity,
    this.defaults = const {},
    this.actionsAfterContent = false,
    this.actionsBeforeTags = false,
    super.key,
  });
  final SourceRegistry registry;
  final SourceDescription description;
  final WorkRef reference;
  final String name;
  final Map<String, dynamic> entity;
  final Map<String, Widget> defaults;

  /// Detail actions must not displace inherited text, even with an old order.
  final bool actionsAfterContent;
  final bool actionsBeforeTags;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final region = description.presentation.region(name);
    final hasUnifiedRemoteBox = defaults.containsKey('remoteActions');
    // The host library controls are part of the skeleton, never plugin blocks.
    // When the detail view supplies a unified `remoteActions` box, plugin
    // `actions` blocks in `work.information` are consolidated into it rather
    // than rendered a second time.
    final hasIconBarBlock = region.blocks.any(
      (b) => b.type == 'actions' && b.data['layout'] == 'iconBar',
    );
    final blocks = {
      for (final block in region.blocks)
        if (!{
              'library',
              'hostActions',
              'creator',
              'workControls',
              'remoteActions',
            }.contains(block.id) &&
            !(hasUnifiedRemoteBox && block.type == 'actions'))
          block.id: block,
    };
    final order = region
        .arrange(defaults.keys)
        .where((id) => defaults.containsKey(id) || blocks.containsKey(id))
        .toList();
    bool isRelated(String id) => id == 'related';
    bool isPrimaryRemoteControl(String id) =>
        (blocks[id]?.type == 'actions' &&
            blocks[id]?.data['layout'] == 'iconBar') ||
        const {'interactions', 'workControls', 'remoteActions'}.contains(id);
    bool isControl(String id) =>
        isPrimaryRemoteControl(id) ||
        const {'library', 'actions', 'hostActions'}.contains(id) ||
        blocks[id]?.type == 'actions';
    bool action(String id) =>
        isControl(id) ||
        const {'comments', 'series'}.contains(blocks[id]?.type) ||
        const {
          'activity',
          'origin',
          'comments',
          'series',
          'related',
        }.contains(id);
    // Preserve declared ordering within content while keeping primary remote
    // controls above utility controls, and anchoring related feeds strictly
    // at the bottom of the page.
    List<String> arranged;
    if (actionsAfterContent) {
      final primaryControls = order.where(isPrimaryRemoteControl);
      final secondaryControls = order.where(
        (id) => isControl(id) && !isPrimaryRemoteControl(id),
      );
      final otherActions = order.where(
        (id) => action(id) && !isControl(id) && !isRelated(id),
      );
      final tail = order.where(isRelated);
      final hasIconBar =
          hasIconBarBlock ||
          primaryControls.any(
            (id) =>
                blocks[id]?.type == 'actions' &&
                blocks[id]?.data['layout'] == 'iconBar',
          );
      bool isDeferredBody(String id) =>
          hasIconBar && (id == 'body' || blocks[id]?.type == 'body');
      if (actionsBeforeTags && order.contains('tags')) {
        arranged = [
          ...order.where(
            (id) => id != 'tags' && !action(id) && !isDeferredBody(id),
          ),
          ...primaryControls,
          ...secondaryControls,
          ...order.where(isDeferredBody),
          'tags',
          ...otherActions,
          ...tail,
        ];
      } else {
        arranged = [
          ...order.where((id) => !action(id) && !isDeferredBody(id)),
          ...primaryControls,
          ...secondaryControls,
          ...order.where(isDeferredBody),
          ...otherActions,
          ...tail,
        ];
      }
    } else {
      arranged = [
        ...order.where((id) => !isRelated(id)),
        ...order.where(isRelated),
      ];
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final id in arranged)
          if (blocks.containsKey(id) &&
              (blocks[id]!.dataKey != null ||
                  blocks[id]!.data.containsKey('value') ||
                  !defaults.containsKey(id)))
            _GalleryBlock(registry, description, reference, blocks[id]!, entity)
          else
            defaults[id]!,
      ],
    );
  }
}

class _GalleryBlock extends StatefulWidget {
  const _GalleryBlock(
    this.registry,
    this.description,
    this.reference,
    this.block,
    this.entity,
  );
  final SourceRegistry registry;
  final SourceDescription description;
  final WorkRef reference;
  final SourceBlock block;
  final Map<String, dynamic> entity;
  @override
  State<_GalleryBlock> createState() => _GalleryBlockState();
}

class _GalleryBlockState extends State<_GalleryBlock> {
  SourceRegistry get registry => widget.registry;
  SourceDescription get description => widget.description;
  WorkRef get reference => widget.reference;
  SourceBlock get block => widget.block;
  Map<String, dynamic> get entity => widget.entity;
  late final _originContext = registry.browseSessionContext(
    reference.instanceId,
  );
  bool get available =>
      block.operation != null &&
      description.capabilities.supports(block.operation!);

  void _browse(BuildContext context, {String? id}) => context.push(
    browsePath(reference.instanceId, block.operation!, {
      ...jsonMap(block.data['parameters']),
      'id': id ?? reference.id,
    }),
    extra: block.label,
  );

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final value = block.value(registry.presentUi(reference.instanceId, entity));
    if (!block.supported) {
      return ListTile(
        leading: const Icon(Icons.system_update_outlined),
        title: Text(block.label),
        subtitle: Text(ht('hUpdateTheAppToSupport559', [block.type])),
      );
    }
    switch (block.type) {
      case 'body':
        return value == null || '$value'.trim().isEmpty
            ? const SizedBox.shrink()
            : GalleryWorkBody(
                '$value',
                baseUrl: entity['pageUrl'] as String?,
                label: block.label,
                registry: registry,
                reference: reference,
              );
      case 'statistics':
        return Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            for (final item in jsonMaps(value))
              if (item['value'] != null)
                Text('${item['label']} ${HostStrings.value(item['value'])}'),
          ],
        );
      case 'tags':
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in jsonMaps(value))
              GalleryDetailTag(
                '${tag['name']}',
                translation: tag['translatedName'] as String?,
                onTap: () {
                  if (description.capabilities.supports('search')) {
                    context.push(
                      browsePath(reference.instanceId, 'search', {
                        'query': tag['name'],
                      }),
                    );
                  }
                },
                onLongPress: () async {
                  try {
                    await registry.gallery.toggleSavedTag(
                      reference.instanceId,
                      '${tag['name']}',
                    );
                  } catch (error) {
                    if (context.mounted) {
                      showWowToast(
                        context,
                        sourceError(error),
                        tone: WowToastTone.error,
                      );
                    }
                  }
                },
              ),
          ],
        );
      case 'profile':
        return Column(
          children: [
            for (final field in jsonMaps(value))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${field['label']}'),
                subtitle: SelectableText('${field['value'] ?? ''}'),
                onTap: galleryLink('${field['url']}') == null
                    ? null
                    : () => launchUrl(
                        galleryLink('${field['url']}')!,
                        mode: LaunchMode.externalApplication,
                      ),
              ),
          ],
        );
      case 'list':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final item in jsonMaps(value).take(8))
              SourceWorkCard(
                registry,
                SourceWork.fromJson(reference.instanceId, item),
                previewContext: _originContext,
              ),
            if (available)
              TextButton(
                onPressed: () => _browse(context),
                child: Text(block.label),
              ),
          ],
        );
      case 'series':
        final series = jsonMap(value);
        return !available || series['id'] == null
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: GallerySeriesBannerBar(
                  title: '${series['title'] ?? block.label}',
                  onTap: () => showGallerySeriesSheet(
                    context,
                    registry: registry,
                    instanceId: reference.instanceId,
                    seriesId: '${series['id']}',
                    title: '${series['title'] ?? block.label}',
                    description: description,
                    currentWorkRef: reference,
                  ),
                ),
              );
      case 'comments':
        return reference is CreatorRef ||
                SourceComments(description, reference.id).read == null
            ? const SizedBox.shrink()
            : TextButton(
                onPressed: () =>
                    openGalleryComments(context, registry, reference),
                child: Text(block.label),
              );
      case 'actions':
        final actions = jsonMaps(value ?? block.data['actions']);
        final supportedActions = [
          for (final action in actions)
            if (sourceActionAvailable(
              description,
              action,
              entity: entity,
              workId: reference.id,
              scope:
                  '${action['scope'] ?? (reference is CreatorRef ? 'creator' : 'work')}',
            ))
              action,
        ];
        if (supportedActions.isEmpty) return const SizedBox.shrink();
        if (block.data['layout'] == 'iconBar') {
          return GalleryActionBar(
            registry: registry,
            reference: reference,
            actions: supportedActions,
            entity: entity,
          );
        }
        final scheme = Theme.of(context).colorScheme;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final action in supportedActions)
                WowPressScale(
                  child: TextButton(
                    style: TextButton.styleFrom(
                      backgroundColor: scheme.surfaceContainerHighest,
                      foregroundColor: scheme.onSurface,
                      side: BorderSide(color: scheme.outlineVariant, width: 1),
                      minimumSize: const Size(44, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () async {
                      if (action['page'] == true) {
                        context.push(
                          browsePath(
                            reference.instanceId,
                            SourceActionBinding(action).operation!,
                            {
                              ...jsonMap(action['parameters']),
                              'id': reference.id,
                            },
                          ),
                          extra: '${action['label']}',
                        );
                      } else {
                        await showGalleryAction(
                          context,
                          registry,
                          reference,
                          action,
                          entity: entity,
                        );
                      }
                    },
                    child: Text('${action['label']}'),
                  ),
                ),
            ],
          ),
        );
      case 'media':
        final assets = jsonMaps(value);
        final work = SourceWork.fromJson(reference.instanceId, {
          ...entity,
          'id': reference.id,
          'assets': assets,
        });
        return Column(
          children: [
            for (var i = 0; i < assets.length; i++)
              if (galleryVideoAvailable(registry, assets[i]))
                GalleryInlineVideo(
                  registry,
                  work,
                  assets[i],
                  key: ValueKey((
                    'region-video',
                    reference.instanceId,
                    reference.id,
                    assets[i]['id'],
                  )),
                )
              else if (SourceMediaItem.fromJson(assets[i]).imageSupported)
                GalleryViewerLink(
                  registry: registry,
                  work: work,
                  index: i,
                  builder: (image, open) => InkWell(onTap: open, child: image),
                  media: SourceImage(
                    registry: registry,
                    ref: AssetRef(reference, '${assets[i]['id']}'),
                    asset: assets[i],
                    naturalSize: true,
                  ),
                )
              else
                GalleryUnsupportedMedia(registry, work, assets[i]),
          ],
        );
      default:
        return const SizedBox.shrink();
    }
  }
}
