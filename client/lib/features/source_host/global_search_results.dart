import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'gallery_browse_display.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/global_search_controller.dart';
import '../../shared/widgets/gallery_options_sheet.dart';
import '../../shared/widgets/wow_components.dart';
import 'source_widgets.dart';
import 'gallery_controls.dart';
import 'gallery_grid.dart';
import 'gallery_catalog.dart';
import 'gallery_ordered_record.dart';
import 'gallery_actions.dart';
import 'gallery_search.dart';
import 'creator_list_import.dart';
import 'creator_selection_overlay.dart';
import 'source_session.dart';
import 'work_selection_overlay.dart';

/// This page holds the original group and cursor; it never reads/writes browse context.
class GlobalSearchResults extends StatefulWidget {
  const GlobalSearchResults(
    this.registry,
    this.controller,
    this.group, {
    this.onSubmit,
    this.onObjectChanged,
    this.onConditionsChanged,
    this.onSortChanged,
    this.help,
    this.destination,
    this.searchHeroTag,
    super.key,
  });
  final SourceRegistry registry;
  final GlobalSearchController controller;
  final SearchGroup group;
  final Future<void> Function(String)? onSubmit;
  final void Function(String object, String query)? onObjectChanged;
  final ValueChanged<Map<String, dynamic>>? onConditionsChanged;
  final ValueChanged<Map<String, dynamic>>? onSortChanged;
  final Widget? help;
  final String? destination;
  final String? searchHeroTag;
  @override
  State<GlobalSearchResults> createState() => _GlobalSearchResultsState();
}

