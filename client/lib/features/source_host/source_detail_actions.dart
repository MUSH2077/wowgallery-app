part of 'source_detail.dart';

class _WorkDetailActions {
  _WorkDetailActions(
    this._content,
    this.context, {
    required this.changed,
    required this.downloads,
  });
  final _WorkDetailContent _content;
  final BuildContext context;
  final VoidCallback changed;
  final Future<SourceDownloadQueue> Function() downloads;
  bool busy = false;

  Future<void> run(Future<void> Function() action) async {
    busy = true;
    changed();
    try {
      await action();
    } catch (error) {
      if (context.mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (context.mounted) {
        busy = false;
        changed();
      }
    }
  }

  Future<void> editFavorite() async {
    final registry = _content.registry!;
    final work = registry.gallery.present(_content.work!);
    final session = registry.browseSessionContext(work.instanceId);
    if (await showGalleryAction(
          context,
          _content.registry!,
          work.ref,
          galleryLongPressAction(_content.description, 'favorite')!,
          entity: work.data,
        ) &&
        context.mounted &&
        session == registry.browseSessionContext(work.instanceId)) {
      if (galleryLongPressAction(
            _content.description,
            'favorite',
          )?['confirmedWrite'] ==
          true) {
        return;
      }
      await run(() => favorite(edited: true, previous: work));
    }
  }

  Future<void> favorite({bool edited = false, SourceWork? previous}) async {
    final registry = _content.registry!;
    final work = previous ?? registry.gallery.present(_content.work!);
    final session = registry.browseSessionContext(work.instanceId);
    bool current() =>
        context.mounted &&
        session == registry.browseSessionContext(work.instanceId);
    if (!current()) return;
    final interaction = galleryTargetInteractions(
      registry.cachedDescription(work.instanceId) ?? _content.description,
      'favorite',
    ).firstOrNull;
    if (!edited && interaction != null) {
      await performGalleryInteraction(
        context,
        registry,
        work.instanceId,
        work.id,
        interaction,
        entity: work.data,
      );
      return;
    }
    final favorite = edited || !work.isFavorite;
    if (!edited) {
      await registry.call(work.instanceId, 'favorite', {
        'id': work.id,
        'value': favorite,
      });
    }
    if (!current()) return;
    final config = registry.store.find(work.instanceId).config;
    if (favorite &&
        !work.isFavorite &&
        config['followAfterBookmark'] == true &&
        work.creator['id'] != null &&
        galleryActionAppliesTo(
          registry.cachedDescription(work.instanceId),
          'follow',
          registry.gallery.entity(work.instanceId, 'creator', work.creator),
          scope: 'creator',
        )) {
      await registry.call(work.instanceId, 'follow', {
        'id': work.creator['id'],
        'value': true,
      });
    }
    if (!current()) return;
    if (favorite &&
        !work.isFavorite &&
        config['downloadAfterBookmark'] == true &&
        SourceMediaPolicy(_content.description).canSaveImages(work)) {
      await (await downloads()).enqueue(work, applyBookmark: false);
    }
    if (current()) {
      _content.replaceWork(
        SourceWork.fromJson(work.instanceId, {
          ...work.data,
          'isFavorite': favorite,
        }),
      );
    }
  }

  VoidCallback? tagTap(String tag) {
    final target = _content.description?.tagDestination(tag);
    return target == null
        ? null
        : () => page(target.operation, parameters: target.parameters);
  }

  void page(
    String operation, {
    String? id,
    String? query,
    String? label,
    Map<String, dynamic> parameters = const {},
  }) {
    context.push(
      browsePath(_content.workRef.instanceId, operation, {
        ...parameters,
        if (operation != 'search') 'id': id ?? _content.workRef.id,
        if (query != null) 'query': query,
      }),
      extra:
          label ??
          (operation == 'series'
              ? ht('hSeries522')
              : operation == 'related'
              ? ht('hRelatedWorks545')
              : ht('hWork686')),
    );
  }

  Future<void> tagActions(SourceWork work, String tag) async {
    final registry = _content.registry!;
    final sessionContext = registry.browseSessionContext(work.instanceId);
    final saved =
        (_content.registry!.gallery.local(work.instanceId)['savedTags']
                    as List? ??
                [])
            .contains(tag);
    final action = await showWowActionSheet<String>(
      context: context,
      builder: (context) => WowActionSheet(
        title: tag,
        sections: [
          WowActionSection(
            children: [
              ListTile(
                leading: Icon(
                  saved
                      ? Icons.bookmark_remove_outlined
                      : Icons.bookmark_add_outlined,
                ),
                title: Text(
                  saved
                      ? ht('hUnfavoriteTag395')
                      : ht('hFavoritedTagsLocal450'),
                ),
                onTap: () => Navigator.pop(context, 'save'),
              ),
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: Text(ht('hCopyTag208')),
                onTap: () => Navigator.pop(context, 'copy'),
              ),
              if (_content.description!.capabilities.supports('wiki') ||
                  supportsTagRelations(_content.description!))
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: Text(ht('hViewTagInformation105')),
                  onTap: () => Navigator.pop(context, 'wiki'),
                ),
            ],
          ),
          WowActionSection(
            destructive: true,
            children: [
              ListTile(
                leading: Icon(
                  Icons.block_outlined,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  ht('hBlockedTagsLocal366'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () => Navigator.pop(context, 'block'),
              ),
            ],
          ),
        ],
      ),
    );
    if (!context.mounted ||
        action == null ||
        !identical(registry, _content.registry) ||
        work.instanceId != _content.workRef.instanceId ||
        work.id != _content.workRef.id ||
        sessionContext != registry.browseSessionContext(work.instanceId)) {
      return;
    }
    await run(() async {
      if (action == 'save') {
        await _content.registry!.gallery.toggleSavedTag(work.instanceId, tag);
      }
      if (action == 'copy') await Clipboard.setData(ClipboardData(text: tag));
      if (action == 'wiki' && context.mounted) {
        if (supportsTagRelations(_content.description!)) {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  TagInformationPage(_content.registry!, work.instanceId, tag),
            ),
          );
        } else {
          page('wiki', query: tag);
        }
      }
      if (action == 'block') {
        await _content.registry!.gallery.block(work.instanceId, 'tag', tag);
      }
    });
  }
}
