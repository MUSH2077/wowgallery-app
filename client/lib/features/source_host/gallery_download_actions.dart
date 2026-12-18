import 'package:wowgallery/plugins/source_media_policy.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_containers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_downloads.dart';
import 'source_widgets.dart';
import 'host_library_actions.dart';
import 'local_favorites_screen.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../library/library_activity.dart';
import 'download_enqueue_feedback.dart';
import 'offline_ingest_sheet.dart';
import 'record_selection_preview.dart';
import '../../shared/widgets/wow_selection_bar.dart';
import '../../shared/widgets/wow_toast.dart';

Future<void> saveGalleryPages(
  BuildContext context,
  WidgetRef ref,
  SourceWork work, {
  Set<String>? assetIds,
  String quality = 'original',
  String format = 'original',
  bool applyBookmark = true,
  bool resaveUnavailable = false,
}) async {
  try {
    final result = await (await ref.read(sourceDownloadsProvider.future))
        .enqueue(
          work,
          assetIds: assetIds,
          quality: quality,
          format: format,
          applyBookmark: applyBookmark,
          resaveUnavailable: resaveUnavailable,
        );
    if (context.mounted) {
      showDownloadEnqueueFeedback(
        context,
        result,
        resaveUnavailable: () => saveGalleryPages(
          context,
          ref,
          work,
          assetIds: assetIds,
          quality: quality,
          format: format,
          applyBookmark: applyBookmark,
          resaveUnavailable: true,
        ),
      );
    }
  } catch (error) {
    if (context.mounted) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  }
}

