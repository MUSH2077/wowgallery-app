import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'settings_location.dart';
import 'settings_metadata.dart';
import 'settings_search_catalog.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../plugins/creator_library.dart';
import '../../plugins/creator_library_service.dart';
import '../../plugins/group_tree.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_runtime.dart';
import 'creator_library_actions.dart';
import 'creator_library_order.dart';
import '../../shared/widgets/wow_alphabet_index_bar.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import 'creator_selection_overlay.dart';
import 'gallery_catalog.dart';
import 'group_tree_ui.dart';
import 'primary_navigation.dart';
import 'creator_alert_settings.dart';
import 'gallery_creator_header.dart';
import 'gallery_creator_pages.dart';
import 'gallery_actions.dart';
import 'gallery_rich_text.dart';
import 'source_branding.dart';
import 'source_identity_icon.dart';
import 'source_widgets.dart';
import '../../library/library_providers.dart';
export '../../library/library_providers.dart' show creatorLibraryProvider;
import 'mixed_creator_browser.dart';
import 'source_local_scope.dart';
import 'creator_account_picker.dart';
import '../../shared/widgets/wow_toast.dart';

part 'creator_mapping_progress.dart';

String creatorAccountStatus(CreatorAccount account, SourceRegistry registry) {
  final instance = registry.store.instances
      .where((s) => s.id == account.instanceId)
      .firstOrNull;
  if (account.bound &&
      (instance == null ||
          !instance.enabled ||
          !registry.packages.isEnabled(instance.pluginId))) {
    return ht('hSourceDisabledOrRemovedLinksRetained311');
  }
  return {
        'ready': ht('hLinked573'),
        'external': ht('hPublicLinkNotLinked220'),
        'inactive': ht('hMappingLinkDisabled600'),
        'removed_link': ht('hMappingRemovedTheLink602'),
        'stale_link': ht('hMappingLinkChangedOriginalLinkRetained599'),
        'choose_instance': ht('hSelectASourceInstance392'),
        'conflict': ht('hAccountOwnershipConflictResolveIt633'),
        'identity_changed': ht('hProfilePointsToADifferentAccountOriginal669'),
        'auth': ht('hSignInToVerify558'),
        'unverified': ht('hNotVerifiedRetryLinking515'),
      }[account.status] ??
      account.status;
}

class CreatorLibraryScreen extends ConsumerStatefulWidget {
  const CreatorLibraryScreen({super.key});
  @override
  ConsumerState<CreatorLibraryScreen> createState() =>
      _CreatorLibraryScreenState();
}

class _CreatorLibraryScreenState extends ConsumerState<CreatorLibraryScreen> {
  String _query = '';
  Set<String>? _mappingFilter;
  String? _activeGroupId;
  final _scroll = ScrollController();
  final _selectionController = CreatorSelectionController();

