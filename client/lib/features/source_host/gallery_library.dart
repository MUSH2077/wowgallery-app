import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../library/library_providers.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/work_cover.dart';
import '../../shared/widgets/gallery_density.dart';
import '../../shared/widgets/gallery_options_sheet.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_toast.dart';
import 'gallery_browse_display.dart';
import 'gallery_controls.dart';
import 'gallery_declarative_layouts.dart';
import 'gallery_grid.dart';
import 'gallery_pinch_config.dart';
import 'source_local_scope.dart';
import 'source_widgets.dart';
import 'work_selection_overlay.dart';

enum GalleryLibrarySection { history, blocking, tags }

class GalleryLibrary extends StatefulWidget {
  const GalleryLibrary(
    this.registry,
    this.instanceId, {
    this.section = GalleryLibrarySection.history,
    super.key,
  });
  final SourceRegistry registry;
  final String instanceId;
  final GalleryLibrarySection section;
  @override
  State<GalleryLibrary> createState() => _GalleryLibraryState();
}

class _GalleryLibraryState extends State<GalleryLibrary> {
  String _query = '', _tagQuery = '';
  final _searchController = TextEditingController();
  final _historyScroll = ScrollController();
  final _historySelection = WorkSelectionController();
  int _timelineColumns = 4;
  String? _warmedContext;

  // Bounded session-scoped thumbnail recovery for browsing history records
  // (which deliberately avoid storing expiring signed URLs).
  String? _recoveryContext;
  final Map<String, SourceWork> _recoveredWorks = {};
  final Map<String, Future<SourceWork?>> _recovering = {};
  final Set<String> _recoveryFailed = {};

  void _syncRecoveryContext() {
    final nextContext = widget.registry.browseSessionContext(widget.instanceId);
    if (_recoveryContext == nextContext) return;
    _recoveryContext = nextContext;
    _recoveredWorks.clear();
    _recovering.clear();
    _recoveryFailed.clear();
    if (_warmedContext != nextContext &&
        widget.section == GalleryLibrarySection.history &&
        widget.registry.cachedDescription(widget.instanceId) == null) {
      _warmedContext = nextContext;
      final source = widget.registry.store.findOrNull(widget.instanceId);
      if (source != null) {
        unawaited(
          widget.registry
              .describe(source)
              .then((_) {
                if (mounted &&
                    _warmedContext ==
                        widget.registry.browseSessionContext(
                          widget.instanceId,
                        )) {
                  setState(() {});
                }
              })
              .catchError((_) {}),
        );
      }
    }
  }

  Future<SourceWork?> _recoverHistoryWork(WorkRef ref) {
    _syncRecoveryContext();
    final existing = _recoveredWorks[ref.id];
    if (existing != null) return Future.value(existing);
    final pending = _recovering[ref.id];
    if (pending != null) return pending;
    if (_recoveryFailed.contains(ref.id)) return Future.value(null);
    final session = _recoveryContext;
    final future = () async {
      try {
        final full = await widget.registry.getWork(ref);
        if (!mounted ||
            session !=
                widget.registry.browseSessionContext(widget.instanceId)) {
          return null;
        }
        if (full.id != ref.id) {
          _recoveryFailed.add(ref.id);
          return null;
        }
        if (_recoveredWorks.length >= 256) {
          _recoveredWorks.remove(_recoveredWorks.keys.first);
        }
        _recoveredWorks[ref.id] = full;
        if (mounted) setState(() {});
        return full;
      } catch (_) {
        if (mounted &&
            session ==
                widget.registry.browseSessionContext(widget.instanceId)) {
          _recoveryFailed.add(ref.id);
        }
        return null;
      } finally {
        _recovering.remove(ref.id);
      }
    }();
    _recovering[ref.id] = future;
    return future;
  }