Future<void> showGallerySaveMenu(
  BuildContext context,
  WidgetRef ref,
  SourceRegistry registry,
  SourceWork work,
  int index, {
  bool applyBookmark = true,
  VoidCallback? onCopyImage,
  bool canCopy = false,
  VoidCallback? onShareImage,
  bool canShare = false,
}) async {
  if (work.assets.isEmpty) return;
  final animation = jsonMap(work.data['animation']).isNotEmpty;
  final policy = SourceMediaPolicy(registry.cachedDescription(work.instanceId));
  final saveAllowed = policy.imageDownload(work, work.mediaItems[index]);
  final supported = work.assets
      .where(
        (asset) => policy.imageDownload(work, SourceMediaItem.fromJson(asset)),
      )
      .toList();
  if (!animation &&
      !SourceMediaItem.fromJson(work.assets[index]).imageSupported) {
    return;
  }
  if (saveAllowed &&
      !animation &&
      registry.gallery.display(work.instanceId)['longPressSaveDirect'] ==
          true) {
    await saveGalleryPages(
      context,
      ref,
      work,
      assetIds: {'${work.assets[index]['id']}'},
      applyBookmark: applyBookmark,
    );
    return;
  }
  final choice = await showWowActionSheet<String>(
    context: context,
    builder: (context) => WowActionSheet(
      sections: [
        WowActionSection(
          title: ht('hActionGroupLibrary'),
          children: [
            Consumer(
              builder: (context, menuRef, _) {
                final store = menuRef
                    .watch(localFavoritesProvider)
                    .asData
                    ?.value;
                final activity = menuRef.watch(
                  libraryActivityProvider(registry),
                );
                final key = libraryWorkKey(work.ref);
                return ListenableBuilder(
                  listenable: Listenable.merge([store, activity]),
                  builder: (context, _) {
                    final item = store?.find(work.ref);
                    final busy = activity.busy(key);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          leading: HostActionIcon(
                            work.instanceId,
                            item == null
                                ? Icons.inventory_2_outlined
                                : Icons.inventory_2,
                            selected: item != null,
                            busy: activity.action(key) == 'import',
                          ),
                          title: Text(
                            item == null
                                ? ht('hAddWorkToLibrary691')
                                : ht('hInLibraryManageCategories586'),
                          ),
                          enabled: !busy && store != null,
                          onTap: () => Navigator.pop(context, 'host-library'),
                        ),
                        ListTile(
                          leading: HostActionIcon(
                            work.instanceId,
                            item?.starred == true
                                ? Icons.star
                                : Icons.star_outline,
                            selected: item?.starred == true,
                            busy: activity.action(key) == 'star',
                          ),
                          title: Text(
                            item?.starred == true
                                ? ht('hUnstar398')
                                : ht('hStar68'),
                          ),
                          enabled: !busy && store != null,
                          onTap: () => Navigator.pop(context, 'host-star'),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ],
        ),
        WowActionSection(
          title: ht('hActionGroupPrimary'),
          children: [
            if (saveAllowed && animation) ...[
              ListTile(
                leading: const Icon(Icons.gif_box_outlined),
                title: Text(ht('hExportGif161')),
                onTap: () => Navigator.pop(context, 'gif'),
              ),
              ListTile(
                leading: const Icon(Icons.archive_outlined),
                title: Text(ht('hOriginalZipFrameArchive605')),
                onTap: () => Navigator.pop(context, 'original'),
              ),
            ] else if (saveAllowed) ...[
              ListTile(
                leading: const Icon(Icons.download_outlined),
                title: Text(ht('hSaveCurrentPage47')),
                onTap: () => Navigator.pop(context, 'current'),
              ),
              if (work.assets.length > 1) ...[
                ListTile(
                  leading: const Icon(Icons.checklist_outlined),
                  title: Text(ht('hSelectPagesToSave565')),
                  onTap: () => Navigator.pop(context, 'select'),
                ),
                ListTile(
                  leading: const Icon(Icons.download_for_offline_outlined),
                  title: Text(
                    supported.length == work.assets.length
                        ? ht('hSaveAllPages51')
                        : ht('hSaveAllImages50'),
                  ),
                  onTap: () => Navigator.pop(context, 'all'),
                ),
              ],
            ],
            if (onCopyImage != null)
              ListTile(
                leading: const Icon(Icons.copy),
                title: Text(ht('hCopyImage212')),
                enabled: canCopy,
                onTap: () => Navigator.pop(context, 'copy'),
              ),
            if (onShareImage != null)
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: Text(ht('hShareCurrentImage202')),
                enabled: canShare,
                onTap: () => Navigator.pop(context, 'share'),
              ),
          ],
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'copy') {
    onCopyImage?.call();
    return;
  }
  if (choice == 'share') {
    onShareImage?.call();
    return;
  }
  if (choice == 'host-library') {
    await editLocalFavorite(context, ref, registry, work);
    return;
  }
  if (choice == 'host-star') {
    try {
      final library = await ref.read(localFavoritesProvider.future);
      if (!context.mounted) return;
      await ref.read(libraryActivityProvider(registry)).run(
        libraryWorkKey(work.ref),
        'star',
        () async {
          await importLibraryWorkInteractive(
            context,
            ref,
            registry,
            work,
            toggleStar: true,
            library: library,
            currentAssetId: '${work.assets[index]['id']}',
          );
        },
      );
    } catch (error) {
      if (context.mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
    return;
  }
  final currentId = '${work.assets[index]['id']}';
  Set<String>? initialAssetIds;
  if (choice == 'current') initialAssetIds = {currentId};
  if (choice == 'select') {
    initialAssetIds = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _GalleryPageSelection(
        registry: registry,
        work: work,
        initialIndex: index,
      ),
    );
    if (initialAssetIds == null || !context.mounted) return;
  }
  await runOfflineIngestFlow(
    context,
    ref,
    registry,
    work,
    trigger: OfflineIngestTrigger.manualDownload,
    currentAssetId: currentId,
    initialFormat: choice == 'gif' ? 'gif' : 'original',
    initialAssetIds: initialAssetIds,
    applyBookmark: applyBookmark,
  );
}

class _GalleryPageSelection extends StatefulWidget {
  const _GalleryPageSelection({
    required this.registry,
    required this.work,
    required this.initialIndex,
  });

  final SourceRegistry registry;
  final SourceWork work;
  final int initialIndex;

  @override
  State<_GalleryPageSelection> createState() => _GalleryPageSelectionState();
}

class _GalleryPageSelectionState extends State<_GalleryPageSelection> {
  final _capsuleKey = GlobalKey();
  late final _selected = {widget.initialIndex};
  late final _pageMedia = widget.work.assets
      .map(SourceMediaItem.fromJson)
      .toList();

  bool _available(int index) => SourceMediaPolicy(
    widget.registry.cachedDescription(widget.work.instanceId),
  ).imageDownload(widget.work, _pageMedia[index]);
  String _title(int index) => ht('hPage174', [index + 1]);

  Widget _image(int index, {int cacheWidth = 84}) => SourceImage(
    registry: widget.registry,
    ref: AssetRef(widget.work.ref, _pageMedia[index].id, quality: 'thumbnail'),
    asset: widget.work.assets[index],
    fit: BoxFit.cover,
    cacheWidth: cacheWidth,
  );

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final selected = _selected.toList();
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(ht('hSelectPagesToSave560')),
          leading: CloseButton(onPressed: () => Navigator.pop(context)),
        ),
        body: ListView.builder(
          itemCount: _pageMedia.length,
          itemBuilder: (context, index) => ListTile(
            key: ValueKey(('save-page', index)),
            selected: _selected.contains(index),
            enabled: _available(index),
            leading: SizedBox.square(
              dimension: 40,
              child: _available(index)
                  ? _image(index)
                  : const Icon(Icons.image_not_supported_outlined),
            ),
            title: Text(_title(index)),
            subtitle: _available(index)
                ? null
                : Text(ht('hSavingThisMediaIsNotSupportedYet138')),
            onTap: () => setState(() {
              if (!_selected.remove(index)) _selected.add(index);
            }),
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: WowSelectionBar(
            previewKey: const ValueKey('save-pages-capsule'),
            closeKey: const ValueKey('save-pages-clear'),
            capsuleKey: _capsuleKey,
            capsule: WowSelectionCards(
              count: selected.length,
              thumbnailBuilder: (_, index) => _image(selected[index]),
            ),
            previewLabel: ht('hSelectionSelectedCount', [selected.length]),
            onOpenPreview: selected.isEmpty
                ? null
                : () => showRecordSelectionPreview(
                    context,
                    capsuleKey: _capsuleKey,
                    items: selected,
                    title: _title,
                    media: (index) => _image(index, cacheWidth: 480),
                    onDeselect: (index) =>
                        setState(() => _selected.remove(index)),
                  ),
            onSelectAll: () => setState(() {
              for (var i = 0; i < _pageMedia.length; i++) {
                if (_available(i)) _selected.add(i);
              }
            }),
            onClear: selected.isEmpty ? null : () => setState(_selected.clear),
            actions: [
              WowSelectionAction(
                label: ht('hSave44'),
                icon: Icons.download_rounded,
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.pop(context, {
                        for (final index in selected) _pageMedia[index].id,
                      }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
