import 'dart:async';
import 'dart:math' as math;
import 'gallery_browse_display.dart';
import '../../library/library_list_query.dart';
import '../../library/library_list_session.dart';
import 'source_local_scope.dart';
import 'primary_navigation.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/group_tree.dart';
import '../../shared/widgets/wow_alphabet_index_bar.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/local_favorites.dart';
import '../../plugins/saved_download_files.dart';
import '../../plugins/source_registry.dart';
import 'source_widgets.dart';
import 'library_work_cover.dart';
import 'gallery_grid.dart';
import 'gallery_declarative_layouts.dart';
import 'group_tree_ui.dart';
import 'work_selection_overlay.dart';
import 'gallery_detail_preview.dart';
import 'gallery_controls.dart';
import '../../shared/widgets/gallery_options_sheet.dart';

import '../../library/library_providers.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../library/library_activity.dart';
import '../../shared/widgets/wow_toast.dart';
export '../../library/library_providers.dart' show localFavoritesProvider;

/// Permanent deletion dialog with an opt-in (unchecked by default) checkbox
/// to also delete bound MediaStore files owned by this application.
Future<({bool confirmed, bool deleteLocalFiles})>
showPermanentDeleteLibraryDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  required int boundLocalFileCount,
}) async {
  var deleteLocalFiles = false;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final tokens = WowDesignTokens.of(dialogContext);
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message),
              const SizedBox(height: 12),
              CheckboxListTile(
                key: const ValueKey('delete-local-media-checkbox'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: deleteLocalFiles,
                onChanged: (value) =>
                    setDialogState(() => deleteLocalFiles = value == true),
                title: Text(
                  boundLocalFileCount > 0
                      ? '${ht('hIngestionDeleteLocalFiles')} ($boundLocalFileCount)'
                      : ht('hIngestionDeleteLocalFiles'),
                ),
                subtitle: Text(
                  ht('hIngestionDeleteLocalFilesHint'),
                  style: Theme.of(
                    dialogContext,
                  ).textTheme.bodySmall?.copyWith(color: tokens.muted),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ht('hCancel393')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: tokens.danger,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    ),
  );
  return (confirmed: confirmed == true, deleteLocalFiles: deleteLocalFiles);
}

Future<void> _cleanupLocalMediaOnPermanentDelete(
  BuildContext context,
  LocalFavoriteStore store,
  Iterable<WorkRef> refs, {
  required bool deleteLocalFiles,
}) async {
  final db = store.database;
  if (db == null) return;
  final refList = refs.toList();
  final uris = <String>[
    for (final ref in refList)
      for (final binding in db.readWorkLocalMedia(ref)) binding.localUri,
  ];
  OwnedMediaDeleteResult? deleteResult;
  if (deleteLocalFiles && uris.isNotEmpty) {
    deleteResult = await const SavedDownloadFiles().deleteOwnedMedia(uris);
  }
  await db.removeWorkLocalMediaForWorks(refList);
  if (deleteResult != null &&
      context.mounted &&
      (deleteResult.skipped.isNotEmpty || deleteResult.failed.isNotEmpty)) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final kept = deleteResult.skipped.length + deleteResult.failed.length;
    showWowToast(
      context,
      isZh
          ? '已删除 ${deleteResult.deleted.length} 个本机文件，另有 $kept 个非本应用自有或不可删文件已保留'
          : 'Deleted ${deleteResult.deleted.length} local files; $kept unowned or protected files were kept',
      tone: WowToastTone.warning,
    );
  }
}

Future<void> _feedback(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error) {
    if (context.mounted) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  }
}

Future<String?> _nameDialog(BuildContext context, {String? name}) async {
  return showDialog<String>(
    context: context,
    builder: (_) => _CategoryNameDialog(name),
  );
}

class _CategoryNameDialog extends StatefulWidget {
  const _CategoryNameDialog(this.name);
  final String? name;
  @override
  State<_CategoryNameDialog> createState() => _CategoryNameDialogState();
}

class _CategoryNameDialogState extends State<_CategoryNameDialog> {
  late final _controller = TextEditingController(text: widget.name);
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return AlertDialog(
      title: Text(
        widget.name == null ? ht('hNewCategory549') : ht('hRenameCategory658'),
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 64,
        decoration: InputDecoration(labelText: ht('hCategoryName201')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(ht('hCancel393')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(ht('hSave44')),
        ),
      ],
    );
  }
}