  @override
  void dispose() {
    _selectionController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  SelectableCreator _toSelectable(
    LibraryCreator c,
    CreatorLibraryStore library,
  ) {
    final base = ht('hAccounts21', [
      c.accounts.length,
      c.aliases.isEmpty ? '' : ' · ${c.aliases.take(3).join(' / ')}',
    ]);
    final tree = library.groupTree;
    final groupPaths = [
      for (final id in c.groupIds)
        if (tree.names.containsKey(id)) tree.pathOf(id),
    ];
    final subtitle = groupPaths.isEmpty
        ? base
        : '$base · ${groupPaths.take(2).join('、')}${groupPaths.length > 2 ? '…' : ''}';
    return SelectableCreator(
      key: c.id,
      name: c.name,
      subtitle: subtitle,
      payload: c,
    );
  }

  Future<void> _pickOrder(
    SourceRegistry registry,
    CreatorLibraryOrder current,
  ) async {
    final next = await current.pick(context);
    if (!mounted || next == null || next == current) return;
    await creatorUiAction(context, () async {
      await next.save(registry.store.preferences);
      if (!mounted) return;
      HapticFeedback.selectionClick();
      setState(() {});
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  Future<void> _pickRecycleBinRetention(CreatorLibraryStore library) async {
    final picked = await showRecycleBinRetentionPicker(
      context,
      currentDays: library.recycleBinRetentionDays,
    );
    if (picked == null || !mounted) return;
    await creatorUiAction(
      context,
      () => library.setRecycleBinRetentionDays(picked),
    );
  }

  Future<void> _batchStar(
    CreatorLibraryStore library,
    List<SelectableCreator> selected, {
    required bool starred,
  }) async {
    if (selected.isEmpty || _selectionController.running) return;
    _selectionController.setRunning(true);
    try {
      await library.setManyStar(selected.map((c) => c.key), starred);
      if (mounted) {
        _selectionController.clear();
      }
    } catch (e) {
      if (mounted) {
        showWowToast(context, sourceError(e), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) _selectionController.setRunning(false);
    }
  }

  Future<void> _batchGroup(
    CreatorLibraryStore library,
    List<SelectableCreator> selected, {
    required bool add,
  }) async {
    if (selected.isEmpty || _selectionController.running) return;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final groupId = await showGroupPickerDialog(
      context,
      title: isZh
          ? (add ? '加入分组' : '移出分组')
          : (add ? 'Add to group' : 'Remove from group'),
      tree: library.groupTree,
    );
    if (groupId == null || !mounted) return;
    _selectionController.setRunning(true);
    try {
      await library.editManyGroups(
        selected.map((c) => c.key),
        groupId: groupId,
        add: add,
      );
      if (mounted) {
        _selectionController.clear();
      }
    } catch (e) {
      if (mounted) {
        showWowToast(context, sourceError(e), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) {
        _selectionController.setRunning(false);
      }
    }
  }

  Future<void> _trashSelected(
    CreatorLibraryStore library,
    List<SelectableCreator> selected,
  ) async {
    if (selected.isEmpty || _selectionController.running) return;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final ids = selected.map((c) => c.key).toList();
    _selectionController.setRunning(true);
    try {
      await library.moveManyToRecycleBin(ids);
      if (mounted) {
        _selectionController.clear();
        showWowToast(
          context,
          isZh
              ? '已将 ${ids.length} 位创作者移至回收站'
              : 'Moved ${ids.length} creators to Recycle Bin',
          actionLabel: ht('hUndo120'),
          onAction: () => unawaited(
            creatorUiAction(
              context,
              () => library.restoreManyFromRecycleBin(ids),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        showWowToast(context, sourceError(e), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) _selectionController.setRunning(false);
    }
  }

  Future<void> _restoreSelected(
    CreatorLibraryStore library,
    List<SelectableCreator> selected,
  ) async {
    if (selected.isEmpty || _selectionController.running) return;
    _selectionController.setRunning(true);
    try {
      await library.restoreManyFromRecycleBin(selected.map((c) => c.key));
      if (mounted) {
        _selectionController.clear();
      }
    } catch (e) {
      if (mounted) {
        showWowToast(context, sourceError(e), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) _selectionController.setRunning(false);
    }
  }

  Future<void> _permanentlyDeleteSelected(
    CreatorLibraryStore library,
    List<SelectableCreator> selected,
  ) async {
    if (selected.isEmpty || _selectionController.running) return;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final confirm = await showWowConfirmDialog(
      context: context,
      title: isZh
          ? '彻底删除 ${selected.length} 位创作者？'
          : 'Delete ${selected.length} creators permanently?',
      message: isZh
          ? '将从本地作者库永久移除所选创作者记录，不会影响各站点的关注状态。'
          : 'This permanently removes the selected local creator records without changing your follows on any site.',
      confirmLabel: isZh ? '彻底删除' : 'Delete permanently',
      destructive: true,
    );
    if (confirm != true || !mounted) return;
    _selectionController.setRunning(true);
    try {
      for (final item in selected) {
        if (library.find(item.key) != null) {
          await library.remove(item.key);
        }
      }
      if (mounted) {
        _selectionController.clear();
      }
    } catch (e) {
      if (mounted) {
        showWowToast(context, sourceError(e), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) {
        _selectionController.setRunning(false);
      }
    }
  }

  Future<void> _emptyRecycleBin(CreatorLibraryStore library) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final confirm = await showWowConfirmDialog(
      context: context,
      title: isZh ? '清空创作者回收站？' : 'Empty creator Recycle Bin?',
      message: isZh
          ? '回收站中的所有创作者记录将被永久移除，不会影响各站点的关注状态。'
          : 'All creator records in the Recycle Bin will be permanently removed without changing your follows on any site.',
      confirmLabel: isZh ? '清空回收站' : 'Empty bin',
      destructive: true,
    );
    if (confirm != true || !mounted) return;
    await creatorUiAction(context, () async {
      await library.emptyRecycleBin();
      if (mounted) {
        _selectionController.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final active = PrimaryPageScope.isActive(context);
    return ref
        .watch(creatorLibraryProvider)
        .when(
          loading: () => SourceScaffold(
            title: ht('hCreator124'),
            index: 2,
            body: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => SourceScaffold(
            title: ht('hCreator124'),
            index: 2,
            body: SourceFailure(
              e,
              retry: () => ref.invalidate(creatorLibraryProvider),
            ),
          ),
          data: (library) {
            final registry = ref.watch(sourceRegistryProvider).requireValue;
            final service = registry.creatorMapping(library);
            final localScope = SourceLocalScope.maybeOf(context);
            return ListenableBuilder(
              listenable: Listenable.merge([library, _selectionController]),
              builder: (context, _) {
                final isZh = HostStrings.locale.languageCode == 'zh';
                final tree = library.groupTree;
                final effectiveGroupId =
                    _activeGroupId != null &&
                        _activeGroupId!.isNotEmpty &&
                        !isStarredGroupId(_activeGroupId!) &&
                        !tree.names.containsKey(_activeGroupId)
                    ? null
                    : _activeGroupId;
                final isStarredView =
                    effectiveGroupId != null &&
                    isStarredGroupId(effectiveGroupId);
                final inRecycleBinView =
                    effectiveGroupId != null &&
                    effectiveGroupId.isNotEmpty &&
                    !isStarredView &&
                    tree.isInRecycleBinSubtree(effectiveGroupId);
                final allowedGroups =
                    effectiveGroupId != null &&
                        effectiveGroupId.isNotEmpty &&
                        !isStarredView
                    ? tree.subtreeOf(effectiveGroupId)
                    : null;
                final order = CreatorLibraryOrder.read(
                  registry.store.preferences,
                );
                final mapping = localScope == null ? _mappingFilter : null;
                final query = _query.trim().toLowerCase();
                final filtering = mapping != null || query.isNotEmpty;
                final group = library.items
                    .where(
                      (c) =>
                          localScope == null ||
                          c.accounts.any(
                            (a) => a.instanceId == localScope.instanceId,
                          ),
                    )
                    .where((c) {
                      final inTrash = tree.containsRecycleBin(c.groupIds);
                      if (inRecycleBinView) {
                        return c.groupIds.any(allowedGroups!.contains);
                      }
                      if (inTrash) return false;
                      if (effectiveGroupId == null) return true;
                      if (isStarredView) return c.starred;
                      if (effectiveGroupId.isEmpty) {
                        return c.groupIds
                            .where(
                              (id) =>
                                  tree.names.containsKey(id) &&
                                  !tree.isInRecycleBinSubtree(id),
                            )
                            .isEmpty;
                      }
                      return c.groupIds.any(allowedGroups!.contains);
                    })
                    .toList();
                final matches = filtering
                    ? group.where((c) {
                        if (mapping != null && !mapping.contains(c.id)) {
                          return false;
                        }
                        return query.isEmpty ||
                            [
                              c.name,
                              ...c.aliases,
                              ...c.accounts.expand(
                                (a) => [a.name, a.url, a.accountId],
                              ),
                            ].join(' ').toLowerCase().contains(query);
                      }).toList()
                    : group;
                final items = order.arrange(matches);
                final showIndex =
                    order.byName &&
                    items.length >= 20 &&
                    !_selectionController.active;
                final selectable = [
                  for (final c in items) _toSelectable(c, library),
                ];
                final refreshableCreatorIds = [
                  for (final c in library.items)
                    if (!tree.containsRecycleBin(c.groupIds)) c.id,
                ];
                _selectionController.reconcileAvailable({
                  for (final item in selectable) item.key: item,
                });
                return PopScope(
                  canPop:
                      !active ||
                      (!_selectionController.active &&
                          !_selectionController.running),
                  onPopInvokedWithResult: (didPop, _) {
                    if (!didPop &&
                        active &&
                        _selectionController.active &&
                        !_selectionController.running) {
                      _selectionController.clear();
                    }
                  },
                  child: SourceScaffold(
                    title: ht('hCreator124'),
                    titleWidget: localScope == null
                        ? _MappingTitle(
                            service,
                            onFilter: (ids) =>
                                setState(() => _mappingFilter = ids),
                          )
                        : null,
                    index: 2,
                    actions: [
                      if (localScope == null)
                        IconButton(
                          key: const Key('creator_library_refresh_all_button'),
                          tooltip: isZh ? '全部刷新映射' : 'Refresh all mappings',
                          icon: const Icon(Icons.sync_rounded),
                          onPressed: refreshableCreatorIds.isEmpty
                              ? null
                              : () => service.refreshSelected(
                                  refreshableCreatorIds,
                                ),
                        ),
                      IconButton(
                        tooltip: ht('hCreatorLibraryAndMappingSettings701'),
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: () => context.push('/settings/creators'),
                      ),
                    ],
                    floatingActionButton:
                        localScope != null || _selectionController.active
                        ? null
                        : FloatingActionButton(
                            tooltip: ht('hAddCreator487'),
                            onPressed: () => creatorUiAction(context, () async {
                              final id = await createLibraryCreator(
                                context,
                                service,
                              );
                              if (id != null && context.mounted) {
                                await context.push(hostCreatorPath(id));
                              }
                            }),
                            child: const Icon(Icons.person_add_outlined),
                          ),
                    body: CreatorSelectionHost(
                      registry: registry,
                      controller: _selectionController,
                      scopeKey:
                          'creator-library|${localScope?.instanceId ?? 'all'}',
                      scrollController: _scroll,
                      allLoadedCreators: () => selectable,
                      batchActionsBuilder: (ctx, selected) {
                        if (inRecycleBinView) {
                          return [
                            CreatorBatchAction(
                              icon: Icons.restore_from_trash_rounded,
                              label: isZh ? '还原' : 'Restore',
                              busy: _selectionController.running,
                              onPressed: (chosen) =>
                                  _restoreSelected(library, chosen),
                            ),
                            CreatorBatchAction(
                              icon: Icons.delete_forever_outlined,
                              label: isZh ? '彻底删除' : 'Delete permanently',
                              destructive: true,
                              busy: _selectionController.running,
                              onPressed: (chosen) =>
                                  _permanentlyDeleteSelected(library, chosen),
                            ),
                          ];
                        }
                        return [
                          if (localScope == null)
                            CreatorBatchAction(
                              icon: Icons.sync,
                              label: ht('hRefreshMappings463'),
                              busy: _selectionController.running,
                              onPressed: (chosen) {
                                service.refreshSelected(
                                  chosen.map((c) => c.key),
                                );
                                _selectionController.clear();
                              },
                            ),
                          CreatorBatchAction(
                            icon: Icons.notifications_outlined,
                            label: ht('hUpdatesAlerts'),
                            busy: _selectionController.running,
                            onPressed: (chosen) async {
                              await editCreatorAlerts(
                                context,
                                ref,
                                chosen.map((c) => c.key).toSet(),
                                batch: true,
                              );
                              if (mounted) _selectionController.clear();
                            },
                          ),
                          CreatorBatchAction(
                            icon: Icons.star_rounded,
                            label: ht('hStar68'),
                            busy: _selectionController.running,
                            onPressed: (chosen) =>
                                _batchStar(library, chosen, starred: true),
                          ),
                          CreatorBatchAction(
                            icon: Icons.star_outline_rounded,
                            label: ht('hUnstar398'),
                            busy: _selectionController.running,
                            onPressed: (chosen) =>
                                _batchStar(library, chosen, starred: false),
                          ),
                          CreatorBatchAction(
                            icon: Icons.folder_outlined,
                            label: isZh ? '加入分组' : 'Add to group',
                            busy: _selectionController.running,
                            onPressed: (chosen) =>
                                _batchGroup(library, chosen, add: true),
                          ),
                          CreatorBatchAction(
                            icon: Icons.folder_off_outlined,
                            label: isZh ? '移出分组' : 'Remove from group',
                            busy: _selectionController.running,
                            onPressed: (chosen) =>
                                _batchGroup(library, chosen, add: false),
                          ),
                          CreatorBatchAction(
                            icon: Icons.delete_outline_rounded,
                            label: isZh ? '移至回收站' : 'Move to bin',
                            destructive: true,
                            busy: _selectionController.running,
                            onPressed: (chosen) =>
                                _trashSelected(library, chosen),
                          ),
                        ];
                      },
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: WowSearchBar(
                                    hintText: ht(
                                      'hSearchNamesAliasesAndAccounts471',
                                    ),
                                    onChanged: (v) =>
                                        setState(() => _query = v),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                WowPressScale(
                                  child: IconButton(
                                    key: const Key('creator-library-sort'),
                                    tooltip:
                                        '${ht('rSort333')} · ${ht(order.labelKey)}',
                                    icon: const Icon(Icons.sort_rounded),
                                    onPressed: _selectionController.running
                                        ? null
                                        : () => _pickOrder(registry, order),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          GroupBreadcrumbBar(
                            tree: tree,
                            activeGroupId: effectiveGroupId,
                            activeCount: _CreatorGroupCount(
                              key: ValueKey(effectiveGroupId),
                              text: filtering
                                  ? '${items.length} / ${group.length}'
                                  : '${group.length}',
                            ),
                            defaultGroupId: library.defaultGroupId,
                            onSelect: (id) =>
                                setState(() => _activeGroupId = id),
                            onCreateGroup: (parentId) async {
                              final name = await showGroupNameDialog(
                                context,
                                title: parentId == null
                                    ? (isZh ? '新建分组' : 'New group')
                                    : (isZh ? '新建子分组' : 'New subgroup'),
                                parentPath: parentId == null
                                    ? null
                                    : tree.pathOf(parentId),
                              );
                              if (name != null && context.mounted) {
                                await creatorUiAction(context, () async {
                                  await library.createGroup(
                                    name,
                                    parentId: parentId,
                                  );
                                });
                              }
                            },
                            onGroupLongPress: (groupId) =>
                                showGroupChipContextMenu(
                                  context: context,
                                  tree: tree,
                                  groupId: groupId,
                                  defaultGroupId: library.defaultGroupId,
                                  onCreate: (name, parentId) async {
                                    await library.createGroup(
                                      name,
                                      parentId: parentId,
                                    );
                                  },
                                  onRename: library.renameGroup,
                                  onMove: library.moveGroup,
                                  onDelete: library.deleteGroup,
                                  onSetDefaultGroup: library.setDefaultGroup,
                                  retentionDays:
                                      library.recycleBinRetentionDays,
                                  onSetRetentionDays:
                                      library.setRecycleBinRetentionDays,
                                  onEmptyRecycleBin: () =>
                                      _emptyRecycleBin(library),
                                ),
                          ),
                          if (inRecycleBinView)
                            RecycleBinBanner(
                              itemCount: items.length,
                              retentionDays: library.recycleBinRetentionDays,
                              onPickRetention: () =>
                                  _pickRecycleBinRetention(library),
                              onEmpty: () => _emptyRecycleBin(library),
                            ),
                          if (localScope == null && _mappingFilter != null)
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: InputChip(
                                  label: Text(ht('hMappingFilter')),
                                  onDeleted: () =>
                                      setState(() => _mappingFilter = null),
                                ),
                              ),
                            ),
                          Expanded(
                            child: items.isEmpty
                                ? Center(
                                    child: Text(
                                      library.items.isEmpty
                                          ? ht(
                                              'hBuildACrossSiteCreatorLibraryUsing488',
                                            )
                                          : ht('hNoMatchingCreators340'),
                                    ),
                                  )
                                : Stack(
                                    children: [
                                      ListView.builder(
                                        controller: _scroll,
                                        padding: wowScrollPadding(
                                          context,
                                          EdgeInsets.only(
                                            bottom: 88,
                                            right: showIndex ? 24 : 0,
                                          ),
                                        ),
                                        itemCount: items.length,
                                        itemBuilder: (context, index) =>
                                            _CreatorLibraryTile(
                                              key: ValueKey(items[index].id),
                                              registry: registry,
                                              service: service,
                                              creator: items[index],
                                              selectable: selectable[index],
                                            ),
                                      ),
                                      if (showIndex)
                                        WowAlphabetIndexBar(
                                          letterToIndex: buildAlphabetIndexMap(
                                            items,
                                            (c) => c.name,
                                          ),
                                          onSelectIndex: (i) {
                                            if (_scroll.hasClients) {
                                              _scroll.jumpTo(
                                                _scroll
                                                        .position
                                                        .maxScrollExtent *
                                                    i /
                                                    (items.length - 1),
                                              );
                                            }
                                          },
                                        ),
                                    ],
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
  }
}

/// Bring the active count into view when a nested breadcrumb replaces the row.
class _CreatorGroupCount extends StatefulWidget {
  const _CreatorGroupCount({required this.text, super.key});
  final String text;
  @override
  State<_CreatorGroupCount> createState() => _CreatorGroupCountState();
}

class _CreatorGroupCountState extends State<_CreatorGroupCount> {
  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(_CreatorGroupCount oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _reveal();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final scrollable = Scrollable.maybeOf(context, axis: Axis.horizontal);
      final target = context.findRenderObject();
      if (scrollable != null && target != null) {
        // Discard the previous row's offset. End alignment keeps the entire
        // path back to All visible whenever it fits, even after a long row.
        scrollable.position.ensureVisible(target, alignment: 1);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Text(
    widget.text,
    key: const Key('creator-group-count'),
    style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
  );
}

class _CreatorLibraryTile extends StatefulWidget {
  const _CreatorLibraryTile({
    super.key,
    required this.registry,
    required this.service,
    required this.creator,
    required this.selectable,
  });

  final SourceRegistry registry;
  final CreatorLibraryService service;
  final LibraryCreator creator;
  final SelectableCreator selectable;

  @override
  State<_CreatorLibraryTile> createState() => _CreatorLibraryTileState();
}

class _CreatorLibraryTileState extends State<_CreatorLibraryTile> {
  final GlobalKey _avatarKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final selection = CreatorSelectionScope.maybeOf(context);
    final active = selection?.active == true;
    final c = widget.creator;
    final tile = ListTile(
      leading: KeyedSubtree(
        key: _avatarKey,
        child: SelectableCreatorAvatar(
          registry: widget.registry,
          creator: widget.selectable,
          size: 40,
        ),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (c.starred) ...[
            const SizedBox(width: 6),
            Icon(
              Icons.star_rounded,
              size: 16,
              color: WowDesignTokens.of(context).warning,
            ),
          ],
        ],
      ),
      subtitle: ListenableBuilder(
        listenable: widget.service,
        builder: (context, _) {
          final status = widget.service.progressFor(c.id);
          if (status == null ||
              SourceLocalScope.maybeOf(context) != null ||
              !status.phase.running && !status.phase.needsAttention) {
            return Text(widget.selectable.subtitle ?? '');
          }
          return Text(
            _phaseLabel(status),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: status.phase.needsAttention
                  ? Theme.of(context).colorScheme.error
                  : Theme.of(context).colorScheme.primary,
            ),
          );
        },
      ),
      onLongPress: selection == null
          ? null
          : () => selection.startDragSelect(widget.selectable),
      onTap: active
          ? () => selection!.toggle(widget.selectable)
          : () => context.push(hostCreatorPath(c.id)),
      trailing: IconButton(
        tooltip: ht('hManage230', [c.name]),
        icon: const Icon(Icons.more_vert),
        onPressed: active
            ? null
            : () => creatorUiAction(
                context,
                () => manageLibraryCreator(context, widget.service, c),
              ),
      ),
    );
    if (selection == null) return tile;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: CreatorSelectionCardWrapper(
        creator: widget.selectable,
        avatarKey: _avatarKey,
        borderRadius: 12,
        child: tile,
      ),
    );
  }
}

class MixedCreatorScreen extends ConsumerStatefulWidget {
  const MixedCreatorScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<MixedCreatorScreen> createState() => _MixedCreatorScreenState();
}

class _MixedCreatorScreenState extends ConsumerState<MixedCreatorScreen> {
  CreatorLibraryService? _service;
  Object? _error;
  bool get _mappingBusy => _service?.mappingPending(widget.id) ?? false;
  Object? _mappingError;
  final _profiles = <String, Map<String, dynamic>>{},
      _profileKeys = <String, String>{};
  final _profileErrors = <String, Object>{}, _loading = <String>{};
  final _profileCancellations = <String, PluginCancellation>{};
  Future<void> _profileRequests = Future.value();
  final _profileChanges = ValueNotifier<int>(0);
  final _imageErrors =
      <(String, CreatorImageKind), ({String context, Object error})>{};
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final registry = await ref.read(sourceRegistryProvider.future);
      final library = await ref.read(creatorLibraryProvider.future);
      if (!mounted) return;
      _service = registry.creatorMapping(library);
      _service!.addListener(_changed);
      library.addListener(_changed);
      registry.store.addListener(_changed);
      registry.gallery.addListener(_changed);
      _changed();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    final creator = _service?.library.find(widget.id);
    if (creator == null) return;
    final bound = creator.accounts
        .where((a) => a.bound)
        .map((a) => a.id)
        .toSet();
    for (final id
        in _profileKeys.keys.where((id) => !bound.contains(id)).toList()) {
      _profileCancellations.remove(id)?.cancel();
      _profileKeys.remove(id);
      _profiles.remove(id);
      _imageErrors.removeWhere((key, _) => key.$1 == id);
      _profileErrors.remove(id);
      _loading.remove(id);
    }
    for (final account in creator.accounts.where((a) => a.bound)) {
      final registry = _service!.registry;
      final instance = registry.store.instances
          .where((s) => s.id == account.instanceId)
          .firstOrNull;
      final key = jsonEncode([
        account.toJson(),
        registry.browseSessionContext(account.instanceId),
      ]);
      if (_profileKeys[account.id] == key) continue;
      _profileCancellations.remove(account.id)?.cancel();
      _profiles.remove(account.id);
      _imageErrors.removeWhere((key, _) => key.$1 == account.id);
      _profileErrors.remove(account.id);
      _profileKeys[account.id] = key;
      // Invalidation itself notifies this page. A denied profile must stay
      // stopped until explicit retry or a different authenticated session.
      final denied = registry.accountAccessFailure(account.instanceId);
      if (denied != null) {
        _loading.remove(account.id);
        _profileErrors[account.id] = denied;
        continue;
      }
      if (instance == null ||
          !instance.enabled ||
          !registry.packages.isEnabled(instance.pluginId) ||
          ['conflict', 'identity_changed'].contains(account.status)) {
        continue;
      }
      _profileRequests = _profileRequests.then((_) async {
        if (mounted && _profileKeys[account.id] == key) {
          await _profile(account, key);
        }
      });
    }
    _profileChanges.value++;
  }

  Future<void> _profile(CreatorAccount account, String key) async {
    final token = PluginCancellation();
    _profileCancellations[account.id] = token;
    _loading.add(account.id);
    _profileChanges.value++;
    try {
      final value = await _service!.registry.call(
        account.instanceId,
        'creator',
        {'id': account.creatorId},
        cancellation: token,
      );
      if (mounted && _profileKeys[account.id] == key && !token.isCancelled) {
        setState(() => _profiles[account.id] = value);
        _profileChanges.value++;
      }
    } catch (e) {
      if (mounted && _profileKeys[account.id] == key && !token.isCancelled) {
        setState(() => _profileErrors[account.id] = e);
        _profileChanges.value++;
      }
    } finally {
      if (mounted && identical(_profileCancellations[account.id], token)) {
        setState(() => _loading.remove(account.id));
        _profileChanges.value++;
      }
    }
  }

  Future<void> _refreshMapping({
    bool force = false,
    Map<String, dynamic>? selected,
  }) async {
    final service = _service;
    if (service == null) return;
    setState(() => _mappingError = null);
    try {
      await service.refresh(widget.id, force: force, selected: selected);
    } catch (error) {
      if (mounted &&
          !(error is PluginExecutionException && error.code == 'cancelled')) {
        setState(() => _mappingError = error);
      }
    }
  }

  @override
  void dispose() {
    _service?.removeListener(_changed);
    for (final c in _profileCancellations.values) {
      c.cancel();
    }
    _service?.library.removeListener(_changed);
    _service?.registry.store.removeListener(_changed);
    _service?.registry.gallery.removeListener(_changed);
    _profileChanges.dispose();
    super.dispose();
  }

  Future<void> _openSiteAccount() async {
    final service = _service!;
    final choice = await showCreatorAccountPicker(
      context,
      service.library,
      service.registry,
      widget.id,
    );
    if (!mounted ||
        choice?.account == null ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    if (!choice!.isCurrent(service.library, service.registry, widget.id)) {
      throw FormatException(ht('hCreatorLinkChanged'));
    }
    final account = choice.account!;
    await context.push(creatorPath(account.instanceId, account.creatorId));
  }

  String _imageContext(CreatorAccount? account, CreatorImageKind kind) {
    final mediaKind = kind == CreatorImageKind.avatar ? 'avatar' : 'background';
    return jsonEncode([
      _profileKeys[account?.id],
      _profiles[account?.id]?['${mediaKind}Url'],
      _profiles[account?.id]?['${mediaKind}Resource'],
    ]);
  }

  GalleryCreatorImage _accountImage(
    CreatorAccount? account,
    CreatorImageKind kind,
  ) {
    final failure = _imageErrors[(account?.id, kind)];
    return creatorAccountImage(
      account,
      kind,
      _service!.registry,
      profile: _profiles[account?.id],
      error: _profileErrors[account?.id],
      mediaError: failure?.context == _imageContext(account, kind)
          ? failure?.error
          : null,
      requestContext: _imageContext(account, kind),
    );
  }

  void _imageResult(
    CreatorAccount? account,
    CreatorImageKind kind,
    String requestContext,
    Object? error,
  ) {
    if (!mounted ||
        account == null ||
        requestContext != _imageContext(account, kind) ||
        _service!.library.find(widget.id)?.imageAccount(kind)?.id !=
            account.id) {
      return;
    }
    final key = (account.id, kind);
    if (error == null
        ? !_imageErrors.containsKey(key)
        : _imageErrors[key]?.context == requestContext) {
      return;
    }
    setState(() {
      if (error == null) {
        _imageErrors.remove(key);
      } else {
        _imageErrors[key] = (context: requestContext, error: error);
      }
    });
    _profileChanges.value++;
  }

  Future<void> _chooseImage(CreatorImageKind kind) async {
    final service = _service!;
    final choice = await showCreatorAccountPicker(
      context,
      service.library,
      service.registry,
      widget.id,
      imageKind: kind,
      profileChanges: _profileChanges,
      imageStatus: (account) =>
          _accountImage(account, kind).status ?? ht('hCreatorImageAvailable'),
    );
    if (!mounted ||
        choice == null ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    await service.library.setImageAccount(
      widget.id,
      kind,
      choice.account?.id,
      expectedAccount: choice.account,
      isCurrent: () =>
          mounted &&
          ModalRoute.of(context)?.isCurrent != false &&
          choice.isCurrent(service.library, service.registry, widget.id),
    );
  }

  Widget _nested(String key, Widget content) => Builder(
    builder: (context) => CustomScrollView(
      key: PageStorageKey(key),
      slivers: [
        SliverOverlapInjector(
          handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
        ),
        SliverToBoxAdapter(child: content),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final service = _service;
    if (service == null) {
      return SourceScaffold(
        title: ht('hCreator124'),
        showNavigation: false,
        body: _error == null
            ? const Center(child: CircularProgressIndicator())
            : SourceFailure(_error!),
      );
    }
    final c = service.library.find(widget.id);
    if (c == null) {
      return SourceScaffold(
        title: ht('hCreatorRemoved706'),
        showNavigation: false,
        body: Center(
          child: FilledButton(
            onPressed: () => context.go('/creator-library'),
            child: Text(ht('hReturnToCreatorLibrary198')),
          ),
        ),
      );
    }
    final primary = c.primaryDisplayAccount;
    final avatarAccount = c.imageAccount(CreatorImageKind.avatar);
    final headerAccount = c.imageAccount(CreatorImageKind.header);
    final avatarContext = _imageContext(avatarAccount, CreatorImageKind.avatar);
    final headerContext = _imageContext(headerAccount, CreatorImageKind.header);
    final switchWidth = MixedCreatorSwitchButton.widthFor(context);
    return SourceScaffold(
      title: c.name,
      immersive: true,
      immersiveHeaderInFlow: true,
      immersiveTrailing: SizedBox(
        width: switchWidth,
        height: kMinInteractiveDimension,
        child: MixedCreatorSwitchButton(
          onPressed: () => creatorUiAction(context, _openSiteAccount),
        ),
      ),
      resolveDescription: false,
      body: Stack(
        children: [
          GalleryCreatorPages(
            primary?.ref ?? CreatorRef('', c.id),
            collapsedLeadingInset: 0,
            pages: [
              {'id': 'works', 'label': ht('hWork686')},
              {'id': 'sites', 'label': ht('hSite624')},
            ],
            pageBodies: [
              MixedCreatorBrowser(
                service.registry,
                service.library,
                creatorId: c.id,
                nested: true,
              ),
              _nested('sites/${c.id}', _sites(c)),
            ],
            header: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GalleryCreatorHeader(
                    service.registry,
                    primary?.ref ?? CreatorRef('', c.id),
                    {'name': c.name},
                    avatarImage: _accountImage(
                      avatarAccount,
                      CreatorImageKind.avatar,
                    ),
                    headerImage: _accountImage(
                      headerAccount,
                      CreatorImageKind.header,
                    ),
                    onAvatarImageResult: (error) => _imageResult(
                      avatarAccount,
                      CreatorImageKind.avatar,
                      avatarContext,
                      error,
                    ),
                    onHeaderImageResult: (error) => _imageResult(
                      headerAccount,
                      CreatorImageKind.header,
                      headerContext,
                      error,
                    ),
                    preserveImageSpace: true,
                    onAvatarLongPress: () => creatorUiAction(
                      context,
                      () => _chooseImage(CreatorImageKind.avatar),
                    ),
                    onHeaderLongPress: () => creatorUiAction(
                      context,
                      () => _chooseImage(CreatorImageKind.header),
                    ),
                  ),
                  Builder(
                    builder: (context) {
                      final isZh = HostStrings.locale.languageCode == 'zh';
                      final tokens = WowDesignTokens.of(context);
                      final library = service.library;
                      final inTrash = library.isInRecycleBin(c);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  c.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.headlineSmall,
                                ),
                              ),
                              if (!inTrash) CreatorBell(c.id),
                              IconButton(
                                key: const Key('creator_detail_star_button'),
                                tooltip: c.starred
                                    ? (isZh ? '取消星标' : 'Remove star')
                                    : (isZh ? '星标创作者' : 'Star creator'),
                                icon: Icon(
                                  c.starred
                                      ? Icons.star_rounded
                                      : Icons.star_outline_rounded,
                                  color: c.starred ? tokens.warning : null,
                                ),
                                onPressed: () => creatorUiAction(
                                  context,
                                  () => library.toggleStar(c.id),
                                ),
                              ),
                              IconButton(
                                key: const Key('creator_detail_delete_button'),
                                tooltip: inTrash
                                    ? (isZh ? '彻底删除' : 'Delete permanently')
                                    : (isZh ? '移至回收站' : 'Move to Recycle Bin'),
                                icon: Icon(
                                  inTrash
                                      ? Icons.delete_forever_outlined
                                      : Icons.delete_outline_rounded,
                                  color: tokens.danger,
                                ),
                                onPressed: () => creatorUiAction(context, () async {
                                  if (inTrash) {
                                    final confirm = await showWowConfirmDialog(
                                      context: context,
                                      title: isZh
                                          ? '彻底删除「${c.name}」？'
                                          : 'Delete "${c.name}" permanently?',
                                      message: isZh
                                          ? '将从本地作者库永久移除此创作者记录，不会影响各站点的关注状态。'
                                          : 'This permanently removes the local creator record without changing your follows on any site.',
                                      confirmLabel: isZh
                                          ? '彻底删除'
                                          : 'Delete permanently',
                                      destructive: true,
                                    );
                                    if (confirm == true) {
                                      await library.remove(c.id);
                                      if (context.mounted &&
                                          Navigator.of(context).canPop()) {
                                        Navigator.of(context).pop();
                                      }
                                    }
                                    return;
                                  }
                                  await library.moveToRecycleBin(c.id);
                                  if (context.mounted) {
                                    showWowToast(
                                      context,
                                      isZh
                                          ? '已将「${c.name}」移至回收站'
                                          : 'Moved "${c.name}" to Recycle Bin',
                                      actionLabel: ht('hUndo120'),
                                      onAction: () => unawaited(
                                        creatorUiAction(
                                          context,
                                          () => library.restoreFromRecycleBin(
                                            c.id,
                                          ),
                                        ),
                                      ),
                                    );
                                    if (Navigator.of(context).canPop()) {
                                      Navigator.of(context).pop();
                                    }
                                  }
                                }),
                              ),
                              IconButton(
                                tooltip: ht('hManageCreator235'),
                                icon: const Icon(Icons.more_vert),
                                onPressed: () => creatorUiAction(
                                  context,
                                  () =>
                                      manageLibraryCreator(context, service, c),
                                ),
                              ),
                            ],
                          ),
                          if (inTrash)
                            Padding(
                              padding: const EdgeInsets.only(top: 8, bottom: 4),
                              child: Material(
                                color: tokens.danger.withValues(alpha: 0.10),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    WowDesignTokens.controlRadius,
                                  ),
                                  side: BorderSide(
                                    color: tokens.danger.withValues(
                                      alpha: 0.36,
                                    ),
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.delete_outline_rounded,
                                        color: tokens.danger,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          isZh
                                              ? '此创作者位于回收站'
                                              : 'This creator is in the Recycle Bin',
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelMedium
                                              ?.copyWith(color: tokens.danger),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () => creatorUiAction(
                                          context,
                                          () => library.restoreFromRecycleBin(
                                            c.id,
                                          ),
                                        ),
                                        child: Text(isZh ? '还原' : 'Restore'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  Text(
                    ht('hLinkedAccountsFollowSeparatelyOnEachSite15', [
                      c.accounts.where((a) => a.bound).length,
                    ]),
                  ),
                  if (_service?.progressFor(widget.id) case final status?
                      when status.phase.running)
                    Text(_phaseLabel(status)),
                  if (c.warning != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(c.warning!),
                    ),
                ],
              ),
            ),
            profile: _profilesView(c),
          ),
        ],
      ),
    );
  }

  Widget _sites(LibraryCreator c) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final text = theme.textTheme;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final unavailableCount = c.accounts
        .where(
          (a) =>
              creatorAccountUnavailableReason(a, _service!.registry) != null ||
              _profileErrors[a.id] != null,
        )
        .length;

    Widget pill({
      required String label,
      required Color background,
      required Color foreground,
      IconData? icon,
    }) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: foreground),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.labelSmall?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_mappingError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: WowDesignTokens.space12),
              child: SourceFailure(
                _mappingError!,
                retry: () => _refreshMapping(force: true),
              ),
            ),
          Container(
            key: const ValueKey('creator-sites-summary-card'),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.hub_outlined,
                                size: 18,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  isZh ? '站点映射' : 'Site mappings',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          pill(
                            label: isZh
                                ? '已绑定 ${c.accounts.length}'
                                : '${c.accounts.length} linked',
                            background: scheme.primaryContainer,
                            foreground: scheme.onPrimaryContainer,
                          ),
                          if (c.mappings.isNotEmpty)
                            pill(
                              label: isZh
                                  ? '映射记录 ${c.mappings.length}'
                                  : '${c.mappings.length} records',
                              background: scheme.surfaceContainerHigh,
                              foreground: scheme.onSurfaceVariant,
                            ),
                          if (unavailableCount > 0 || c.mappingAttemptFailed)
                            pill(
                              icon: Icons.warning_amber_rounded,
                              label: isZh
                                  ? (unavailableCount > 0
                                        ? '$unavailableCount 项需关注'
                                        : '映射待处理')
                                  : (unavailableCount > 0
                                        ? '$unavailableCount attention'
                                        : 'Needs attention'),
                              background: tokens.warning.withValues(
                                alpha: 0.14,
                              ),
                              foreground: tokens.warning,
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: WowDesignTokens.space8,
                        runSpacing: WowDesignTokens.space8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 44),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.add_link_rounded, size: 19),
                            label: Text(ht('hAddAccount486')),
                            onPressed: () => creatorUiAction(
                              context,
                              () =>
                                  editCreatorAccount(context, _service!, c.id),
                            ),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 44),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.sync_rounded, size: 18),
                            label: Text(ht('hRefreshMappings463')),
                            onPressed: _mappingBusy
                                ? null
                                : () => _refreshMapping(force: true),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_mappingBusy)
                  const ClipRRect(
                    borderRadius: BorderRadius.vertical(
                      bottom: Radius.circular(WowDesignTokens.cardRadius),
                    ),
                    child: LinearProgressIndicator(minHeight: 3),
                  ),
              ],
            ),
          ),
          for (final a in c.accounts) ...[
            Builder(
              builder: (context) {
                final isPrimary = c.primaryAccount == a.id;
                final unavailableReason = creatorAccountUnavailableReason(
                  a,
                  _service!.registry,
                );
                final hasError = _profileErrors[a.id] != null;
                final instanceName = a.bound
                    ? (_service!.registry.store.instances
                              .where((s) => s.id == a.instanceId)
                              .firstOrNull
                              ?.name ??
                          a.instanceId)
                    : null;
                final statusColor = hasError
                    ? tokens.danger
                    : unavailableReason != null
                    ? tokens.warning
                    : scheme.primary;
                final statusText =
                    '${creatorAccountStatus(a, _service!.registry)}${a.shared ? ht('rExtraSharedAccount1') : ''}';
                return Card(
                  key: ValueKey('site-account:${a.id}'),
                  margin: const EdgeInsets.only(top: WowDesignTokens.space12),
                  elevation: 0,
                  color: tokens.surface,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(
                      color: isPrimary
                          ? scheme.primary.withValues(alpha: 0.55)
                          : tokens.border,
                      width: isPrimary ? 1.4 : 1,
                    ),
                    borderRadius: BorderRadius.circular(
                      WowDesignTokens.cardRadius,
                    ),
                  ),
                  child: Semantics(
                    hint: ht('hHoldToEditSiteLink'),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(
                        WowDesignTokens.cardRadius,
                      ),
                      onTap: unavailableReason == null
                          ? () {
                              final current = _service!.library
                                  .find(c.id)
                                  ?.accounts
                                  .where((account) => account.id == a.id)
                                  .firstOrNull;
                              if (current != null &&
                                  creatorAccountUnavailableReason(
                                        current,
                                        _service!.registry,
                                      ) ==
                                      null) {
                                context.push(
                                  creatorPath(
                                    current.instanceId,
                                    current.creatorId,
                                  ),
                                );
                              }
                            }
                          : null,
                      onLongPress: () => creatorUiAction(
                        context,
                        () => editCreatorAccount(
                          context,
                          _service!,
                          c.id,
                          account: a,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 38,
                                  height: 38,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(
                                      color: scheme.outlineVariant.withValues(
                                        alpha: 0.5,
                                      ),
                                    ),
                                  ),
                                  child: a.bound
                                      ? SourceIdentityIcon(
                                          a.instanceId,
                                          size: 24,
                                        )
                                      : Icon(
                                          Icons.link_rounded,
                                          size: 20,
                                          color: tokens.muted,
                                        ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        a.name,
                                        style: text.titleMedium?.copyWith(
                                          fontWeight: FontWeight.w600,
                                        ),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          if (instanceName != null)
                                            pill(
                                              label: ht('hInstance439', [
                                                instanceName,
                                              ]),
                                              background:
                                                  scheme.surfaceContainerHigh,
                                              foreground:
                                                  scheme.onSurfaceVariant,
                                            ),
                                          if (a.creatorId.isNotEmpty)
                                            a.bound && a.instanceId.isNotEmpty
                                                ? SourceIdentityTag(
                                                    a.instanceId,
                                                    'ID ${a.creatorId}',
                                                  )
                                                : pill(
                                                    label: 'ID ${a.creatorId}',
                                                    background: scheme
                                                        .surfaceContainerLow,
                                                    foreground:
                                                        scheme.onSurfaceVariant,
                                                  ),
                                          if (isPrimary)
                                            pill(
                                              icon: Icons.star_rounded,
                                              label: isZh ? '主展示' : 'Primary',
                                              background:
                                                  scheme.primaryContainer,
                                              foreground:
                                                  scheme.onPrimaryContainer,
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: ht('hSetAsPrimaryDisplayAccount432'),
                                  isSelected: isPrimary,
                                  color: isPrimary
                                      ? tokens.accent
                                      : tokens.muted,
                                  icon: Icon(
                                    isPrimary
                                        ? Icons.star_rounded
                                        : Icons.star_outline_rounded,
                                  ),
                                  onPressed: () => creatorUiAction(
                                    context,
                                    () => _service!.library.update(c.id, {
                                      'primaryAccount': a.id,
                                    }),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: statusColor,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  Flexible(
                                    child: Text(
                                      statusText,
                                      style: text.labelMedium?.copyWith(
                                        color: statusColor,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (a.url.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.only(
                                  left: 10,
                                  right: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: scheme.outlineVariant.withValues(
                                      alpha: 0.55,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.link_rounded,
                                      size: 16,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Semantics(
                                        link: true,
                                        child: TextButton(
                                          style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 6,
                                            ),
                                            minimumSize: const Size(48, 44),
                                            alignment: Alignment.centerLeft,
                                            textStyle: text.bodySmall?.copyWith(
                                              decoration:
                                                  TextDecoration.underline,
                                            ),
                                          ),
                                          onPressed: () async {
                                            var opened = false;
                                            try {
                                              final url = galleryLink(a.url);
                                              if (url != null) {
                                                opened = await launchUrl(
                                                  url,
                                                  mode: LaunchMode
                                                      .externalApplication,
                                                );
                                              }
                                            } catch (_) {
                                              // The same visible error covers rejected or unavailable links.
                                            }
                                            if (!opened && context.mounted) {
                                              showWowToast(
                                                context,
                                                ht('hCouldNotOpenThisLink519'),
                                                tone: WowToastTone.error,
                                              );
                                            }
                                          },
                                          child: Text(
                                            a.url,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                    ),
                                    WowCopyActionButton(
                                      tooltip: isZh ? '复制链接' : 'Copy link',
                                      icon: Icons.copy_rounded,
                                      onPressed: () {
                                        Clipboard.setData(
                                          ClipboardData(text: a.url),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (_loading.contains(a.id)) ...[
                              const SizedBox(height: 8),
                              const LinearProgressIndicator(minHeight: 2),
                            ],
                            if (_profileErrors[a.id] != null) ...[
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.danger.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  sourceError(_profileErrors[a.id]!),
                                  style: text.bodySmall?.copyWith(
                                    color: tokens.danger,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            Divider(
                              height: 1,
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.5,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (a.bound && _profiles[a.id] != null)
                                  AuthorLibraryButton(
                                    _service!.registry,
                                    a.ref,
                                    _profiles[a.id]!,
                                    compact: true,
                                  ),
                                if (_profiles[a.id] != null &&
                                    _service!.registry
                                            .cachedDescription(a.instanceId)
                                            ?.canFollowCreator(
                                              _profiles[a.id]!,
                                            ) ==
                                        true)
                                  GalleryFollowButton(
                                    _service!.registry,
                                    a.instanceId,
                                    _profiles[a.id]!,
                                    settings: galleryLongPressAction(
                                      _service!.registry.cachedDescription(
                                        a.instanceId,
                                      ),
                                      'follow',
                                    ),
                                  ),
                                IconButton(
                                  tooltip: ht('hEditSiteLink65'),
                                  icon: const Icon(Icons.edit_outlined),
                                  onPressed: () => creatorUiAction(
                                    context,
                                    () => editCreatorAccount(
                                      context,
                                      _service!,
                                      c.id,
                                      account: a,
                                    ),
                                  ),
                                ),
                                HostActionTheme(
                                  instanceId: a.bound ? a.instanceId : null,
                                  mark: true,
                                  child: IconButton(
                                    tooltip: ht('hDeleteSiteLink', [a.name]),
                                    onPressed: () => creatorUiAction(
                                      context,
                                      () => _service!.library.removeAccount(
                                        c.id,
                                        a.id,
                                      ),
                                    ),
                                    icon: const Icon(Icons.delete_outline),
                                  ),
                                ),
                                if (_profileErrors[a.id] != null)
                                  OutlinedButton.icon(
                                    icon: const Icon(
                                      Icons.refresh_rounded,
                                      size: 16,
                                    ),
                                    onPressed: () =>
                                        _profile(a, _profileKeys[a.id]!),
                                    label: Text(ht('hRetryProfile664')),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
          if (c.rejected.isNotEmpty || c.rejectedIdentities.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: WowDesignTokens.space12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.restore_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ht('hRestoreRejectedMappings249'),
                          style: text.titleSmall,
                        ),
                        Text(
                          ht('hLinksStableAccounts26', [
                            c.rejected.length,
                            c.rejectedIdentities.length,
                          ]),
                          style: text.bodySmall?.copyWith(color: tokens.muted),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => creatorUiAction(context, () async {
                      await _service!.library.update(c.id, {
                        'rejected': [],
                        'rejectedIdentities': [],
                      });
                      await _refreshMapping(force: true);
                    }),
                    child: Text(ht('hRestore246')),
                  ),
                ],
              ),
            ),
          if (c.mappingAttemptFailed || c.accounts.isEmpty)
            Container(
              margin: const EdgeInsets.only(top: WowDesignTokens.space12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: c.mappingAttemptFailed
                    ? tokens.warning.withValues(alpha: 0.08)
                    : scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
                border: Border.all(
                  color: c.mappingAttemptFailed
                      ? tokens.warning.withValues(alpha: 0.35)
                      : tokens.border,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    c.mappingAttemptFailed
                        ? Icons.warning_amber_rounded
                        : Icons.info_outline_rounded,
                    size: 18,
                    color: c.mappingAttemptFailed
                        ? tokens.warning
                        : tokens.muted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      ht(
                        c.mappingAttemptFailed
                            ? 'hCreatorAdmissionMappingFailed'
                            : 'hCreatorAdmissionMappingHint',
                      ),
                      style: text.bodySmall?.copyWith(
                        color: c.mappingAttemptFailed
                            ? tokens.warning
                            : tokens.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _profilesView(LibraryCreator c) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final library = _service?.library;
    final tree = library?.groupTree;
    final groupPaths = [
      if (tree != null)
        for (final gid in c.groupIds)
          if (tree.names.containsKey(gid)) tree.pathOf(gid),
    ];
    final boundAccounts = c.accounts.where((a) => a.bound).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (c.aliases.isNotEmpty || groupPaths.isNotEmpty) ...[
            Material(
              color: tokens.surface,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: tokens.border),
                borderRadius: BorderRadius.circular(
                  WowDesignTokens.controlRadius,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (c.aliases.isNotEmpty) ...[
                      Row(
                        children: [
                          Icon(
                            Icons.alternate_email_rounded,
                            size: 16,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            ht('hAlias70'),
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final alias in c.aliases)
                            ActionChip(
                              visualDensity: VisualDensity.compact,
                              label: Text(alias),
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: alias));
                                showWowToast(
                                  context,
                                  isZh ? '已复制：$alias' : 'Copied: $alias',
                                );
                              },
                            ),
                        ],
                      ),
                    ],
                    if (c.aliases.isNotEmpty && groupPaths.isNotEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Divider(height: 1),
                      ),
                    if (groupPaths.isNotEmpty) ...[
                      Row(
                        children: [
                          Icon(
                            Icons.folder_outlined,
                            size: 16,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            isZh ? '作者分组' : 'Groups',
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final path in groupPaths)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.secondaryContainer
                                    .withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(
                                  WowDesignTokens.pillRadius,
                                ),
                              ),
                              child: Text(
                                path,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: theme.colorScheme.onSecondaryContainer,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          for (final a in boundAccounts)
            if (_profiles.containsKey(a.id) ||
                _loading.contains(a.id) ||
                _profileErrors.containsKey(a.id)) ...[
              _buildAccountProfileCard(a),
              const SizedBox(height: 12),
            ],
          if (_profiles.isEmpty && _loading.isEmpty && _profileErrors.isEmpty)
            Material(
              color: tokens.surface,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: tokens.border),
                borderRadius: BorderRadius.circular(
                  WowDesignTokens.controlRadius,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 24,
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.badge_outlined,
                      size: 32,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      ht('hLinkAnAccessibleSiteAccountToShow42'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (c.manualEdits.isNotEmpty) ...[
            const SizedBox(height: 4),
            Material(
              color: tokens.surface,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: tokens.border),
                borderRadius: BorderRadius.circular(
                  WowDesignTokens.controlRadius,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Theme(
                data: theme.copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  key: PageStorageKey('creator-edit-history/${c.id}'),
                  leading: Icon(
                    Icons.history_outlined,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Text(
                    ht('hLocalEditHistory61'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  children: [
                    for (final edit in c.manualEdits)
                      ListTile(
                        dense: true,
                        title: Text(
                          (edit['fields'] as List)
                              .map(
                                (key) =>
                                    {
                                      'name': ht('hName347'),
                                      'aliases': ht('hAlias70'),
                                      'accounts': ht('hAccountLinks632'),
                                      'primaryAccount': ht(
                                        'hPrimaryDisplayAccount670',
                                      ),
                                      'avatarAccountId': ht(
                                        'hCreatorSelectAvatarSource',
                                      ),
                                      'headerAccountId': ht(
                                        'hCreatorSelectHeaderSource',
                                      ),
                                      'rejected': ht('hRejectLink290'),
                                      'rejectedIdentities': ht(
                                        'hRejectAccount291',
                                      ),
                                    }[key] ??
                                    key,
                              )
                              .join('、'),
                        ),
                        subtitle: Text(HostStrings.dateValue(edit['at'])),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAccountProfileCard(CreatorAccount a) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final profile = _profiles[a.id];
    final error = _profileErrors[a.id];
    final loading = _loading.contains(a.id);
    final sourceName = _service?.registry.store.metadata(a.instanceId)?.name;
    final stats = profile == null || _service == null
        ? const <Map<String, dynamic>>[]
        : creatorStatistics(
            _service!.registry.presentUi(a.instanceId, profile),
          );
    final description = '${profile?['description'] ?? ''}'.trim();
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: tokens.border),
        borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SourceIdentityIcon(a.instanceId),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SourceBrandHeading(a.instanceId, a.name),
                      if (sourceName != null && sourceName.isNotEmpty)
                        Text(
                          sourceName,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (a.url.isNotEmpty)
                  IconButton(
                    tooltip: ht('hOpenOriginalWebpage144'),
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    onPressed: () => launchUrl(
                      Uri.parse(a.url),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
              ],
            ),
            if (loading && profile == null) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (error != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      sourceError(error),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      final key = _profileKeys[a.id];
                      if (key != null) unawaited(_profile(a, key));
                    },
                    child: Text(ht('hRetry659')),
                  ),
                ],
              ),
            ],
            if (stats.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final v in stats)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            profile!.containsKey('statistics')
                                ? '${v['label']}'
                                : hostLabel('${v['label']}'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            HostStrings.value(v['value']),
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            if (profile != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: description.isEmpty
                    ? Text(
                        ht('rExtraNoDescriptionYet30'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      )
                    : GalleryRichText(
                        description,
                        baseUrl: a.url.isEmpty ? null : a.url,
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class CreatorLibrarySettings extends ConsumerWidget {
  const CreatorLibrarySettings({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final metadataOnly = SettingsLocation.isSearch(context);
    return ref
        .watch(creatorLibraryProvider)
        .when(
          loading: () => const LinearProgressIndicator(),
          error: (error, _) => SourceFailure(error),
          data: (library) {
            final registry = ref.watch(sourceRegistryProvider).requireValue;
            Widget options(
              BuildContext context,
            ) => FutureBuilder<List<(SourceInstance, SourceDescription)>>(
              future: metadataOnly
                  ? Future.value([
                      for (final source in registry.store.metadataInstances)
                        if (source.enabled &&
                            registry.store.metadata(source.id)?.role ==
                                SourcePluginRole.content &&
                            registry.packages.pluginIds.contains(
                              source.pluginId,
                            ) &&
                            registry.packages.isEnabled(source.pluginId))
                          if (registry.cachedDescription(source.id)
                              case final description?)
                            (
                              SourceInstance(
                                id: source.id,
                                pluginId: source.pluginId,
                                name: source.name,
                              ),
                              description,
                            ),
                    ])
                  : registry.creatorMapping(library).sources(),
              builder: (context, snapshot) {
                if (snapshot.hasError) return SourceFailure(snapshot.error!);
                if (!snapshot.hasData) return const LinearProgressIndicator();
                final sources = snapshot.data!
                    .where(
                      (source) =>
                          source.$2.creatorIntegration.discoveryOperation !=
                          null,
                    )
                    .toList();
                return ListenableBuilder(
                  listenable: library,
                  builder: (context, _) {
                    final current =
                        '${library.settings['mappingProvider'] ?? ''}';
                    return Column(
                      children: [
                        const AlertSettingsLink(),
                        SettingAnchor(
                          'app.mapNewCreators',
                          child: SwitchListTile(
                            title: Text(ht('hCreatorAdmissionMapping')),
                            subtitle: Text(ht('hCreatorAdmissionMappingHint')),
                            value: library.mapNewCreators,
                            onChanged: (value) => creatorUiAction(
                              context,
                              () => library.setSetting('mapNewCreators', value),
                            ),
                          ),
                        ),
                        SettingAnchor(
                          'app.mappingProvider',
                          child: ListTile(
                            title: Text(
                              hostSettingTitle('app.mappingProvider'),
                            ),
                            subtitle: Text(
                              ht('hUseEnabledSourcesOnlyNoInstancesAre656'),
                            ),
                          ),
                        ),
                        if (metadataOnly &&
                            current.isNotEmpty &&
                            !sources.any((source) => source.$1.id == current))
                          ListTile(
                            enabled: false,
                            selected: true,
                            leading: const Icon(Icons.radio_button_checked),
                            title: Text(
                              registry.store.metadata(current)?.name ?? current,
                            ),
                            subtitle: Text(ht('hMixedPendingConfirmation')),
                          ),
                        RadioGroup<String>(
                          groupValue: current,
                          onChanged: (id) {
                            if (metadataOnly && id != null && id.isNotEmpty) {
                              final source = registry.store.metadata(id);
                              if (source == null ||
                                  !source.enabled ||
                                  !registry.packages.isEnabled(
                                    source.pluginId,
                                  ) ||
                                  registry
                                          .cachedDescription(id)
                                          ?.creatorIntegration
                                          .discoveryOperation ==
                                      null) {
                                showWowToast(
                                  context,
                                  ht('hOpsUnavailable'),
                                  tone: WowToastTone.error,
                                );
                                return;
                              }
                            }
                            creatorUiAction(
                              context,
                              () => library.setSetting(
                                'mappingProvider',
                                id == '' ? null : id,
                              ),
                            );
                          },
                          child: Column(
                            children: [
                              RadioListTile<String>(
                                value: '',
                                title: Text(
                                  ht('hFirstEnabledMappingSource458'),
                                ),
                              ),
                              for (final source in sources)
                                RadioListTile<String>(
                                  value: source.$1.id,
                                  title: Text(source.$1.name),
                                ),
                            ],
                          ),
                        ),
                        ListTile(
                          title: Text(ht('hOpenCreatorLibrary145')),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => context.push('/creator-library'),
                        ),
                        ListTile(
                          title: Text(ht('hDataIsStoredOnThisDevice461')),
                          subtitle: Text(
                            ht('hLocalLinksDoNotChangeSiteFollows59'),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            );
            return metadataOnly
                ? SettingsMetadataBuilder(registry: registry, builder: options)
                : options(context);
          },
        );
  }
}