class _GlobalSearchResultsState extends State<GlobalSearchResults> {
  final _creatorSelection = CreatorSelectionController();
  final _searchFocus = FocusNode();
  Timer? _focusTimer;
  List<Map<String, dynamic>> get _visibleCreators => _controls
      .applyLoaded(group.page?.creators ?? [], _conditionValues)
      .where(
        (c) => !widget.registry.gallery.creatorHidden(group.id, '${c['id']}'),
      )
      .toList();
  final _scroll = ScrollController();
  late final TextEditingController _query = TextEditingController(
    text: group.queryOverride ?? widget.controller.query,
  );
  final _local = <String, dynamic>{};
  final _hostLocal = <String, dynamic>{};
  Timer? _debounce;
  Map<String, dynamic>? _pendingConditions;
  String? _fillCursor;
  int _fillRevision = -1, _emptyFills = 0, _visibleCount = 0;
  SourceDescription get _description => group.provider.description;
  SearchGroup get group => widget.group;
  BrowseControls get _allControls =>
      _description.capabilities.controls('search', group.entry);
  Map<String, dynamic> get _conditionValues => {
    ...group.parameters(widget.controller.query),
    ...group.loadedConditions,
    ...?_pendingConditions,
    ..._local,
  };
  BrowseControls get _controls =>
      _allControls.forValues(_allControls.normalize(_conditionValues));
  @override
  void initState() {
    super.initState();
    _creatorSelection.addListener(_changed);
    widget.controller.addListener(_changed);
    widget.registry.gallery.addListener(_changed);
    _scroll.addListener(_scrolled);
    _query.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _fillEmpty());
    if (widget.onSubmit != null && _query.text.trim().isEmpty) {
      _focusTimer = Timer(const Duration(milliseconds: 240), () {
        if (mounted && !_searchFocus.hasFocus && _query.text.trim().isEmpty) {
          _searchFocus.requestFocus();
        }
      });
    }
  }

  void _changed() {
    if (mounted) {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => _fillEmpty());
    }
  }

  void _fillEmpty() {
    if (_creatorSelection.active || _creatorSelection.running) return;
    if (widget.registry.dataSaver()) return;
    if (!mounted ||
        group.pending ||
        group.error != null ||
        group.page == null) {
      return;
    }
    final specs = _description.capabilities.browseSpecs;
    final limit =
        (specs
                    .where(
                      (s) =>
                          s['operation'] == 'search' &&
                          (s['entry'] == null || s['entry'] == group.entry),
                    )
                    .firstOrNull?['emptyPageLimit']
                as num?)
            ?.toInt() ??
        0;
    if (limit <= 0 ||
        group.page!.creators.isNotEmpty ||
        group.page!.records.isNotEmpty ||
        group.page!.collections.isNotEmpty) {
      return;
    }
    if (_fillRevision != group.revision) {
      _fillRevision = group.revision;
      _fillCursor = null;
      _emptyFills = 0;
      _visibleCount = 0;
    }
    final cursor = jsonEncode(group.page!.cursor);
    if (_fillCursor == cursor) return;
    _fillCursor = cursor;
    final count = _visible.length;
    _emptyFills = count > _visibleCount ? 0 : _emptyFills + 1;
    _visibleCount = count;
    if (_emptyFills > 0 && _emptyFills < limit && group.page!.cursor != null) {
      widget.controller.more(group.id);
    }
  }

  void _scrolled() {
    if (_creatorSelection.active || _creatorSelection.running) return;
    if (widget.registry.dataSaver()) return;
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 500 &&
        _visible.isNotEmpty &&
        group.error == null &&
        !group.pending &&
        group.page?.cursor != null) {
      widget.controller.more(group.id);
    }
  }

  List<Map<String, dynamic>> get _visible => _controls.applyLoaded(
    group.page?.works.map((w) => w.data).where((item) {
          final work = widget.registry.gallery.present(
            SourceWork.fromJson(group.id, item),
          );
          final animated =
              work.mediaItems.any(
                (m) =>
                    m.kind == SourceMediaKind.animatedImage ||
                    m.kind == SourceMediaKind.frameAnimation,
              ) ||
              work.type == 'ugoira' ||
              work.type == 'animation';
          return !widget.registry.hidden(work) &&
              !(_hostLocal['localAi'] == true && work.isAiGenerated) &&
              !(_hostLocal['localAnimation'] == 'only' && !animated) &&
              !(_hostLocal['localAnimation'] == 'exclude' && animated);
        }).toList() ??
        [],
    {
      ...group.parameters(widget.controller.query),
      ...group.loadedConditions,
      ...?_pendingConditions,
      ..._local,
    },
  );
  VoidCallback? _openCollection(Map<String, dynamic> item) {
    final entry = _description.capabilities.entries
        .where((e) => e['id'] == group.entry)
        .firstOrNull;
    if (entry?.containsKey('collectionTarget') != true &&
        item['operation'] == null) {
      return item['id'] == null
          ? null
          : () => _condition('collection', item['id']);
    }
    final target = _description.collectionDestination(
      item,
      entry: group.entry,
      filters: group.conditions,
    );
    return target == null
        ? null
        : () => context.push(
            browsePath(group.id, target.operation, target.parameters),
          );
  }

  void _condition(String key, dynamic value) {
    if (_controls.isLoadedChange(key, value)) {
      setState(() {
        _local[key] = value;
        widget.controller.updateLoadedConditions(group.id, {
          ...group.loadedConditions,
          key: value,
        });
      });
      return;
    }
    _local.remove(key);
    group.loadedConditions.remove(key);
    _creatorSelection.reset();
    final next = {...group.conditions, ...?_pendingConditions, key: value};
    if (key == 'entry') {
      next.remove('collection');
      next.addAll(
        widget.registry.gallery.restoreSortPreference(
          group.id,
          _description.capabilities.controls(
            'search',
            next['entry'] as String?,
          ),
          next,
        ),
      );
    }
    _pendingConditions = next;
    if (key == 'sort') widget.onSortChanged?.call(_controls.remoteValues(next));
    widget.controller.cancelConditionsRequest(group.id);
    _debounce?.cancel();
    final field = _controls.leaves.where((f) => f['key'] == key).firstOrNull;
    final text = const [
      'text',
      'multiline',
      'number',
      'tags',
    ].contains(field?['type'] ?? (field == null ? '' : 'text'));
    _debounce = Timer(
      text ? const Duration(milliseconds: 400) : Duration.zero,
      () {
        final values = _controls.remoteValues(_pendingConditions!);
        if (_pendingConditions!.containsKey('collection')) {
          values['collection'] = _pendingConditions!['collection'];
        }
        if (_pendingConditions!.containsKey('entry')) {
          values['entry'] = _pendingConditions!['entry'];
        }
        _pendingConditions = null;
        widget.controller.updateConditions(group.id, values);
        widget.onConditionsChanged?.call(values);
      },
    );
    setState(() {});
  }

  Widget _options() {
    final activeValues = {
      ...group.parameters(widget.controller.query),
      ...group.loadedConditions,
      ...?_pendingConditions,
      ..._local,
      ..._hostLocal,
    };
    final activeFilterCount = activeValues.entries
        .where(
          (e) =>
              e.key != 'sort' &&
              e.key != 'resultType' &&
              e.key != 'query' &&
              e.key != 'entry' &&
              e.key != 'collection' &&
              e.value != null &&
              e.value != false &&
              e.value != '' &&
              e.value != '*',
        )
        .length;
    return GalleryOptionsButton.declarative(
      spec: GalleryOptionsSpec(
        active: activeFilterCount > 0,
        sections: [
          GalleryOptionsSectionSpec(
            id: 'filter',
            label: ht('rFilter404'),
            icon: Icons.filter_alt_outlined,
            badgeCount: activeFilterCount,
            builder: (context, refresh) => WowOptionSectionCard(
              title: ht('rFilter404'),
              icon: Icons.filter_alt_outlined,
              action: TextButton.icon(
                onPressed: () {
                  _debounce?.cancel();
                  _pendingConditions = null;
                  final sort =
                      _local['sort'] ??
                      group.loadedConditions['sort'] ??
                      group.conditions['sort'];
                  setState(() {
                    _local.clear();
                    _hostLocal.clear();
                  });
                  final values = {
                    if (sort != null && !_controls.isLoadedChange('sort', sort))
                      'sort': sort,
                  };
                  if (sort != null && _controls.isLoadedChange('sort', sort)) {
                    _local['sort'] = sort;
                  }
                  widget.controller.updateLoadedConditions(group.id, {
                    if (sort != null && _controls.isLoadedChange('sort', sort))
                      'sort': sort,
                  });
                  widget.controller.updateConditions(group.id, values);
                  widget.onConditionsChanged?.call(values);
                  refresh();
                },
                icon: const Icon(Icons.restart_alt_rounded, size: 17),
                label: Text(ht('hBrowseResetFilters')),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GalleryScopedConditionSummary(
                    hiddenKeys: const {'resultType'},
                    fields: _controls.filters,
                    values: _controls.normalize({
                      ...group.parameters(widget.controller.query),
                      ...group.loadedConditions,
                      ...?_pendingConditions,
                      ..._local,
                    }),
                    hostValues: _hostLocal,
                    onChanged: (key, value) {
                      _condition(key, value);
                      refresh();
                    },
                    onHostChanged: (key, value) {
                      setState(() => _hostLocal[key] = value);
                      refresh();
                    },
                  ),
                  GalleryScopedFields(
                    fields: _controls.filters,
                    hiddenKeys: const {'resultType'},
                    values: {
                      ...group.parameters(widget.controller.query),
                      ...group.loadedConditions,
                      ...?_pendingConditions,
                      ..._local,
                    },
                    onChanged: (k, v) {
                      _condition(k, v);
                      refresh();
                    },
                    hostValues: _hostLocal,
                    onHostChanged: (k, v) {
                      setState(() => _hostLocal[k] = v);
                      refresh();
                    },
                  ),
                ],
              ),
            ),
          ),
          if (_controls.sorts.isNotEmpty)
            GalleryOptionsSectionSpec(
              id: 'sort',
              label: ht('rSort333'),
              icon: Icons.swap_vert_rounded,
              builder: (context, refresh) => WowOptionSectionCard(
                title: ht('rSort333'),
                icon: Icons.swap_vert_rounded,
                action: TextButton(
                  onPressed: () {
                    _condition('sort', _controls.defaults['sort']);
                    refresh();
                  },
                  child: Text(ht('hBrowseResetSort')),
                ),
                child: Column(
                  children: [
                    for (final sort in _controls.sorts)
                      Builder(
                        builder: (context) {
                          final scheme = Theme.of(context).colorScheme;
                          final selected =
                              _local['sort'] ??
                              group.loadedConditions['sort'] ??
                              _pendingConditions?['sort'] ??
                              group.parameters(widget.controller.query)['sort'];
                          final isSelected =
                              selected == sort['value'] ||
                              (sort['reverse'] != null &&
                                  selected == sort['reverse']);
                          return ListTile(
                            dense: true,
                            selected: isSelected,
                            selectedTileColor: scheme.primary.withValues(
                              alpha: 0.08,
                            ),
                            title: Text(
                              '${sort['label']}',
                              style: isSelected
                                  ? const TextStyle(fontWeight: FontWeight.w700)
                                  : null,
                            ),
                            subtitle: Text(
                              BrowseControls.loaded(sort)
                                  ? ht('hSortLoadedResultsOnly279')
                                  : ht('hSortRemotelyBySource603'),
                            ),
                            trailing: sort['reverse'] == null
                                ? (isSelected
                                      ? Icon(
                                          Icons.check_rounded,
                                          color: scheme.primary,
                                        )
                                      : null)
                                : Icon(
                                    selected == sort['reverse']
                                        ? Icons.arrow_upward_rounded
                                        : Icons.arrow_downward_rounded,
                                    color: isSelected ? scheme.primary : null,
                                  ),
                            onTap: () {
                              _condition(
                                'sort',
                                selected == sort['value'] &&
                                        sort['reverse'] != null
                                    ? sort['reverse']
                                    : sort['value'],
                              );
                              refresh();
                            },
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          GalleryOptionsSectionSpec(
            id: 'display',
            label: ht('rDisplay566'),
            icon: Icons.palette_outlined,
            builder: (context, refresh) => GalleryBrowseDisplay(
              widget.registry,
              group.id,
              qualities: _description.mediaQualities,
            ),
          ),
        ],
      ),
    );
  }

  void _flushConditions() {
    if (_pendingConditions != null) {
      _debounce?.cancel();
      final pending = _pendingConditions!;
      final values = _controls.remoteValues(pending);
      for (final key in ['entry', 'collection']) {
        if (pending.containsKey(key)) values[key] = pending[key];
      }
      _pendingConditions = null;
      widget.controller.updateConditions(group.id, values);
      widget.onConditionsChanged?.call(values);
    }
  }

  Future<void> _submitQuery() async {
    _creatorSelection.reset();
    _flushConditions();
    await widget.onSubmit!(_query.text);
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final page = group.page;
    final recognizedInputs = widget.onSubmit != null
        ? _description.search.recognize(_query.text)
        : const [];
    return SourceScaffold(
      instanceId: group.id,
      description: _description,
      destination:
          widget.destination ?? _description.navigation.startDestination,
      resolveDescription: false,
      showNavigation: false,
      title: widget.onSubmit != null
          ? ht('hSearch465')
          : ht('hSearch467', [group.queryOverride ?? widget.controller.query]),
      titleWidget: widget.onSubmit != null
          ? WowSearchHero(
              tag: widget.searchHeroTag ?? sourceSearchHeroTag(group.id),
              child: Material(
                type: MaterialType.transparency,
                child: WowSearchBar(
                  hintText: ht('hSearchLinkId466'),
                  controller: _query,
                  focusNode: _searchFocus,
                  showSubmitButton: true,
                  onSubmitted: () {
                    _searchFocus.unfocus();
                    unawaited(_submitQuery());
                  },
                ),
              ),
            )
          : null,
      actions: [if (widget.help case final help?) help, _options()],
      body: CreatorImportSelectionHost(
        registry: widget.registry,
        instanceId: group.id,
        creators: _visibleCreators,
        controller: _creatorSelection,
        contextKey:
            '${group.id}/${widget.registry.accountVersion(group.id)}/${SourceSessionController.queryKey('search', group.parameters(group.queryOverride ?? widget.controller.query))}',
        scrollController: _scroll,
        child: WorkSelectionHost(
          registry: widget.registry,
          scopeKey:
              'search|${group.id}|${widget.registry.accountVersion(group.id)}|${SourceSessionController.queryKey('search', group.parameters(group.queryOverride ?? widget.controller.query))}',
          scrollController: _scroll,
          allLoadedWorks: () => [
            for (final item in _visible)
              widget.registry.gallery.present(
                SourceWork.fromJson(group.id, item),
              ),
          ],
          child: RefreshIndicator(
            onRefresh: () async {
              _creatorSelection.reset();
              widget.controller.retry(group.id);
            },
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                if (widget.onSubmit != null)
                  SliverToBoxAdapter(
                    child: GallerySearch(
                      widget.registry,
                      group.id,
                      _description,
                      _query,
                      _submitQuery,
                      focusNode: _searchFocus,
                      showInputBar: false,
                    ),
                  ),
                if (widget.onObjectChanged != null &&
                    _description.search.targets.length > 1)
                  SliverToBoxAdapter(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                      child: Row(
                        children: [
                          for (
                            var i = 0;
                            i < _description.search.targets.length;
                            i++
                          ) ...[
                            if (i > 0)
                              const SizedBox(width: WowDesignTokens.space8),
                            ChoiceChip(
                              label: Text(_description.search.targets[i].label),
                              selected:
                                  group.object ==
                                  _description.search.targets[i].id,
                              onSelected: (_) {
                                _flushConditions();
                                widget.onObjectChanged!(
                                  _description.search.targets[i].id,
                                  _query.text,
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (widget.onSubmit != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            hostLabel(_description.search.scope),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: tokens.muted),
                          ),
                          if (recognizedInputs.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            WowSurfaceCard(
                              padding: EdgeInsets.zero,
                              child: Column(
                                children: [
                                  for (final input in recognizedInputs)
                                    ListTile(
                                      dense: true,
                                      leading: const Icon(
                                        Icons.open_in_new_rounded,
                                        size: 20,
                                      ),
                                      title: Text(
                                        '${group.provider.instance.name} · ${input.type == 'creator' ? ht('hCreator695') : ht('hWork686')} ${input.id}',
                                      ),
                                      trailing: const Icon(
                                        Icons.chevron_right_rounded,
                                        size: 20,
                                      ),
                                      onTap: () => context.push(
                                        input.type == 'creator'
                                            ? creatorPath(group.id, input.id)
                                            : workPath(
                                                WorkRef(group.id, input.id),
                                              ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (widget.onSubmit == null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      child: WowSearchBar(
                        controller: _query,
                        hintText: group.conditions['collection'] == null
                            ? ht('hSearchInThisSource613')
                            : ht('hSearchFilenamesInTheSelectedAlbumOr616'),
                        helperText: hostLabel(
                          group.provider.description.search.scope,
                        ),
                        showSubmitButton: true,
                        submitTooltip: ht('hSearchInThisScope612'),
                        submitIcon: Icons.search,
                        onSubmitted: () => widget.controller.changeQuery(
                          group.id,
                          _query.text,
                        ),
                      ),
                    ),
                  ),
                if (group.conditions['collection'] != null)
                  SliverToBoxAdapter(
                    child: ListTile(
                      leading: const Icon(Icons.arrow_back),
                      title: Text(ht('hReturnToSearchRoot197')),
                      onTap: () {
                        _debounce?.cancel();
                        _pendingConditions = null;
                        final next = {...group.conditions}
                          ..remove('collection');
                        group.queryOverride = null;
                        _query.text = widget.controller.query;
                        widget.controller.updateConditions(group.id, next);
                      },
                    ),
                  ),
                if (page?.warning != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        widget.registry.warningFor(
                              group.id,
                              page!.warningMetadata,
                            ) ??
                            page.warning!,
                      ),
                    ),
                  ),
                if (page != null &&
                    (page.creators.isNotEmpty ||
                        page.collections.isNotEmpty ||
                        page.records.isNotEmpty))
                  SliverList.list(
                    children: [
                      for (final creator in _visibleCreators)
                        GalleryCreatorCard(
                          widget.registry,
                          group.id,
                          creator,
                          canFollow: _description.canFollowCreator(creator),
                          followSettings: galleryLongPressAction(
                            _description,
                            'follow',
                          ),
                        ),
                      for (final collection in page.collections)
                        ListTile(
                          leading: const Icon(Icons.folder_outlined),
                          title: Text(
                            '${collection['name'] ?? collection['id']}',
                          ),
                          subtitle: Text(
                            ht('hContinueSearchingInThisAlbumOrDirectory286'),
                          ),
                          onTap: _openCollection(collection),
                        ),
                      for (final rawRecord in page.records)
                        for (final record in [
                          widget.registry.presentUi(group.id, rawRecord),
                        ])
                          if (GalleryOrderedRecord.supports(record))
                            GalleryOrderedRecord(
                              widget.registry,
                              group.id,
                              _description,
                              record,
                            )
                          else
                            ListTile(
                              onTap:
                                  _description.canOpenPage(
                                    record['browseOperation'],
                                  )
                                  ? () =>
                                        context.push(
                                          browsePath(
                                            group.id,
                                            '${record['browseOperation']}',
                                            {
                                              'id': record['id'],
                                              ...jsonMap(record['parameters']),
                                            },
                                          ),
                                        )
                                  : ['http', 'https'].contains(
                                      Uri.tryParse('${record['url']}')?.scheme,
                                    )
                                  ? () => launchUrl(
                                      Uri.parse('${record['url']}'),
                                      mode: LaunchMode.externalApplication,
                                    )
                                  : null,
                              title: Text(
                                '${record['title'] ?? record['name'] ?? record['id']}',
                              ),
                              subtitle: Text(
                                '${record['subtitle'] ?? record['body'] ?? ''}',
                              ),
                            ),
                    ],
                  ),
                if (_visible.isNotEmpty)
                  SourceWorkSliver(
                    widget.registry,
                    group.id,
                    _visible,
                    previewContext: group.previewContext,
                  ),
                if (group.error != null)
                  SliverToBoxAdapter(
                    child: SourceFailure(
                      group.error!,
                      retry: () => widget.controller.retry(group.id),
                    ),
                  ),
                if (group.pending)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  ),
                if (group.status == SearchGroupStatus.idle)
                  SliverToBoxAdapter(
                    child: WowEmptyState(
                      icon: Icons.search_rounded,
                      title: ht('hEnterKeywordsAndSearch460'),
                      subtitle: ht('hYouCanAdjustThisSourceSFilters297'),
                    ),
                  ),
                if (group.status != SearchGroupStatus.idle &&
                    !group.pending &&
                    group.error == null &&
                    _visible.isEmpty &&
                    (page == null ||
                        page.creators.isEmpty &&
                            page.collections.isEmpty &&
                            page.records.isEmpty))
                  SliverToBoxAdapter(
                    child: WowEmptyState(
                      icon: Icons.search_off_rounded,
                      title: ht(
                        page?.cursor == null
                            ? 'hFlowNoResults'
                            : 'hNoMatchesInThisBatch158',
                      ),
                    ),
                  ),
                if (!group.pending && page?.cursor != null)
                  SliverLayoutBuilder(
                    builder: (context, bounds) {
                      if (group.error != null ||
                          (_visible.isNotEmpty &&
                              !_creatorSelection.active &&
                              !_creatorSelection.running &&
                              !widget.registry.dataSaver() &&
                              bounds.precedingScrollExtent >
                                  bounds.viewportMainAxisExtent)) {
                        return const SliverToBoxAdapter();
                      }
                      return SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Center(
                            child: FilledButton.tonal(
                              onPressed: _creatorSelection.running
                                  ? null
                                  : () => widget.controller.more(group.id),
                              child: Text(
                                _visible.isEmpty
                                    ? ht('hKeepLooking262')
                                    : ht('hContinueLoading265'),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: MediaQuery.paddingOf(context).bottom + 24,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _creatorSelection.removeListener(_changed);
    _creatorSelection.dispose();
    _query.removeListener(_changed);
    _query.dispose();
    _searchFocus.dispose();
    _focusTimer?.cancel();
    _debounce?.cancel();
    _scroll.dispose();
    widget.controller.removeListener(_changed);
    widget.registry.gallery.removeListener(_changed);
    super.dispose();
  }
}
