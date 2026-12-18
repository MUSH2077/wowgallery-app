import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../library/library_providers.dart';
import '../../plugins/source_registry.dart';
import 'source_widgets.dart';
import 'gallery_catalog.dart';
import 'gallery_detail_link.dart';
import 'source_local_scope.dart';
import 'work_selection_overlay.dart';
import '../../shared/widgets/wow_toast.dart';

class GalleryLibrary extends StatefulWidget {
  const GalleryLibrary(this.registry, this.instanceId, {super.key});
  final SourceRegistry registry;
  final String instanceId;
  @override
  State<GalleryLibrary> createState() => _GalleryLibraryState();
}

class _GalleryLibraryState extends State<GalleryLibrary> {
  String _query = '', _tagQuery = '';
  final _historyScroll = ScrollController();
  final _historySelection = WorkSelectionController();

  @override
  void dispose() {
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
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: Text(ht('hAddLocalBlockingRule550')),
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

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return ListenableBuilder(
      listenable: widget.registry.gallery,
      builder: (context, _) {
        final state = widget.registry.gallery.local(widget.instanceId);
        final history = jsonMaps(state['history'])
            .where(
              (v) => '${v['title']} ${v['id']} ${jsonMap(v['creator'])['name']}'
                  .toLowerCase()
                  .contains(_query.toLowerCase()),
            )
            .toList();
        return DefaultTabController(
          length: 3,
          child: SourceScaffold(
            instanceId: widget.instanceId,
            title: ht('hBrowsingRecords325'),
            actions: [
              IconButton(
                tooltip: ht('hSeenHistoryPolicy'),
                icon: const Icon(Icons.info_outline),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    scrollable: true,
                    title: Text(ht('hSeenHistoryPolicy')),
                    content: Text(ht('hHistorySeenHint')),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(ht('hClose222')),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            showNavigation: SourceLocalScope.maybeOf(context) != null,
            resolveDescription: SourceLocalScope.maybeOf(context) != null,
            appBarBottom: TabBar(
              tabs: [
                Tab(text: ht('hBrowsingHistory329')),
                Tab(text: ht('hManageBlocking367')),
                Tab(text: ht('hLocalTags58')),
              ],
            ),
            body: TabBarView(
              children: [
                Column(
                  children: [
                    SwitchListTile(
                      title: Text(ht('hRecordBrowsingHistory258')),
                      value: state['recordHistory'] != false,
                      onChanged: (v) =>
                          _change((s) => {...s, 'recordHistory': v}),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: TextField(
                        decoration: InputDecoration(
                          labelText: ht('hSearchHistoricalWorks470'),
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        try {
                          await widget.registry.gallery.clearHistory(
                            widget.instanceId,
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
                      child: Text(ht('hClearHistorySeen')),
                    ),
                    Expanded(
                      child: history.isEmpty
                          ? Center(child: Text(ht('hNoBrowsingHistory338')))
                          : WorkSelectionHost(
                              registry: widget.registry,
                              controller: _historySelection,
                              scopeKey: 'history|${widget.instanceId}|$_query',
                              scrollController: _historyScroll,
                              allLoadedWorks: () => [
                                for (final item in history)
                                  widget.registry.gallery.present(
                                    SourceWork.fromJson(
                                      widget.instanceId,
                                      item,
                                    ),
                                  ),
                              ],
                              batchActionsBuilder: (ctx, selected) => [
                                WorkBatchAction(
                                  icon: Icons.favorite_outline_rounded,
                                  label: ht('hSelectionSaveToLibrary'),
                                  onPressed: (works) async {
                                    if (works.isEmpty) return;
                                    final store =
                                        ProviderScope.containerOf(
                                              ctx,
                                              listen: false,
                                            )
                                            .read(localFavoritesProvider)
                                            .asData
                                            ?.value;
                                    if (store == null) return;
                                    var saved = 0;
                                    for (final work in works) {
                                      final source = widget.registry.store
                                          .findOrNull(work.instanceId);
                                      if (source == null) continue;
                                      await store.add(work, source);
                                      saved++;
                                    }
                                    if (!ctx.mounted) return;
                                    showWowToast(
                                      ctx,
                                      ht('hSelectionSavedToLibraryCount', [
                                        saved,
                                      ]),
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
                                    final ids = {
                                      for (final work in works) work.id,
                                    };
                                    await _change(
                                      (s) => {
                                        ...s,
                                        'history': jsonMaps(s['history'])
                                            .where(
                                              (v) => !ids.contains(v['id']),
                                            )
                                            .toList(),
                                      },
                                    );
                                    _historySelection.clear();
                                  },
                                ),
                              ],
                              child: GridView.builder(
                                controller: _historyScroll,
                                padding: const EdgeInsets.all(8),
                                itemCount: history.length,
                                gridDelegate:
                                    SliverGridDelegateWithMaxCrossAxisExtent(
                                      maxCrossAxisExtent: 250,
                                      mainAxisExtent:
                                          190 +
                                          105 *
                                              MediaQuery.textScalerOf(
                                                context,
                                              ).scale(1),
                                    ),
                                itemBuilder: (context, index) {
                                  final item = history[index];
                                  final work = widget.registry.gallery.present(
                                    SourceWork.fromJson(
                                      widget.instanceId,
                                      item,
                                    ),
                                  );
                                  return GalleryDetailLink(
                                    siblings: () => history.map(
                                      (w) => SourceWork.fromJson(
                                        widget.instanceId,
                                        w,
                                      ),
                                    ),
                                    selectable: true,
                                    key: ValueKey(item['id']),
                                    registry: widget.registry,
                                    work: work,
                                    media: _HistoryImage(
                                      widget.registry,
                                      widget.instanceId,
                                      item,
                                      key: ValueKey(item['id']),
                                    ),
                                    builder: (media, open) {
                                      final selection =
                                          WorkSelectionScope.readOf(context);
                                      return Card(
                                        clipBehavior: Clip.antiAlias,
                                        child: InkWell(
                                          onTap: () {
                                            if (selection != null &&
                                                selection.showSelectionBar) {
                                              selection.toggle(work);
                                              return;
                                            }
                                            open();
                                          },
                                          onLongPress: selection == null
                                              ? null
                                              : () => selection.startDragSelect(
                                                  work,
                                                ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Expanded(
                                                child: SizedBox(
                                                  width: double.infinity,
                                                  child: media,
                                                ),
                                              ),
                                              Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                    ),
                                                child: Text(
                                                  '${item['title']}',
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                            left: 8,
                                                          ),
                                                      child: Text(
                                                        galleryDate(
                                                          item['visitedAt'],
                                                        ),
                                                        style: Theme.of(
                                                          context,
                                                        ).textTheme.labelSmall,
                                                      ),
                                                    ),
                                                  ),
                                                  IconButton(
                                                    tooltip: ht(
                                                      'hDeleteRecord423',
                                                    ),
                                                    icon: const Icon(
                                                      Icons.close,
                                                      size: 18,
                                                    ),
                                                    onPressed: () => _change(
                                                      (s) => {
                                                        ...s,
                                                        'history':
                                                            jsonMaps(
                                                                  s['history'],
                                                                )
                                                                .where(
                                                                  (v) =>
                                                                      v['id'] !=
                                                                      item['id'],
                                                                )
                                                                .toList(),
                                                      },
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                    ),
                  ],
                ),
                ListView(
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
                Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: TextField(
                        decoration: InputDecoration(
                          labelText: ht('hFilterLocallyFavoritedTags418'),
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (v) => setState(() => _tagQuery = v),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.all(12),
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
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HistoryImage extends StatefulWidget {
  const _HistoryImage(this.registry, this.instanceId, this.item, {super.key});
  final SourceRegistry registry;
  final String instanceId;
  final Map<String, dynamic> item;
  @override
  State<_HistoryImage> createState() => _HistoryImageState();
}

class _HistoryImageState extends State<_HistoryImage> {
  late final Future<SourceWork> _work = _loadWork();

  Future<SourceWork> _loadWork() async {
    final saved = SourceWork.fromJson(widget.instanceId, widget.item);
    final first = saved.assets.firstOrNull;
    if (first == null) return widget.registry.getWork(saved.ref);
    // History summaries can retain the work type without the asset media kind.
    final video =
        saved.type == 'video' ||
        SourceMediaItem.fromJson(first).kind == SourceMediaKind.video;
    return video && sourceThumbnailHint(first) == null
        ? widget.registry.getWork(saved.ref)
        : saved;
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return FutureBuilder<SourceWork>(
      future: _work,
      builder: (context, snapshot) {
        final work = snapshot.data;
        if (work == null || work.assets.isEmpty) {
          return Center(
            child: Icon(
              snapshot.hasError
                  ? Icons.broken_image_outlined
                  : Icons.image_outlined,
            ),
          );
        }
        return GalleryRestrictedPreview(
          widget.registry,
          work,
          child: SourceArtwork(
            widget.registry,
            work,
            quality: 'thumbnail',
            fixed: true,
            showBadges: false,
          ),
        );
      },
    );
  }
}