  Future<Map<String, dynamic>?> _lookupHistoryThumbnail(
    AssetRef assetRef,
    CancelToken cancellation,
  ) async {
    if (cancellation.isCancelled) return null;
    final recovered = await _recoverHistoryWork(assetRef.work);
    if (cancellation.isCancelled || recovered == null) return null;
    final asset =
        recovered.assets
            .where((a) => '${a['id'] ?? ''}' == assetRef.id)
            .firstOrNull ??
        recovered.displayCover;
    return asset == null ? null : sourceThumbnailHint(asset);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _historyScroll.dispose();
    _historySelection.dispose();
    super.dispose();
  }

  static Map<String, String> get _labels => {
    'work': ht('hWorkId688'),
    'creator': ht('hCreatorId696'),
    'tag': ht('hExactTag287'),
    'tagPattern': ht('hTagExpression66'),
    'comment': ht('hCommentId363'),
  };
  Future<void> _change(
    Map<String, dynamic> Function(Map<String, dynamic>) change,
  ) async {
    try {
      await widget.registry.gallery.updateLocal(widget.instanceId, change);
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  Future<void> _addRule() async {
    var text = '';
    var kind = 'tag', saving = false;
    String? error;
    await showWowFormSheet<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => WowFormSheet.fields(
          title: ht('hAddLocalBlockingRule550'),
          scrollable: false,
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: kind,
                  items: [
                    for (final entry in _labels.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: saving ? null : (v) => set(() => kind = v!),
                ),
                TextField(
                  onChanged: (value) => text = value,
                  enabled: !saving,
                  decoration: InputDecoration(
                    labelText: _labels[kind],
                    errorText: error,
                  ),
                ),
                if (kind == 'tagPattern')
                  Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text(ht('hAppliesToTagsInLoadedWorksSupports284')),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context),
              child: Text(ht('hCancel393')),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      set(() {
                        saving = true;
                        error = null;
                      });
                      try {
                        await widget.registry.gallery.block(
                          widget.instanceId,
                          kind,
                          text.trim(),
                        );
                        if (context.mounted) Navigator.pop(context);
                      } catch (e) {
                        if (context.mounted) {
                          set(() {
                            error = sourceError(e);
                            saving = false;
                          });
                        }
                      }
                    },
              child: Text(ht('hSave44')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClearHistory(BuildContext context) async {
    final confirmed = await showWowConfirmDialog(
      context: context,
      title: ht('hClearBrowsingHistory382'),
      message: ht('hClearHistorySeen'),
      confirmLabel: ht('hClearBrowsingHistory382'),
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    try {
      await widget.registry.gallery.clearHistory(widget.instanceId);
    } catch (error) {
      if (context.mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return ListenableBuilder(
      listenable: widget.registry.gallery,
      builder: (context, _) {
        _syncRecoveryContext();
        final state = widget.registry.gallery.local(widget.instanceId);
        final history = jsonMaps(state['history'])
            .where(
              (v) => '${v['title']} ${v['id']} ${jsonMap(v['creator'])['name']}'
                  .toLowerCase()
                  .contains(_query.toLowerCase()),
            )
            .toList();
        final inLocalScope = SourceLocalScope.maybeOf(context) != null;
        if (widget.section == GalleryLibrarySection.blocking) {
          return SourceScaffold(
            instanceId: widget.instanceId,
            title: ht('hManageBlocking367'),
            showNavigation: inLocalScope,
            resolveDescription: inLocalScope,
            body: ListView(
              children: [
                SwitchListTile(
                  title: Text(ht('hBlockAiWorks365')),
                  value: jsonMaps(
                    state['blocked'],
                  ).any((r) => r['kind'] == 'ai'),
                  onChanged: (v) => _change(
                    (s) => {
                      ...s,
                      'blocked': [
                        ...jsonMaps(
                          s['blocked'],
                        ).where((r) => r['kind'] != 'ai'),
                        if (v) {'kind': 'ai', 'value': 'all'},
                      ],
                    },
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.add),
                  title: Text(ht('hAddBlockingRule552')),
                  onTap: _addRule,
                ),
                for (final rule in jsonMaps(state['blocked']))
                  ListTile(
                    title: Text(
                      '${{'work': ht('hWork686'), 'creator': ht('hCreator695'), 'tag': hostLabel('标签'), 'tagPattern': ht('hTagExpression66'), 'ai': 'AI', 'comment': hostLabel('评论')}[rule['kind']] ?? rule['kind']} · ${rule['value']}',
                    ),
                    trailing: TextButton(
                      child: Text(ht('hUnlink274')),
                      onPressed: () => _change(
                        (s) => {
                          ...s,
                          'blocked': jsonMaps(s['blocked'])
                              .where(
                                (r) =>
                                    r['kind'] != rule['kind'] ||
                                    r['value'] != rule['value'],
                              )
                              .toList(),
                        },
                      ),
                    ),
                  ),
                if (jsonMaps(state['blocked']).isEmpty)
                  ListTile(title: Text(ht('hNoBlockedEntries341'))),
              ],
            ),
          );
        }
        if (widget.section == GalleryLibrarySection.tags) {
          return SourceScaffold(
            instanceId: widget.instanceId,
            title: ht('hLocalTags58'),
            titleWidget: WowSearchBar(
              controller: _searchController,
              hintText: ht('hFilterLocallyFavoritedTags418'),
              onChanged: (v) => setState(() => _tagQuery = v),
            ),
            showNavigation: inLocalScope,
            resolveDescription: inLocalScope,
            body: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(ht('hFavoriteTagsInTheWorkDetailTag617')),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final tag
                          in (state['savedTags'] as List? ?? []).where(
                            (v) => '$v'.toLowerCase().contains(
                              _tagQuery.toLowerCase(),
                            ),
                          ))
                        ListTile(
                          title: Text('$tag'),
                          onTap: () => context.push(
                            browsePath(widget.instanceId, 'search', {
                              'query': '$tag',
                            }),
                          ),
                          trailing: IconButton(
                            tooltip: ht('hRemoveTag570'),
                            icon: const Icon(Icons.close),
                            onPressed: () => _change(
                              (s) => {
                                ...s,
                                'savedTags': (s['savedTags'] as List? ?? [])
                                    .where((v) => v != tag)
                                    .toList(),
                              },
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
        final historyDisplay = widget.registry.gallery.hostDisplay('history');
        final historyWorks = [
          for (final item in history)
            () {
              final recovered = _recoveredWorks['${item['id']}'];
              final fallbackDate = item['postedAt'] ?? item['visitedAt'];
              if (recovered == null) {
                return widget.registry.gallery.present(
                  SourceWork.fromJson(widget.instanceId, {
                    ...item,
                    if (fallbackDate != null) 'postedAt': fallbackDate,
                  }),
                );
              }
              return widget.registry.gallery.present(
                SourceWork.fromJson(widget.instanceId, {
                  ...item,
                  ...recovered.data,
                  if (recovered.title.isEmpty) 'title': item['title'],
                  if (recovered.creator.isEmpty && item['creator'] != null)
                    'creator': item['creator'],
                  if (recovered.data['postedAt'] == null &&
                      fallbackDate != null)
                    'postedAt': fallbackDate,
                  if (item['visitedAt'] != null) 'visitedAt': item['visitedAt'],
                }),
              );
            }(),
        ];
        final previewContext = widget.registry.browseSessionContext(
          widget.instanceId,
        );
        final isZh = HostStrings.locale.languageCode == 'zh';
        return SourceScaffold(
          instanceId: widget.instanceId,
          title: ht('hBrowsingHistory329'),
          titleWidget: WowSearchBar(
            controller: _searchController,
            hintText: ht('hSearchHistoricalWorks470'),
            onChanged: (v) => setState(() => _query = v),
          ),
          actions: [
            GalleryOptionsButton.declarative(
              spec: GalleryOptionsSpec(
                sections: [
                  GalleryOptionsSectionSpec(
                    id: 'display',
                    label: ht('rDisplay566'),
                    icon: Icons.palette_outlined,
                    builder: (_, _) => Column(
                      children: [
                        GalleryBrowseDisplay.host(
                          widget.registry,
                          'history',
                          sections: const [
                            GalleryDisplaySection.layout,
                            GalleryDisplaySection.cards,
                          ],
                        ),
                        ListTile(
                          subtitle: Text(
                            isZh
                                ? '浏览历史的布局独立保存，不会影响站点浏览页'
                                : 'Browsing history layout is saved separately from source browse pages.',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              key: const ValueKey('history-clear-button'),
              tooltip: ht('hClearHistorySeen'),
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () => unawaited(_confirmClearHistory(context)),
            ),
          ],
          showNavigation: inLocalScope,
          resolveDescription: inLocalScope,
          body: historyWorks.isEmpty
              ? WowEmptyState(
                  icon: Icons.history_rounded,
                  title: ht('hNoBrowsingHistory338'),
                )
              : WorkSelectionHost(
                  registry: widget.registry,
                  controller: _historySelection,
                  scopeKey: 'history|${widget.instanceId}|$_query',
                  scrollController: _historyScroll,
                  allLoadedWorks: () => historyWorks,
                  batchActionsBuilder: (ctx, selected) => [
                    WorkBatchAction(
                      icon: Icons.favorite_outline_rounded,
                      label: ht('hSelectionSaveToLibrary'),
                      onPressed: (works) async {
                        if (works.isEmpty) return;
                        final store = ProviderScope.containerOf(
                          ctx,
                          listen: false,
                        ).read(localFavoritesProvider).asData?.value;
                        if (store == null) return;
                        var saved = 0;
                        for (final work in works) {
                          final source = widget.registry.store.findOrNull(
                            work.instanceId,
                          );
                          if (source == null) continue;
                          await store.add(work, source);
                          saved++;
                        }
                        if (!ctx.mounted) return;
                        showWowToast(
                          ctx,
                          ht('hSelectionSavedToLibraryCount', [saved]),
                          tone: WowToastTone.success,
                        );
                        if (mounted) _historySelection.clear();
                      },
                    ),
                    WorkBatchAction(
                      icon: Icons.delete_outline_rounded,
                      label: ht('hDeleteRecord423'),
                      destructive: true,
                      onPressed: (works) async {
                        if (works.isEmpty) return;
                        final ids = {for (final work in works) work.id};
                        await _change(
                          (s) => {
                            ...s,
                            'history': jsonMaps(
                              s['history'],
                            ).where((v) => !ids.contains(v['id'])).toList(),
                          },
                        );
                        _historySelection.clear();
                      },
                    ),
                  ],
                  child: ThumbnailRecoveryScope(
                    lookup: _lookupHistoryThumbnail,
                    pending: (ref) => _recovering.containsKey(ref.id),
                    request: (ref) {
                      if (!widget.registry.dataSaver()) {
                        unawaited(_recoverHistoryWork(ref));
                      }
                    },
                    child: GalleryPinch(
                      config: gridPinchConfig(
                        widget.registry.gallery,
                        'history',
                        historyDisplay,
                        host: true,
                      ),
                      canStart: () => !_historySelection.showSelectionBar,
                      child: TimelinePinchScaleWrapper(
                        enabled: historyDisplay['layout'] == 'timeline',
                        columns: resolveTimelineColumns(
                          context,
                          _timelineColumns,
                        ),
                        baseColumns: _timelineColumns,
                        onColumnsChanged: (next) =>
                            setState(() => _timelineColumns = next),
                        child: CustomScrollView(
                          controller: _historyScroll,
                          scrollCacheExtent: const ScrollCacheExtent.viewport(
                            0.45,
                          ),
                          slivers: [
                            SourceWorkSliver.mixed(
                              widget.registry,
                              historyWorks,
                              previewContext: previewContext,
                              displayOverride: historyDisplay,
                              chronological: true,
                              preserveReadingPosition: true,
                              loadedWorks: () => historyWorks,
                            ),
                            SliverPadding(
                              padding: wowScrollPadding(
                                context,
                                const EdgeInsets.only(bottom: 16),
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
    );
  }
}