Future<void> editLocalFavorite(
  BuildContext context,
  WidgetRef ref,
  SourceRegistry registry,
  SourceWork work,
) async {
  await _feedback(context, () async {
    final store = await ref.read(localFavoritesProvider.future);
    final activity = ref.read(libraryActivityProvider(registry));
    final key = libraryWorkKey(work.ref);
    if (activity.busy(key)) return;
    final saved = store.find(work.ref);
    if (saved == null ||
        (registry.store.instances.any((s) => s.id == work.instanceId) &&
            saved.coverEpoch != registry.favoriteCoverEpoch(work.instanceId) &&
            registry.cachedCover(work) != null)) {
      await activity.run(
        key,
        'import',
        () => store.add(
          work,
          registry.store.find(work.instanceId),
          starred: false,
          cachedCover: registry.cachedCover(work),
          coverKind: registry.cachedCoverKind(work),
          coverEpoch: registry.favoriteCoverEpoch(work.instanceId),
        ),
      );
    }
    if (!context.mounted) return;
    await showWowFormSheet<void>(
      context: context,
      builder: (context) => HostActionTheme(
        instanceId: work.instanceId,
        child: ListenableBuilder(
          listenable: Listenable.merge([store, activity]),
          builder: (context, _) {
            final busy = activity.busy(key);
            final selected = store.find(work.ref)?.categoryIds ?? {};
            return SizedBox(
              height: MediaQuery.sizeOf(context).height * .65,
              child: Column(
                children: [
                  ListTile(
                    title: Text(ht('hMyLibraryManageWorks517')),
                    subtitle: Text(
                      ht(
                        'hSelectMultipleCategoriesNoSelectionUsesUncategorized296',
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        SwitchListTile(
                          title: Text(ht('hStarred556')),
                          secondary: HostActionIcon(
                            work.instanceId,
                            store.find(work.ref)?.starred == true
                                ? Icons.star
                                : Icons.star_outline,
                            selected: store.find(work.ref)?.starred == true,
                            busy: activity.action(key) == 'star',
                          ),
                          value: store.find(work.ref)?.starred == true,
                          onChanged: busy
                              ? null
                              : (value) => _feedback(
                                  context,
                                  () => activity.run(
                                    key,
                                    'star',
                                    () => store.setStar(work.ref, value),
                                  ),
                                ),
                        ),
                        if (store.find(work.ref)?.snapshot['assets'] is! List ||
                            jsonMaps(
                              store.find(work.ref)?.snapshot['assets'],
                            ).isEmpty)
                          ListTile(
                            subtitle: Text(
                              ht(
                                'hMetadataIsIncompleteCollectedRecordsAreRetained675',
                              ),
                            ),
                          ),
                        for (final node in store.categoryTree.flatten().where(
                          (n) =>
                              !store.categoryTree.isInRecycleBinSubtree(n.id),
                        ))
                          CheckboxListTile(
                            contentPadding: EdgeInsets.only(
                              left: 16.0 + node.depth * 20.0,
                              right: 16,
                            ),
                            title: Text(
                              node.depth == 0 ? node.name : '↳ ${node.name}',
                            ),
                            value: selected.contains(node.id),
                            secondary: HostActionIcon(
                              work.instanceId,
                              node.depth == 0
                                  ? Icons.folder_outlined
                                  : Icons.subdirectory_arrow_right_rounded,
                              busy: activity.action(key) == 'category',
                            ),
                            onChanged: busy
                                ? null
                                : (value) => _feedback(
                                    context,
                                    () => activity.run(
                                      key,
                                      'category',
                                      () => store.setCategory(
                                        work.ref,
                                        node.id,
                                        value == true,
                                      ),
                                    ),
                                  ),
                          ),
                        ListTile(
                          leading: HostActionIcon(
                            work.instanceId,
                            Icons.create_new_folder_outlined,
                          ),
                          enabled: !busy,
                          title: Text(ht('hNewCategory549')),
                          onTap: () async {
                            final name = await _nameDialog(context);
                            if (name != null && context.mounted) {
                              await _feedback(
                                context,
                                () => activity.run(key, 'category', () async {
                                  final id = await store.createCategory(name);
                                  await store.setCategory(work.ref, id, true);
                                }),
                              );
                            }
                          },
                        ),
                        Builder(
                          builder: (context) {
                            final isZh =
                                HostStrings.locale.languageCode == 'zh';
                            final currentItem = store.find(work.ref);
                            final inTrash =
                                currentItem != null &&
                                store.isInRecycleBin(currentItem);
                            final danger = WowDesignTokens.of(context).danger;
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (inTrash)
                                  ListTile(
                                    leading: const Icon(
                                      Icons.restore_from_trash_rounded,
                                    ),
                                    enabled: !busy,
                                    title: Text(
                                      isZh ? '从回收站还原' : 'Restore from bin',
                                    ),
                                    onTap: () async {
                                      await _feedback(
                                        context,
                                        () => activity.run(
                                          key,
                                          'restore',
                                          () => store.restoreFromRecycleBin(
                                            work.ref,
                                          ),
                                        ),
                                      );
                                      if (context.mounted) {
                                        Navigator.pop(context);
                                      }
                                    },
                                  ),
                                ListTile(
                                  leading: Icon(
                                    inTrash
                                        ? Icons.delete_forever_outlined
                                        : Icons.delete_outline_rounded,
                                    color: danger,
                                  ),
                                  enabled: !busy,
                                  title: Text(
                                    inTrash
                                        ? (isZh ? '彻底删除' : 'Delete permanently')
                                        : (isZh
                                              ? '移至回收站'
                                              : 'Move to Recycle Bin'),
                                    style: TextStyle(color: danger),
                                  ),
                                  onTap: () async {
                                    if (inTrash) {
                                      final boundCount =
                                          store.database
                                              ?.readWorkLocalMedia(work.ref)
                                              .length ??
                                          0;
                                      final decision =
                                          await showPermanentDeleteLibraryDialog(
                                            context: context,
                                            title: isZh
                                                ? '彻底删除此作品记录？'
                                                : 'Delete this record permanently?',
                                            message: ht(
                                              'hLibraryBatchRemoveExplanation',
                                            ),
                                            confirmLabel: isZh
                                                ? '彻底删除'
                                                : 'Delete permanently',
                                            boundLocalFileCount: boundCount,
                                          );
                                      if (!decision.confirmed ||
                                          !context.mounted) {
                                        return;
                                      }
                                      await _feedback(
                                        context,
                                        () => activity.run(
                                          key,
                                          'remove',
                                          () async {
                                            await _cleanupLocalMediaOnPermanentDelete(
                                              context,
                                              store,
                                              [work.ref],
                                              deleteLocalFiles:
                                                  decision.deleteLocalFiles,
                                            );
                                            await store.remove(work.ref);
                                          },
                                        ),
                                      );
                                    } else {
                                      await _feedback(
                                        context,
                                        () => activity.run(
                                          key,
                                          'trash',
                                          () =>
                                              store.moveToRecycleBin(work.ref),
                                        ),
                                      );
                                    }
                                    if (context.mounted) {
                                      Navigator.pop(context);
                                    }
                                  },
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(ht('hDone510')),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  });
}

class LocalFavoritesScreen extends ConsumerStatefulWidget {
  const LocalFavoritesScreen({
    this.initialStarredOnly = false,
    this.initialQuery,
    super.key,
  });
  final bool initialStarredOnly;
  final LibraryListQuery? initialQuery;
  @override
  ConsumerState<LocalFavoritesScreen> createState() =>
      _LocalFavoritesScreenState();
}

class _LocalFavoritesScreenState extends ConsumerState<LocalFavoritesScreen> {
  String? get _fixedInstance =>
      SourceLocalScope.maybeOf(context)?.instanceId ??
      widget.initialQuery?.instanceId;
  late String _query = widget.initialQuery?.text ?? '';
  late final _searchController = TextEditingController(text: _query);
  late String? _source = widget.initialQuery?.sourceId,
      _author = widget.initialQuery?.author;
  late final Set<String> _categories = {...?widget.initialQuery?.categories};
  late String _starred =
      widget.initialQuery?.starred.name ??
      (widget.initialStarredOnly ? 'include' : 'ignore');
  late String _sort = widget.initialQuery?.sort.name ?? 'newest';
  final _scroll = ScrollController();
  LibraryListSession? _session;
  LocalFavoriteStore? _optionsStore;
  int? _optionsGeneration;
  Future<LibraryListOptions>? _options;
  final _selectionController = WorkSelectionController();
  bool _batchBusy = false, _batchCommitting = false;
  int _timelineColumns = 4;

  Future<void> _batch(
    LocalFavoriteStore store,
    LibraryBatchAction action, {
    required List<WorkRef> refs,
    VoidCallback? onCompleted,
  }) async {
    final validRefs = refs.where((ref) => store.find(ref) != null).toList();
    if (_batchBusy || validRefs.isEmpty) return;
    setState(() => _batchBusy = true);
    try {
      String? category;
      if (action == LibraryBatchAction.addCategory ||
          action == LibraryBatchAction.removeCategory) {
        category = await showGroupPickerDialog(
          context,
          title: ht(
            action == LibraryBatchAction.addCategory
                ? 'hLibraryBatchAddCategory'
                : 'hLibraryBatchRemoveCategory',
          ),
          tree: store.categoryTree,
        );
        if (category == null) return;
      }
      var deleteLocalFiles = false;
      if (action == LibraryBatchAction.remove && mounted) {
        final isZh = HostStrings.locale.languageCode == 'zh';
        final boundCount = store.database == null
            ? 0
            : validRefs.fold<int>(
                0,
                (sum, r) => sum + store.database!.readWorkLocalMedia(r).length,
              );
        final decision = await showPermanentDeleteLibraryDialog(
          context: context,
          title: isZh
              ? '彻底删除 ${validRefs.length} 项作品记录？'
              : 'Delete ${validRefs.length} library works permanently?',
          message: ht('hLibraryBatchRemoveExplanation'),
          confirmLabel: isZh ? '彻底删除' : 'Delete permanently',
          boundLocalFileCount: boundCount,
        );
        if (!decision.confirmed) return;
        deleteLocalFiles = decision.deleteLocalFiles;
      }
      if (!mounted) return;
      setState(() => _batchCommitting = true);
      if (action == LibraryBatchAction.remove) {
        await _cleanupLocalMediaOnPermanentDelete(
          context,
          store,
          validRefs,
          deleteLocalFiles: deleteLocalFiles,
        );
      }
      await store.editMany(validRefs, action: action, categoryId: category);
      if (mounted) {
        onCompleted?.call();
        final isZh = HostStrings.locale.languageCode == 'zh';
        if (action == LibraryBatchAction.trash) {
          showWowToast(
            context,
            isZh
                ? '已将 ${validRefs.length} 项作品移至回收站'
                : 'Moved ${validRefs.length} works to Recycle Bin',
            actionLabel: ht('hUndo120'),
            onAction: () => unawaited(
              _feedback(
                context,
                () => store.editMany(
                  validRefs,
                  action: LibraryBatchAction.restore,
                ),
              ),
            ),
          );
        }
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) {
        setState(() {
          _batchBusy = false;
          _batchCommitting = false;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    final session = _session;
    if (!mounted ||
        !_scroll.hasClients ||
        session == null ||
        session.error != null) {
      return;
    }
    if (_scroll.position.extentAfter < 700) unawaited(session.loadMore());
  }

  LibraryListSession _sessionFor(LocalFavoriteStore store) {
    if (!identical(_session?.store, store)) {
      _session?.dispose();
      _session = LibraryListSession(store);
    }
    _session!.select(
      LibraryListQuery(
        instanceId: _fixedInstance,
        sourceId: _source,
        author: _author,
        text: _query,
        categories: _categories,
        starred: LibraryStarFilter.values.byName(_starred),
        sort: LibraryListSort.values.byName(_sort),
      ),
    );
    return _session!;
  }

  @override
  void dispose() {
    _searchController.dispose();
    _selectionController.dispose();
    _session?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _filterOptions(LocalFavoriteStore store, VoidCallback refresh) {
    if (!identical(_optionsStore, store) ||
        _optionsGeneration != store.generation ||
        _options == null) {
      _optionsStore = store;
      _optionsGeneration = store.generation;
      _options = store.listOptions();
    }
    return FutureBuilder<LibraryListOptions>(
      key: ValueKey((store, store.generation)),
      future: _options,
      builder: (_, state) {
        if (state.hasError) {
          return SourceFailure(
            state.error!,
            retry: () => _changed(refresh, () => _options = null),
          );
        }
        if (!state.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return _filters(store, refresh, state.data!);
      },
    );
  }

  Future<void> _pickRecycleBinRetention(LocalFavoriteStore store) async {
    final picked = await showRecycleBinRetentionPicker(
      context,
      currentDays: store.recycleBinRetentionDays,
    );
    if (picked == null || !mounted) return;
    await _feedback(context, () => store.setRecycleBinRetentionDays(picked));
  }

  Future<void> _emptyRecycleBin(LocalFavoriteStore store) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final trashedRefs = store.items
        .where(store.isInRecycleBin)
        .map((item) => item.ref)
        .toList();
    final boundCount = store.database == null
        ? 0
        : trashedRefs.fold<int>(
            0,
            (sum, r) => sum + store.database!.readWorkLocalMedia(r).length,
          );
    final decision = await showPermanentDeleteLibraryDialog(
      context: context,
      title: isZh ? '清空图库回收站？' : 'Empty work Recycle Bin?',
      message: isZh
          ? '回收站中的所有作品记录将被永久移除；默认保留系统图库里的实体文件，不影响远端作品。'
          : 'All work records in the Recycle Bin will be permanently removed. Saved files are kept by default and remote works are unaffected.',
      confirmLabel: isZh ? '清空回收站' : 'Empty bin',
      boundLocalFileCount: boundCount,
    );
    if (!decision.confirmed || !mounted) return;
    await _feedback(context, () async {
      await _cleanupLocalMediaOnPermanentDelete(
        context,
        store,
        trashedRefs,
        deleteLocalFiles: decision.deleteLocalFiles,
      );
      await store.emptyRecycleBin();
      if (mounted) {
        _selectionController.clear();
      }
    });
  }

  void _changed(VoidCallback sheetRefresh, VoidCallback change) {
    setState(change);
    sheetRefresh();
  }

  Widget _filters(
    LocalFavoriteStore store,
    VoidCallback refresh,
    LibraryListOptions options,
  ) {
    final authors = options.authors;
    final fields = <Map<String, dynamic>>[
      {
        'key': 'starred',
        'type': 'tristate',
        'label': ht('hBrowseStarred'),
        'default': 'ignore',
        'options': [
          {'value': 'ignore', 'state': 'ignore', 'label': ht('hBrowseIgnore')},
          {
            'value': 'include',
            'state': 'include',
            'label': ht('hBrowseInclude'),
          },
          {
            'value': 'exclude',
            'state': 'exclude',
            'label': ht('hBrowseExclude'),
          },
        ],
      },
      if (_fixedInstance == null)
        {
          'key': 'source',
          'type': 'select',
          'label': ht('hSource300'),
          'default': '*',
          'options': [
            {'value': '*', 'label': ht('hAllSources402')},
            for (final item in options.sources.entries)
              {'value': item.key, 'label': item.value},
          ],
        },
      {
        'key': 'categories',
        'type': 'multiselect',
        'label': ht('hCategories200'),
        'default': [],
        'options': [
          {'value': '', 'label': ht('hUncategorized514')},
          for (final node in store.categoryTree.flatten())
            {'value': node.id, 'label': store.categoryTree.pathOf(node.id)},
        ],
      },
      {
        'key': 'author',
        'type': 'select',
        'label': ht('hCreator695'),
        'default': '*',
        'options': [
          {'value': '*', 'label': ht('hAllCreators404')},
          for (final entry in authors.entries)
            {'value': entry.key, 'label': entry.value},
        ],
      },
    ];
    final values = BrowseControls(filters: fields).normalize({
      'starred': _starred,
      'source': _source ?? '*',
      'categories': _categories.toList(),
      'author': _author ?? '*',
    });
    void change(String key, dynamic value) => _changed(refresh, () {
      switch (key) {
        case 'starred':
          _starred = '$value';
        case 'categories':
          _categories
            ..clear()
            ..addAll((value as List? ?? []).map((v) => '$v'));
        case 'source':
          _source = value == '*' ? null : '$value';
        case 'author':
          _author = value == '*' ? null : '$value';
      }
    });
    return Column(
      children: [
        ListTile(title: Text(ht('hBrowseLibraryScope'))),
        GalleryConditionSummary(
          fields: fields,
          values: values,
          onChanged: change,
        ),
        GalleryFields(fields: fields, values: values, onChanged: change),
        TextButton(
          onPressed: () => _changed(refresh, () {
            _starred = 'ignore';
            _source = _author = null;
            _categories.clear();
          }),
          child: Text(ht('hBrowseResetFilters')),
        ),
      ],
    );
  }

  Widget _cover(
    SourceRegistry registry,
    LocalFavoriteStore store,
    LocalFavorite item,
    bool fixed,
  ) {
    final media = jsonMaps(item.snapshot['assets']).firstOrNull ?? {};
    final width = (media['width'] as num? ?? 0).toDouble();
    final height = (media['height'] as num? ?? 0).toDouble();
    final ratio = fixed || width <= 0 || height <= 0
        ? 1.0
        : (width / height).clamp(.35, 3.0);
    return AspectRatio(
      aspectRatio: ratio,
      child: LibraryWorkCover(
        key: ValueKey(item.key),
        registry: registry,
        store: store,
        item: item,
        fit:
            fixed &&
                registry.gallery.hostDisplay('library')['coverFit'] == 'contain'
            ? BoxFit.contain
            : BoxFit.cover,
      ),
    );
  }

  Widget _pageBody(LocalFavoriteStore store, SourceRegistry registry) {
    final session = _sessionFor(store);
    return ListenableBuilder(
      listenable: Listenable.merge([session, registry.gallery, registry.store]),
      builder: (context, _) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _onScroll();
        });
        final visible = session.items;
        final byRef = {for (final i in visible) i.key: i};
        final availableSources = visible.isEmpty
            ? const <String>{}
            : {
                for (final source in registry.store.instances)
                  if (source.enabled &&
                      registry.packages.isEnabled(source.pluginId))
                    source.id,
              };
        final works = visible
            .map(
              (i) => SourceWork.fromJson(i.ref.instanceId, {
                ...i.snapshot,
                'id': i.ref.id,
                'title': i.title,
                'tags': i.tags,
                'savedAt': i.savedAt,
                'sourceName': i.sourceName,
                'sourceUnavailable': !availableSources.contains(
                  i.ref.instanceId,
                ),
              }),
            )
            .toList();
        void open(SourceWork work, GalleryDetailRouteData data) {
          final source = registry.store.instances
              .where((s) => s.id == work.instanceId)
              .firstOrNull;
          if (source?.enabled == true &&
              registry.packages.isEnabled(source!.pluginId)) {
            context.push(workPath(work.ref), extra: data);
          } else {
            data.transition?.dispose();
            data.videoHandoff?.close();
            showWowToast(context, ht('hRestoreOrEnableTheOriginalSourceTo386'));
          }
        }

        final isZh = HostStrings.locale.languageCode == 'zh';
        final tree = store.categoryTree;
        final inRecycleBinView =
            _categories.isNotEmpty &&
            _categories.any(tree.isInRecycleBinSubtree);
        final activeBreadcrumbId = _categories.length == 1
            ? _categories.first
            : (_categories.isEmpty && _starred == 'include'
                  ? kStarredGroupId
                  : null);

        final groupTotal = session.groupTotal;
        final filtered =
            _query.isNotEmpty ||
            _author != null ||
            _source != null ||
            (_starred != 'ignore' && activeBreadcrumbId != kStarredGroupId);
        final number = groupTotal == null
            ? '…'
            : filtered
            ? '${HostStrings.number(session.total)} / ${HostStrings.number(groupTotal)}'
            : HostStrings.number(groupTotal);
        return Column(
          children: [
            GroupBreadcrumbBar(
              tree: tree,
              activeGroupId: activeBreadcrumbId,
              allLabel: _categories.length > 1 ? ht('hSelectedGroups') : null,
              activeCount: ActiveGroupCount(
                key: ValueKey((
                  _fixedInstance,
                  activeBreadcrumbId,
                  (_categories.toList()..sort()).join(','),
                )),
                textKey: const Key('library-group-count'),
                text: number,
                semanticLabel: groupTotal == null
                    ? null
                    : ht('hWorks14', [number, '']),
              ),
              defaultGroupId: store.defaultCategoryId,
              onSelect: (id) => setState(() {
                _categories.clear();
                if (id == null) {
                  _starred = 'ignore';
                } else if (isStarredGroupId(id)) {
                  _starred = 'include';
                } else {
                  _categories.add(id);
                  if (_starred == 'include') _starred = 'ignore';
                }
              }),
              onCreateGroup: (parentId) async {
                final name = await showGroupNameDialog(
                  context,
                  title: parentId == null
                      ? ht('hNewCategory549')
                      : (isZh ? '新建子分组' : 'New subgroup'),
                  parentPath: parentId == null ? null : tree.pathOf(parentId),
                );
                if (name != null && context.mounted) {
                  await _feedback(context, () async {
                    await store.createCategory(name, parentId: parentId);
                  });
                }
              },
              onGroupLongPress: (groupId) => showGroupChipContextMenu(
                context: context,
                tree: tree,
                groupId: groupId,
                defaultGroupId: store.defaultCategoryId,
                onCreate: (name, parentId) async {
                  await store.createCategory(name, parentId: parentId);
                },
                onRename: store.renameCategory,
                onMove: store.moveCategory,
                onDelete: store.deleteCategory,
                onSetDefaultGroup: store.setDefaultCategory,
                retentionDays: store.recycleBinRetentionDays,
                onSetRetentionDays: store.setRecycleBinRetentionDays,
                onEmptyRecycleBin: () => _emptyRecycleBin(store),
              ),
            ),
            if (inRecycleBinView)
              RecycleBinBanner(
                itemCount: session.total,
                retentionDays: store.recycleBinRetentionDays,
                onPickRetention: () => _pickRecycleBinRetention(store),
                onEmpty: () => _emptyRecycleBin(store),
              ),
            if (session.loading && works.isNotEmpty)
              const LinearProgressIndicator(),
            if (_batchCommitting) const LinearProgressIndicator(),
            Expanded(
              child: session.loading && works.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : session.error != null && !session.moreError
                  ? SourceFailure(
                      session.error!,
                      retry: () => unawaited(session.reload()),
                    )
                  : works.isEmpty && !session.hasMore
                  ? Center(
                      child: Text(ht('hNoLibraryWorksMatchTheseConditions336')),
                    )
                  : WorkSelectionHost(
                      registry: registry,
                      controller: _selectionController,
                      scopeKey: 'library|${_fixedInstance ?? 'all'}',
                      scrollController: _scroll,
                      allLoadedWorks: () => works
                          .where((work) => !registry.hidden(work))
                          .toList(),
                      batchActionsBuilder: (ctx, selected) {
                        final hostCtrl = WorkSelectionScope.readOf(ctx);
                        if (inRecycleBinView) {
                          return [
                            WorkBatchAction(
                              icon: Icons.restore_from_trash_rounded,
                              label: isZh ? '还原' : 'Restore',
                              onPressed: (items) => _batch(
                                store,
                                LibraryBatchAction.restore,
                                refs: items.map((w) => w.ref).toList(),
                                onCompleted: () => hostCtrl?.clear(),
                              ),
                            ),
                            WorkBatchAction(
                              icon: Icons.delete_forever_outlined,
                              label: isZh ? '彻底删除' : 'Delete permanently',
                              destructive: true,
                              onPressed: (items) => _batch(
                                store,
                                LibraryBatchAction.remove,
                                refs: items.map((w) => w.ref).toList(),
                                onCompleted: () => hostCtrl?.clear(),
                              ),
                            ),
                          ];
                        }
                        return [
                          WorkBatchAction(
                            icon: Icons.star_outline_rounded,
                            label: ht('hStar68'),
                            onPressed: (items) => _batch(
                              store,
                              LibraryBatchAction.star,
                              refs: items.map((w) => w.ref).toList(),
                              onCompleted: () => hostCtrl?.clear(),
                            ),
                          ),
                          WorkBatchAction(
                            icon: Icons.star_border_rounded,
                            label: ht('hUnstar398'),
                            onPressed: (items) => _batch(
                              store,
                              LibraryBatchAction.unstar,
                              refs: items.map((w) => w.ref).toList(),
                              onCompleted: () => hostCtrl?.clear(),
                            ),
                          ),
                          WorkBatchAction(
                            icon: Icons.label_outline_rounded,
                            label: ht('hLibraryBatchAddCategory'),
                            onPressed: (items) => _batch(
                              store,
                              LibraryBatchAction.addCategory,
                              refs: items.map((w) => w.ref).toList(),
                              onCompleted: () => hostCtrl?.clear(),
                            ),
                          ),
                          WorkBatchAction(
                            icon: Icons.label_off_outlined,
                            label: ht('hLibraryBatchRemoveCategory'),
                            onPressed: (items) => _batch(
                              store,
                              LibraryBatchAction.removeCategory,
                              refs: items.map((w) => w.ref).toList(),
                              onCompleted: () => hostCtrl?.clear(),
                            ),
                          ),
                          WorkBatchAction(
                            icon: Icons.delete_outline_rounded,
                            label: isZh ? '移至回收站' : 'Move to bin',
                            destructive: true,
                            onPressed: (items) => _batch(
                              store,
                              LibraryBatchAction.trash,
                              refs: items.map((w) => w.ref).toList(),
                              onCompleted: () => hostCtrl?.clear(),
                            ),
                          ),
                        ];
                      },
                      child: TimelinePinchScaleWrapper(
                        enabled:
                            registry.gallery.hostDisplay('library')['layout'] ==
                            'timeline',
                        columns: resolveTimelineColumns(
                          context,
                          _timelineColumns,
                        ),
                        baseColumns: _timelineColumns,
                        onColumnsChanged: (next) =>
                            setState(() => _timelineColumns = next),
                        child: Builder(
                          builder: (context) {
                            final layout = registry.gallery.hostDisplay(
                              'library',
                            )['layout'];
                            final showIndexBar =
                                works.length >= 4 &&
                                (layout == 'list' || _sort == 'title');
                            final indexMap = showIndexBar
                                ? buildAlphabetIndexMap(
                                    works,
                                    (w) => w.title.isNotEmpty ? w.title : w.id,
                                  )
                                : const <String, int>{};
                            return Stack(
                              children: [
                                CustomScrollView(
                                  controller: _scroll,
                                  slivers: [
                                    SourceWorkSliver.mixed(
                                      registry,
                                      works,
                                      previewContextForWork: (ref) => registry
                                          .browseSessionContext(ref.instanceId),
                                      displayOverride: registry.gallery
                                          .hostDisplay('library'),
                                      workNavigate: open,
                                      imageBuilder: (work, fixed) => _cover(
                                        registry,
                                        store,
                                        byRef[LocalFavorite.fromJson({
                                          'ref': work.ref.toJson(),
                                        }).key]!,
                                        fixed,
                                      ),
                                    ),
                                    SliverToBoxAdapter(
                                      child: session.loadingMore
                                          ? const Padding(
                                              padding: EdgeInsets.all(16),
                                              child: Center(
                                                child:
                                                    CircularProgressIndicator(),
                                              ),
                                            )
                                          : session.moreError
                                          ? SourceFailure(
                                              session.error!,
                                              retry: () =>
                                                  unawaited(session.loadMore()),
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                    SliverToBoxAdapter(
                                      child: SizedBox(
                                        height: math.max(
                                          MediaQuery.paddingOf(context).bottom +
                                              24,
                                          MediaQuery.viewPaddingOf(
                                                context,
                                              ).bottom +
                                              88,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (showIndexBar)
                                  WowAlphabetIndexBar(
                                    letterToIndex: indexMap,
                                    onSelectIndex: (index) {
                                      if (!_scroll.hasClients) return;
                                      final max =
                                          _scroll.position.maxScrollExtent;
                                      final ratio = works.length <= 1
                                          ? 0.0
                                          : index / (works.length - 1);
                                      _scroll.jumpTo(
                                        (ratio * max).clamp(0.0, max),
                                      );
                                    },
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final state = ref.watch(localFavoritesProvider);
    final registry = ref.watch(sourceRegistryProvider).asData?.value;
    final active = PrimaryPageScope.isActive(context);
    return ListenableBuilder(
      listenable: _selectionController,
      builder: (context, child) => PopScope(
        canPop: !active || (!_selectionController.active && !_batchBusy),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && active && _selectionController.active && !_batchBusy) {
            _selectionController.clear();
          }
        },
        child: child!,
      ),
      child: SourceScaffold(
        title: ht('hLibrary491'),
        titleWidget: WowSearchBar(
          controller: _searchController,
          hintText: ht('hSearchLibraryWorksCreatorsTagsOrIds474'),
          onChanged: (v) => setState(() => _query = v),
        ),
        index: 1,
        actions: state.asData == null || registry == null
            ? null
            : [
                GalleryOptionsButton(
                  active:
                      _starred != 'ignore' ||
                      _source != null ||
                      _categories.isNotEmpty ||
                      _author != null,
                  filterBuilder: (context, refresh) => ListenableBuilder(
                    listenable: state.asData!.value,
                    builder: (_, __) =>
                        _filterOptions(state.asData!.value, refresh),
                  ),
                  sortBuilder: (context, refresh) =>
                      GalleryOptionChoice<String>(
                        title: ht('hCollectionTime453'),
                        value: _sort,
                        options: {
                          'newest': ht('hNewestCollectedFirst683'),
                          'oldest': ht('hOldestCollectedFirst685'),
                          'title': ht('hTitle67'),
                        },
                        onChanged: (v) => _changed(refresh, () => _sort = v),
                      ),
                  displayBuilder: (context, refresh) => Column(
                    children: [
                      GalleryBrowseDisplay.host(registry, 'library'),
                      ListTile(
                        subtitle: Text(
                          ht(
                            'hLibraryLayoutIsStoredSeparatelyQualitySensitive497',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
        body: state.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => SourceFailure(
            error,
            retry: () => ref.invalidate(localFavoritesProvider),
          ),
          data: (store) => registry == null
              ? const Center(child: CircularProgressIndicator())
              : _pageBody(store, registry),
        ),
      ),
    );
  }
}
