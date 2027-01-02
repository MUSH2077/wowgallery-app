import '../../shared/widgets/shaders/wow_2d_shaders.dart';
import '../../core/visual_quality_tier.dart';
import '../../core/haptics.dart';
import '../../shared/widgets/wow_motion_kit.dart';
import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';
import '../../plugins/playback_capabilities.dart';
import '../../core/design_tokens.dart';
import 'gallery_declarative_layouts.dart';
import 'surface/source_surface_host.dart';
import 'work_selection_overlay.dart';
import 'gallery_browse_display.dart';
import '../../core/host_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent, ScrollDirection;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_tab_bar_policy.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/gallery_continuation.dart';
import 'source_widgets.dart';
import 'creator_route_preview.dart';
import 'source_session.dart';
import 'creator_list_import.dart';
import 'creator_selection_overlay.dart';
import 'gallery_controls.dart';
import 'gallery_grid.dart';
import 'gallery_catalog.dart';
import 'gallery_actions.dart';
import 'gallery_article.dart';
import 'gallery_ordered_record.dart';
import 'gallery_series_sheet.dart';
import 'gallery_episode_picker.dart';
import 'gallery_scroll_restore.dart';
import 'gallery_pinch_config.dart';
import 'gallery_interactions.dart';
import '../../shared/widgets/gallery_options_sheet.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../plugins/gallery_state.dart';
import 'primary_navigation.dart';
import 'source_personal_hub.dart';
import 'video_save_sheet.dart';
import 'record_selection_preview.dart';
import '../../shared/widgets/wow_hierarchy_rails.dart';
import '../../shared/widgets/wow_selection_bar.dart';
import '../../shared/widgets/wow_toast.dart';

class SourceEntryProgress extends StatelessWidget {
  const SourceEntryProgress({super.key});
  @override
  Widget build(BuildContext context) => const Center(
    child: CircularProgressIndicator(key: ValueKey('source-entry-progress')),
  );
}

class SourceBrowser extends ConsumerStatefulWidget {
  const SourceBrowser({
    required this.instanceId,
    this.operation = 'browse',
    this.parameters = const {},
    this.title,
    this.showSourceName = true,
    this.header,
    this.immersive = false,
    this.nested = false,
    this.initialDescription,
    this.initialContext,
    this.entryProgressKey,
    this.defaultEntry = false,
    this.personalSubpage = false,
    this.excludedInlineFilterKeys = const {},
    super.key,
  });
  final String instanceId, operation;
  final Map<String, dynamic> parameters;
  final String? title;
  final bool showSourceName;
  final Widget? header;
  final bool immersive;

  /// Embeds the browser in a creator NestedScrollView and inherits its scroll.
  final bool nested;
  final SourceDescription? initialDescription;
  final String? initialContext;
  final Key? entryProgressKey;
  final bool defaultEntry;

  /// Renders a dedicated full-screen personal subpage pushed from
  /// [SourcePersonalHub], hiding the multi-tab strip and bottom nav bar.
  final bool personalSubpage;

  /// Filter keys already rendered by a parent container (e.g. creator page
  /// variants) so they are not duplicated in the inline quick-filter rail.
  final Set<String> excludedInlineFilterKeys;
  @override
  ConsumerState<SourceBrowser> createState() => _SourceBrowserState();
}

enum _PartitionManageScope { destinations, entries }

class _SourceBrowserState extends ConsumerState<SourceBrowser>
    with AutomaticKeepAliveClientMixin {
  final _creatorSelection = CreatorSelectionController();
  final _videoCapsuleKey = GlobalKey();
  double _swipeDragDisplacement = 0;
  int _transitionDirection = 0;
  bool _subChromeCollapsed = false;
  double _subChromeScrollTravel = 0;
  int _seenPolicyRevision = -1;
  bool _selectingVideos = false;
  String? _videoSaveContext;
  final _selectedVideoRecords = <String, SourceVideoSaveTarget>{};

  bool _sameVideoTarget(SourceVideoSaveTarget a, SourceVideoSaveTarget b) =>
      a.work.instanceId == b.work.instanceId &&
      a.work.id == b.work.id &&
      a.assetId == b.assetId;

  bool _reconcileVideoSelection() {
    if (_registry != null &&
        _videoSaveContext != null &&
        _videoSaveContext !=
            _registry!.browseSessionContext(widget.instanceId)) {
      final changed = _selectedVideoRecords.isNotEmpty;
      _selectedVideoRecords.clear();
      _selectingVideos = false;
      _videoSaveContext = null;
      return changed;
    }
    final available = <String, SourceVideoSaveTarget>{};
    final ambiguous = <String>{};
    for (final record in _records) {
      final target = _videoTarget(record);
      if (target == null) continue;
      final id = '${record['id']}';
      if (available[id] case final previous?
          when !_sameVideoTarget(previous, target)) {
        ambiguous.add(id);
      }
      available[id] = target;
    }
    final count = _selectedVideoRecords.length;
    _selectedVideoRecords.removeWhere(
      (id, target) =>
          ambiguous.contains(id) ||
          available[id] == null ||
          !_sameVideoTarget(target, available[id]!),
    );
    return _selectedVideoRecords.length != count;
  }

  SourceVideoSaveTarget? _videoTarget(Map<String, dynamic> record) {
    if (!sourceVideoSavingOffered(_description) ||
        record['kind'] != 'orderedEntry' ||
        record['contentType'] != 'work') {
      return null;
    }
    final data = jsonMap(record['work']);
    final id = data['id'];
    if (id is! String || id.isEmpty || '${record['id'] ?? ''}'.isEmpty) {
      return null;
    }
    final work = SourceWork.fromJson(widget.instanceId, data);
    if (_registry!.hidden(_registry!.gallery.present(work)) ||
        work.type != 'video' &&
            !work.mediaItems.any(
              (media) => media.kind == SourceMediaKind.video,
            )) {
      return null;
    }
    return SourceVideoSaveTarget(
      work.ref,
      label: '${record['title'] ?? work.title}',
    );
  }

  void _clearVideoSelection() => setState(() {
    _selectingVideos = false;
    _videoSaveContext = null;
    _selectedVideoRecords.clear();
  });

  Widget _videoSelectionEntry(SourceRegistry registry) => _selectingVideos
      ? Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(ht('hVideoSaveLoadedOnly')),
        )
      : Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('ordered-video-select'),
            onPressed: () => setState(() {
              _selectingVideos = true;
              _videoSaveContext = registry.browseSessionContext(
                widget.instanceId,
              );
              _selectedVideoRecords.clear();
            }),
            icon: const Icon(Icons.checklist_outlined),
            label: Text(ht('hVideoSaveSelectLoaded')),
          ),
        );

  Widget _withOrderedVideoSelection(Widget body, SourceRegistry? registry) {
    final visible = _selectingVideos && registry != null && _primaryActive;
    final selected = _selectedVideoRecords.entries.toList();
    return PopScope(
      canPop: !visible,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && visible) _clearVideoSelection();
      },
      child: Column(
        children: [
          Expanded(child: body),
          if (visible)
            SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: WowSelectionNavigation(
                child: WowSelectionBar(
                  previewKey: const ValueKey('ordered-video-capsule'),
                  closeKey: const ValueKey('ordered-video-close'),
                  capsuleKey: _videoCapsuleKey,
                  capsule: WowSelectionCards(
                    count: selected.length,
                    thumbnailBuilder: (_, index) =>
                        _orderedVideoPicture(registry, selected[index].value),
                  ),
                  previewLabel: ht('hSelectionSelectedCount', [
                    selected.length,
                  ]),
                  onOpenPreview: selected.isEmpty
                      ? null
                      : () => showRecordSelectionPreview(
                          context,
                          capsuleKey: _videoCapsuleKey,
                          items: selected,
                          title: (entry) => entry.value.label,
                          media: (entry) => _orderedVideoPicture(
                            registry,
                            entry.value,
                            cacheWidth: 480,
                          ),
                          onDeselect: (entry) {
                            final current = _selectedVideoRecords[entry.key];
                            if (current != null &&
                                _sameVideoTarget(current, entry.value)) {
                              setState(
                                () => _selectedVideoRecords.remove(entry.key),
                              );
                            }
                          },
                        ),
                  actions: const [],
                  primaryAction: FilledButton(
                    key: const ValueKey('ordered-video-save'),
                    onPressed: selected.isEmpty
                        ? null
                        : () => _reviewSelectedVideos(registry),
                    child: Text(ht('hVideoSaveCheckTitle')),
                  ),
                  onClear: _clearVideoSelection,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _reviewSelectedVideos(SourceRegistry registry) async {
    if (!identical(registry, _registry) ||
        _needsReload ||
        !_primaryActive ||
        !_primaryInteractive) {
      return;
    }
    if (_reconcileVideoSelection()) {
      setState(() {});
      showWowToast(context, ht('hLibraryBatchStale'), tone: WowToastTone.error);
      return;
    }
    if (_selectedVideoRecords.isEmpty) return;
    await showSourceVideoSave(
      context,
      registry,
      _selectedVideoRecords.values.toList(),
    );
  }

  Widget _orderedVideoPicture(
    SourceRegistry registry,
    SourceVideoSaveTarget target, {
    int cacheWidth = 84,
  }) {
    final record = _records.firstWhere(
      (record) => jsonMap(record['work'])['id'] == target.work.id,
      orElse: () => const {},
    );
    final asset = jsonMaps(jsonMap(record['work'])['assets']).firstOrNull;
    if (asset == null) return const Center(child: Icon(Icons.movie_outlined));
    return SourceImage(
      registry: registry,
      ref: AssetRef(target.work, '${asset['id']}', quality: 'thumbnail'),
      asset: asset,
      fit: BoxFit.cover,
      cacheWidth: cacheWidth,
    );
  }

  Widget _orderedRecord(SourceRegistry registry, Map<String, dynamic> record) {
    final card = GalleryOrderedRecord(
      registry,
      widget.instanceId,
      _description!,
      record,
      episodeDirectory: _episodeDirectory,
      onAction: (action) => _recordAction(record, action),
    );
    final target = _videoTarget(record);
    if (!_selectingVideos || target == null) return card;
    final key = '${record['id']}';
    final selected = _selectedVideoRecords.containsKey(key);
    final color = Theme.of(context).colorScheme.primary;
    void toggle() {
      if (!identical(registry, _registry) ||
          _videoSaveContext !=
              registry.browseSessionContext(widget.instanceId)) {
        _clearVideoSelection();
        return;
      }
      if (!selected &&
          _selectedVideoRecords.length >=
              SourceDownloadQueue.maxVideoSelectionBatchSize) {
        showWowToast(
          context,
          ht('hVideoSaveBatchLimit'),
          tone: WowToastTone.error,
        );
        return;
      }
      setState(() {
        if (selected) {
          _selectedVideoRecords.remove(key);
        } else {
          _selectedVideoRecords[key] = target;
        }
      });
    }

    return Semantics(
      key: ValueKey(('ordered-video-item', key)),
      selected: selected,
      label: target.label,
      button: true,
      child: InkWell(
        onTap: toggle,
        child: Stack(
          children: [
            ExcludeSemantics(child: IgnorePointer(child: card)),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : WowDesignTokens.fastMotion,
                  margin: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      WowDesignTokens.controlRadius,
                    ),
                    color: color.withValues(alpha: selected ? .16 : 0),
                    border: Border.all(
                      width: 2,
                      color: selected ? color : Colors.transparent,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _creatorSelectionChanged() {
    if (mounted) setState(() {});
  }

  List<Map<String, dynamic>> get _visibleCreators => _controls
      .applyLoaded(_creators, _filters)
      .map(
        (value) =>
            _registry!.gallery.entity(widget.instanceId, 'creator', value),
      )
      .where(
        (value) => !_registry!.gallery.creatorHidden(
          widget.instanceId,
          '${value['id']}',
        ),
      )
      .toList();
  @override
  bool get wantKeepAlive => widget.nested;
  bool _primaryActive = true, _primaryInteractive = true;
  bool _retainedPrimary = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wasActive = _primaryActive;
    _retainedPrimary = PrimaryPageScope.maybeOf(context) != null;
    _primaryActive = PrimaryPageScope.isActive(context);
    _primaryInteractive = PrimaryPageScope.canInteract(context);
    if (wasActive && !_primaryActive && _started) {
      unawaited(_saveNavigation().catchError(_errorMessage));
    }
    if (!wasActive && _primaryActive) {
      Future.microtask(() {
        if (!mounted || !_primaryActive) return;
        if (_needsReload) {
          _sessionChanged();
        } else if (!_loading &&
            !_isPersonalHub &&
            _declaredSurfaceId == null &&
            _session?.page(_pageKey, _sessionQuery)?.stale == true) {
          unawaited(_load());
        }
      });
    }
  }

  @override
  void deactivate() {
    _primaryActive = false;
    _primaryInteractive = false;
    super.deactivate();
  }

  final _positionKey = GlobalKey();
  double _lastOffset = 0;
  double _nestedOffset = 0;
  ({int generation, double offset})? _pendingScrollRestore;

  ScrollPosition? get _position {
    if (!widget.nested) return _scroll.hasClients ? _scroll.position : null;
    final context = _positionKey.currentContext;
    return context == null ? null : Scrollable.maybeOf(context)?.position;
  }

  void _applyPendingScrollRestore() {
    final restore = _pendingScrollRestore;
    if (restore == null) return;
    if (widget.nested || restore.generation != _navigationGeneration) {
      _pendingScrollRestore = null;
      return;
    }
    final position = _position;
    // A controller can attach before the new viewport's first layout.
    if (position == null || !position.hasContentDimensions) return;
    _pendingScrollRestore = null;
    final restoring = _restoring;
    _restoring = true;
    try {
      position.jumpTo(
        restore.offset.clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    } finally {
      _restoring = restoring;
    }
  }

  SourceRegistry? _registry;
  SourceSessionController? _session;
  int _sessionVersion = 0;
  bool _needsReload = false;
  String? _shownQuery;
  bool _failedMore = false;
  int? _timelineColumns;

  SourceEntryPresentation? get _entryPresentation =>
      _description?.capabilities.entryPresentation(_entry);

  bool get _useAlbumGrid {
    final preset = _entryPresentation?.layoutPreset;
    return _collections.isNotEmpty &&
        (preset == 'album_grid' ||
            (preset == 'directory_browser' &&
                _entryPresentation?.defaultView == 'grid'));
  }

  bool get _usePresetMediaTimeline {
    final preset = _entryPresentation?.layoutPreset;
    if (_visibleItems.isEmpty) return false;
    final registry = _registry;
    if (registry != null &&
        registry.gallery
            .displayOverrideKeys(widget.instanceId)
            .contains('layout')) {
      return false;
    }
    return preset == 'media_timeline' ||
        (preset == 'album_grid' && widget.parameters['collection'] != null);
  }

  bool get _useUserTimeline {
    final registry = _registry;
    if (registry == null || _visibleItems.isEmpty) return false;
    return registry.gallery.display(widget.instanceId)['layout'] == 'timeline';
  }

  bool get _useMediaTimeline => _usePresetMediaTimeline || _useUserTimeline;

  int get _baseTimelineColumns =>
      (_timelineColumns ?? _entryPresentation?.columns ?? 4).clamp(2, 5);

  int _resolvedTimelineColumns(BuildContext context) =>
      resolveTimelineColumns(context, _baseTimelineColumns);

  void _setTimelineColumns(int columns) {
    final clamped = columns.clamp(2, 5);
    if (_timelineColumns == clamped) return;
    setState(() => _timelineColumns = clamped);
  }

  void _cycleTimelineColumns() {
    final current = _baseTimelineColumns;
    final next = current >= 5 ? 3 : current + 1;
    _setTimelineColumns(next);
  }

  Map<String, dynamic>? _presetDisplayOverride(SourceRegistry registry) {
    final preset = _entryPresentation?.layoutPreset;
    if (preset != 'feed_post' && preset != 'editorial_masonry') return null;
    final overrides = registry.gallery.displayOverrideKeys(widget.instanceId);
    return resolveDeclarativeDisplayOverrides(
      _entryPresentation,
      currentDisplay: registry.gallery.display(widget.instanceId),
      userOverrideKeys: overrides,
    );
  }

  Map<String, dynamic> _requestParameters({bool more = false}) {
    final parameters = {...widget.parameters}
      ..remove('cursor')
      ..remove('instanceId')
      ..remove('destination')
      ..remove('section');
    for (final field in _allControls.leaves) {
      parameters.remove(field['key']);
    }
    if (_allControls.sorts.isNotEmpty) {
      parameters.remove('sort');
      parameters.remove('direction');
    }
    final filters = more ? _remoteFilters : _controls.remoteValues(_filters);
    return {
      ...parameters,
      'entry': _entry,
      'query': _activeQuery,
      'filters': filters,
      ...filters,
      if (more) 'cursor': _cursor,
    };
  }

  String get _sessionQuery =>
      SourceSessionController.queryKey(_operation, _requestParameters());

  void _sessionChanged() {
    if (!mounted || _session == null) return;
    if (_sessionVersion != _session!.version) {
      _sessionVersion = _session!.version;
      _needsReload = true;
      ++_entryGeneration;
      ++_generation;
      ++_navigationGeneration;
      _descriptionCancellation?.cancel();
      _cancellation?.cancel();
      setState(() {
        _clearResults();
        _description = null;
        _entryReady = false;
        _loading = false;
        _error =
            _session!.registry.accountAccessFailure(widget.instanceId) ??
            const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
      });
    } else if (_needsReload && _primaryActive) {
      _needsReload = false;
      unawaited(_start());
    }
  }

  void _clearResults() {
    _episodeDirectory = null;
    _selectingVideos = false;
    _videoSaveContext = null;
    _selectedVideoRecords.clear();
    _creatorSelection.reset(notify: false);
    _items = [];
    _previewContext = null;
    _creators = [];
    _comments = [];
    _rawRecords = [];
    _rawCollections = [];
    _rawTags = [];
    _creatorStrip = [];
    _rawSeries = {};
    _rawArticle = {};
    _warningSource = {};
    _cursor = null;
    _loadedPages = 0;
    _shownQuery = null;
  }

  String? _previewContext;
  GalleryEpisodeDirectory? _episodeDirectory;

  void _applySnapshot(SourceBrowseSnapshot page) {
    _previewContext = page.previewContext;
    final result = page.data;
    _items = jsonMaps(result['items']);
    _creators = jsonMaps(result['creators']);
    _comments = jsonMaps(result['comments']);
    _rawRecords = jsonMaps(result['records']);
    _episodeDirectory =
        PlaybackCapabilities(_description).operation(VideoFeature.episodes) ==
                _operation &&
            page.previewContext != null
        ? GalleryEpisodeDirectory(
            widget.instanceId,
            page.previewContext!,
            _rawRecords,
          )
        : null;
    _reconcileVideoSelection();
    _rawCollections = jsonMaps(result['collections']);
    _rawTags = jsonMaps(result['tags']);
    final incomingStrip = jsonMaps(result['creatorStrip']);
    if (incomingStrip.isNotEmpty) {
      _creatorStrip = incomingStrip;
      _retainedCreatorStrip = incomingStrip;
      _retainedCreatorStripKey = '$_destination|$_entry';
    } else if (_retainedCreatorStripKey == '$_destination|$_entry' &&
        _activeCreatorStripFilterKey() != null &&
        '${_filters[_activeCreatorStripFilterKey()] ?? ''}'.isNotEmpty) {
      _creatorStrip = _retainedCreatorStrip;
    } else {
      _creatorStrip = [];
    }
    _rawSeries = jsonMap(result['series']);
    _rawArticle = jsonMap(result['article']);
    _warningSource = {
      for (final key in [
        'warning',
        'warningKey',
        'warningArgs',
        'sourceWarning',
        'hostWarnings',
      ])
        if (result[key] != null) key: result[key],
    };
    _cursor = result['cursor'];
    _loadedPages = page.pages;
    _emptyPageFills = page.emptyPages;
    _error = page.error;
    _failedMore = page.failedMore;
    _shownQuery = page.query;
    _loading = false;
  }

  List<Map<String, dynamic>> get _records => _rawRecords
      .map((v) => _registry?.presentUi(widget.instanceId, v) ?? v)
      .toList();
  List<Map<String, dynamic>> get _tags => _rawTags
      .map((v) => _registry?.presentUi(widget.instanceId, v) ?? v)
      .toList();
  List<Map<String, dynamic>> get _collections => _rawCollections
      .map((v) => _registry?.presentUi(widget.instanceId, v) ?? v)
      .toList();
  Map<String, dynamic> get _series =>
      _registry?.presentUi(widget.instanceId, _rawSeries) ?? _rawSeries;
  Map<String, dynamic> get _article =>
      _registry?.presentUi(widget.instanceId, _rawArticle) ?? _rawArticle;
  SourceDescription? _description;
  SourceDescription? _publicDescription;
  SourceRegistry? _publicRegistry;
  String? _publicContext;

  String? _navigationContext(SourceRegistry registry) {
    final instance = registry.store.metadata(widget.instanceId);
    if (instance == null ||
        !instance.enabled ||
        !registry.packages.isEnabled(instance.pluginId)) {
      return null;
    }
    return jsonEncode([
      widget.instanceId,
      instance.pluginId,
      instance.configurationJson,
      registry.packages.activationContext(instance.pluginId),
      registry.uiLocale?.call(),
    ]);
  }

  SourceDescription? get _navigationDeclaration =>
      _publicRegistry != null &&
          _publicContext != null &&
          _publicContext == _navigationContext(_publicRegistry!)
      ? _publicDescription
      : null;

  void _openPublicDestination(SourceDestination tab, {String? entry}) {
    if (tab.kind == 'history') {
      context.push('${sourcePath(widget.instanceId)}/history');
      return;
    }
    context.go(
      Uri(
        path: sourcePath(widget.instanceId),
        queryParameters: {
          'destination': tab.id,
          'section': tab.section,
          if (entry != null) 'entry': entry,
        },
      ).toString(),
    );
  }

  List<SourceDestination> get _personalDestinations =>
      _description?.navigation.destinations
          .where(
            (d) =>
                (d.kind == 'browse' || d.kind == 'history') &&
                d.section == 'personal',
          )
          .toList() ??
      const <SourceDestination>[];

  bool get _isPersonalHub =>
      widget.operation == 'browse' &&
      !widget.nested &&
      !widget.personalSubpage &&
      _section == 'personal' &&
      widget.parameters['destination'] == null &&
      widget.parameters['entry'] == null &&
      '${widget.parameters['query'] ?? ''}'.trim().isEmpty &&
      _personalDestinations.length > 1;

  bool get _isSinglePersonalInline =>
      widget.operation == 'browse' &&
      !widget.nested &&
      !widget.personalSubpage &&
      _section == 'personal' &&
      _activeQuery.isEmpty &&
      _personalDestinations.length == 1;

  String? get _currentDestinationLabel => _description?.navigation.destinations
      .where((tab) => tab.id == _destination)
      .firstOrNull
      ?.label;

  void _openPersonalSubpage(SourceDestination destination) {
    if (destination.kind == 'history') {
      context.push('${sourcePath(widget.instanceId)}/history');
      return;
    }
    final registry = _registry;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SourceSessionHost(
          widget.instanceId,
          SourceBrowser(
            instanceId: widget.instanceId,
            parameters: {'section': 'personal', 'destination': destination.id},
            title: destination.label,
            showSourceName: false,
            personalSubpage: true,
            initialDescription: _description,
            initialContext: registry?.browseSessionContext(widget.instanceId),
          ),
        ),
      ),
    );
  }

  Future<void> _switchPersonalSubpage() async {
    final description = _description;
    final destinations = _personalDestinations;
    if (description == null || destinations.length <= 1) return;
    final picked = await showPersonalSubpageSwitcher(
      context,
      description: description,
      destinations: destinations,
      currentDestinationId: _destination,
    );
    if (!mounted || picked == null || picked.id == _destination) return;
    if (picked.kind == 'history') {
      context.push('${sourcePath(widget.instanceId)}/history');
      return;
    }
    await _selectDestination(picked);
  }

  Object? _error, _cursor;
  final _query = TextEditingController();
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _pageItems = [];
  List<Map<String, dynamic>> get _items => _pageItems;
  set _items(List<Map<String, dynamic>> items) {
    _pageItems = items;
    _projectionKey = _gridKey = null;
    _projected = const [];
    _grid = null;
  }

  Object? _projectionKey, _gridKey;
  List<Map<String, dynamic>> _projected = const [];
  SourceWorkSliver? _grid;
  List<Map<String, dynamic>> _creators = [],
      _rawCollections = [],
      _comments = [],
      _rawRecords = [],
      _rawTags = [],
      _creatorStrip = [],
      _retainedCreatorStrip = [];
  String? _retainedCreatorStripKey;
  Map<String, dynamic> _hostFilters = {};
  Map<String, dynamic> _filters = {}, _rawSeries = {}, _rawArticle = {};
  Map<String, dynamic> _remoteFilters = {};
  String? _entry, _destination;
  String? _configuredStartSurface;
  String _section = 'browse';
  Map<String, dynamic> _warningSource = {};
  String? get _warning =>
      _registry?.warningFor(widget.instanceId, _warningSource) ??
      _warningSource['warning'] as String?;
  String _activeQuery = '', _tagQuery = '';
  bool _watching = false;
  int _emptyPageFills = 0, _mutationVersion = 0;
  int get _emptyPageLimit =>
      (_description?.capabilities.browseSpecs
                      .where(
                        (s) =>
                            (s['operation'] ?? 'browse') == _operation &&
                            (s['entry'] == null || s['entry'] == _entry),
                      )
                      .firstOrNull?['emptyPageLimit']
                  as num? ??
              6)
          .toInt()
          .clamp(1, 6);
  bool _loading = true;
  bool _entryReady = true;
  bool _waitForUserScroll = false;
  bool _started = false;
  int _entryGeneration = 0;
  PluginCancellation? _descriptionCancellation;
  PluginCancellation? _cancellation;
  int _generation = 0;
  int _navigationGeneration = 0;
  int _loadedPages = 0;
  Timer? _filterDebounce;
  int _filterRevision = 0;
  bool _restoring = false;
  String get _operation {
    if (widget.operation != 'browse') return widget.operation;
    if (_activeQuery.isNotEmpty &&
        _description?.canOpenPage('search') == true &&
        _description!.search.targets.isNotEmpty) {
      return 'search';
    }
    return _description?.capabilities.entries
                .where((e) => e['id'] == _entry)
                .firstOrNull?['operation']
            as String? ??
        'browse';
  }

  BrowseControls get _allControls =>
      _description?.capabilities.controls(_operation, _entry) ??
      const BrowseControls();
  BrowseControls get _controls {
    final controls = _allControls;
    return controls.forValues(controls.normalize(_filters));
  }

  void _restoreSortPreference() {
    _filters = _registry!.gallery.restoreSortPreference(
      widget.instanceId,
      _allControls,
      _filters,
    );
  }

  String get _pageKey {
    final base = GalleryState.pageKey(_operation, _entry, {
      ...widget.parameters,
      'section': null,
      'destination': _destination,
    });
    if (!widget.nested) return base;
    final keys = widget.parameters.keys.toList()..sort();
    return jsonEncode([
      base,
      {for (final key in keys) key: widget.parameters[key]},
    ]);
  }

  void _galleryChanged() {
    if (!mounted) return;
    final mutation = _registry?.gallery.mutation(widget.instanceId) ?? const {};
    final version = mutation['version'] as int? ?? 0;
    if (version != _mutationVersion) {
      _mutationVersion = version;
    }
    setState(() {});
  }

  void _onScroll() {
    if (!_primaryInteractive) return;
    if (_creatorSelection.active || _creatorSelection.running) return;
    if (_waitForUserScroll) return;
    if ((_registry?.dataSaver() ?? false)) return;
    final position = _position;
    if (position != null &&
        position.hasContentDimensions &&
        !_restoring &&
        position.extentAfter < 700 &&
        !_loading &&
        _cursor != null &&
        _emptyPageFills < _emptyPageLimit &&
        _error == null) {
      final navigation = _navigationGeneration;
      void load() {
        if (mounted &&
            _primaryInteractive &&
            !_creatorSelection.active &&
            !_creatorSelection.running &&
            navigation == _navigationGeneration &&
            !_loading &&
            !_restoring &&
            _cursor != null) {
          unawaited(_load(more: true));
        }
      }

      if (WidgetsBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => load());
      } else {
        load();
      }
    }
  }

  void _errorMessage(Object error) {
    if (mounted) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  }

  void _changeHostFilter(String key, dynamic value) {
    setState(() {
      if (value == null) {
        _hostFilters.remove(key);
      } else {
        _hostFilters[key] = value;
      }
    });
    unawaited(_saveNavigation().catchError(_errorMessage));
  }

  void _restoreHostFilters(Map<String, dynamic> snapshot) {
    _hostFilters = jsonMap(snapshot['hostFilters']);
    // Legacy host conditions shared the plugin map. Migrate only unclaimed keys.
    final pluginKeys = _allControls.leaves.map((f) => f['key']).toSet();
    for (final key in HostBrowseControls.keys.where(
      (k) => !pluginKeys.contains(k),
    )) {
      if (_filters.containsKey(key) && !_hostFilters.containsKey(key)) {
        _hostFilters[key] = _filters[key];
      }
      _filters.remove(key);
    }
  }

  void _changeFilter(String key, dynamic value, {int? direction}) {
    final loaded = _controls.isLoadedChange(key, value);
    setState(() {
      if (direction != null) _transitionDirection = direction;
      if (!loaded &&
          key == 'sort' &&
          _description?.capabilities.queryLanguage == 'q') {
        _activeQuery = queryAfterSortChange(
          _activeQuery,
          _description?.capabilities.queryLanguage,
        );
        _query.text = _activeQuery;
      }
      if (value == null) {
        _filters.remove(key);
      } else {
        _filters[key] = value;
      }
      if (key != 'sort') _restoreSortPreference();
    });
    if (key == 'sort') {
      unawaited(
        _registry!.gallery
            .rememberSortPreference(widget.instanceId, _allControls, _filters)
            .catchError(_errorMessage),
      );
    }
    if (!loaded) {
      _filterDebounce?.cancel();
      _cancellation?.cancel();
      ++_navigationGeneration;
      _restoring = false;
      ++_generation;
      final field = _allControls.leaves
          .where((f) => f['key'] == key)
          .firstOrNull;
      final text = const [
        'text',
        'multiline',
        'number',
        'tags',
      ].contains(field?['type'] ?? (field == null ? '' : 'text'));
      _filterDebounce = Timer(
        text ? const Duration(milliseconds: 350) : Duration.zero,
        () => _load(),
      );
    }
    unawaited(_saveNavigation().catchError(_errorMessage));
  }

  Future<void> _selectEntry(String entry, {int? direction}) async {
    if (_entry == entry) return;
    final entryIds = _description?.navigation.destinations
        .where((tab) => tab.id == _destination)
        .firstOrNull
        ?.entries;
    final computedDirection =
        direction ??
        (() {
          if (entryIds == null || _entry == null) return 0;
          final oldIdx = entryIds.indexOf(_entry!);
          final newIdx = entryIds.indexOf(entry);
          if (oldIdx < 0 || newIdx < 0) return 0;
          return (newIdx - oldIdx).sign;
        })();
    _transitionDirection = computedDirection;
    final generation = ++_navigationGeneration;
    _creatorSelection.reset();
    _waitForUserScroll = false;
    await _saveNavigation();
    if (!mounted || generation != _navigationGeneration) return;
    _entry = entry;
    _configuredStartSurface = null;
    _activeQuery = '';
    final saved = _registry!.gallery.page(widget.instanceId, _pageKey);
    _query.text = '${saved['query'] ?? ''}';
    _activeQuery = _query.text.trim();
    _filters = jsonMap(saved['filters']);
    _restoreSortPreference();
    await _restore(saved, generation);
  }

  @override
  void initState() {
    super.initState();
    _creatorSelection.addListener(_creatorSelectionChanged);
    _scroll.addListener(_onScroll);
    unawaited(_start());
  }

  Future<void> _start() async {
    _creatorSelection.reset(notify: false);
    final firstEntry = !_started || !_entryReady;
    _started = true;
    final entryGeneration = ++_entryGeneration;
    _descriptionCancellation?.cancel();
    final descriptionCancellation = PluginCancellation();
    _descriptionCancellation = descriptionCancellation;
    final navigationGeneration = ++_navigationGeneration;
    ++_generation;
    _cancellation?.cancel();
    _registry?.gallery.presentation.removeListener(_galleryChanged);
    setState(() {
      _loading = true;
      _error = null;
      _description = null;
      _publicDescription = null;
      _publicRegistry = null;
      _registry = null;
      _clearResults();
    });
    try {
      final registry = await ref.read(sourceRegistryProvider.future);
      final session = await ref.read(
        sourceSessionProvider(widget.instanceId).future,
      );
      if (!mounted || navigationGeneration != _navigationGeneration) return;
      _session?.removeListener(_sessionChanged);
      _session = session;
      _sessionVersion = session.version;
      _needsReload = false;
      session.addListener(_sessionChanged);
      final instance = registry.store.find(widget.instanceId);
      final account = registry.accountVersion(widget.instanceId);
      final prepared =
          firstEntry &&
              widget.initialDescription != null &&
              widget.initialContext ==
                  registry.browseSessionContext(widget.instanceId)
          ? widget.initialDescription!
          : await registry.specification(
              widget.instanceId,
              cancellation: descriptionCancellation,
            );
      if (!mounted || navigationGeneration != _navigationGeneration) return;
      _publicRegistry = registry;
      _publicContext = _navigationContext(registry);
      _publicDescription = prepared;
      final eager = prepared.performance.eagerEntryPresentation;
      final description =
          registry.cachedDescription(widget.instanceId) ??
          (eager
              ? prepared
              : await registry.descriptionFor(
                  widget.instanceId,
                  cancellation: descriptionCancellation,
                ));
      if (!mounted || navigationGeneration != _navigationGeneration) {
        return;
      }
      if (account != registry.accountVersion(widget.instanceId)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      _registry?.capabilityPolicies.removeListener(_onPolicyChanged);
      _registry?.tabBars.removeListener(_onTabBarsChanged);
      _registry = registry;
      _seenPolicyRevision = registry.capabilityPolicies.revision(
        widget.instanceId,
      );
      registry.capabilityPolicies.addListener(_onPolicyChanged);
      registry.tabBars.addListener(_onTabBarsChanged);
      _mutationVersion =
          registry.gallery.mutation(widget.instanceId)['version'] as int? ?? 0;
      registry.gallery.presentation.addListener(_galleryChanged);
      _description = description;
      _entryReady = !eager;
      final entries = description.capabilities.entries;
      final tabs = description.navigation.destinations
          .where((tab) => tab.kind == 'browse')
          .where(
            (tab) =>
                widget.parameters['section'] == null ||
                tab.section == widget.parameters['section'],
          )
          .toList();
      final explicitEntry = tabs
          .where((tab) => tab.entries.contains(widget.parameters['entry']))
          .firstOrNull
          ?.id;
      final isDefaultRoot =
          widget.operation == 'browse' &&
          widget.parameters['destination'] == null &&
          widget.parameters['entry'] == null &&
          widget.parameters['collection'] == null;
      final startHome = isDefaultRoot
          ? resolveStartHome(
              description,
              SourceStartHomeConfig.fromInstanceConfig(instance.config),
            )
          : const ResolvedStartHome();
      final configuredStart = startHome.destinationId;
      final validConfiguredStart =
          configuredStart != null &&
              configuredStart.isNotEmpty &&
              tabs.any((tab) => tab.id == configuredStart)
          ? configuredStart
          : null;
      _configuredStartSurface = startHome.surfaceId;
      final savedDestination =
          widget.parameters['destination'] ??
          explicitEntry ??
          (widget.parameters['section'] == null
              ? null
              : jsonMap(
                  instance.navigation['sectionDestinations'],
                )[widget.parameters['section']]) ??
          validConfiguredStart ??
          description.navigation.startDestination ??
          instance.navigation['destination'];
      if (description.navigation.startDestination != null) {
        final oldTab =
            tabs
                .where((t) => t.id == instance.navigation['destination'])
                .firstOrNull ??
            tabs
                .where((t) => t.entries.contains(instance.navigation['entry']))
                .firstOrNull;
        final oldSections = jsonMap(instance.navigation['sections']);
        if (oldTab != null && !oldSections.containsKey(oldTab.id)) {
          await registry.gallery.updateNavigation(
            widget.instanceId,
            (navigation) => {
              ...navigation,
              'sections': {
                ...jsonMap(navigation['sections']),
                oldTab.id: {
                  for (final key in [
                    'entry',
                    'query',
                    'filters',
                    'loadedPages',
                    'offset',
                  ])
                    if (instance.navigation.containsKey(key))
                      key: instance.navigation[key],
                },
              },
            },
          );
        }
      }
      if (!mounted || navigationGeneration != _navigationGeneration) return;
      descriptionCancellation.check();
      if (account != registry.accountVersion(widget.instanceId)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      _destination =
          tabs.where((tab) => tab.id == savedDestination).firstOrNull?.id ??
          tabs
              .where(
                (tab) => tab.entries.contains(
                  widget.parameters['entry'] ?? instance.navigation['entry'],
                ),
              )
              .firstOrNull
              ?.id ??
          tabs.firstOrNull?.id;
      final section = jsonMap(
        jsonMap(instance.navigation['sections'])[_destination],
      );
      final previousTab = tabs
          .where((tab) => tab.id == _destination)
          .firstOrNull;
      _section =
          previousTab?.section ?? '${widget.parameters['section'] ?? 'browse'}';
      final restoreLegacy =
          previousTab?.entries.contains(instance.navigation['entry']) == true &&
          (instance.navigation['destination'] == null ||
              instance.navigation['destination'] == _destination);
      final restored = section.isNotEmpty
          ? section
          : restoreLegacy
          ? instance.navigation
          : <String, dynamic>{};
      final saved =
          '${widget.parameters['entry'] ?? startHome.entryId ?? restored['entry'] ?? ''}';
      final allowedEntries =
          tabs.where((tab) => tab.id == _destination).firstOrNull?.entries ??
          entries.map((e) => '${e['id']}').toList();
      _entry = allowedEntries.contains(saved)
          ? saved
          : allowedEntries.firstOrNull;
      // A personal root is not its first child. Never hydrate a saved child
      // query or issue the child page's network read for the overview.
      if ((_entry == null && _configuredStartSurface == null) ||
          _isPersonalHub) {
        if (eager) {
          unawaited(
            _finishEntryDescription(
              registry,
              entryGeneration,
              account,
              descriptionCancellation,
            ),
          );
        }
        setState(() {
          _clearResults();
          _loading = false;
        });
        return;
      }
      _query.text =
          '${widget.parameters['query'] ?? (widget.operation == 'browse' && widget.parameters['collection'] == null ? restored['query'] : '') ?? ''}';
      _activeQuery = _query.text.trim();
      final page = registry.gallery.page(widget.instanceId, _pageKey);
      if (page.isNotEmpty) {
        _query.text = '${widget.parameters['query'] ?? page['query'] ?? ''}';
      }
      _activeQuery = _query.text.trim();
      _filters = {
        ...jsonMap(
          (page.isNotEmpty
              ? page
              : widget.operation == 'browse' &&
                    widget.parameters['collection'] == null
              ? restored
              : <String, dynamic>{})['filters'],
        ),
        for (final field in _allControls.leaves)
          if (widget.parameters.containsKey(field['key']))
            '${field['key']}': widget.parameters[field['key']],
      };
      _restoreSortPreference();
      final snapshot = page.isNotEmpty
          ? page
          : widget.operation == 'browse'
          ? restored
          : <String, dynamic>{};
      final fresh =
          firstEntry &&
          !widget.nested &&
          widget.operation == 'browse' &&
          (widget.parameters.isEmpty || widget.defaultEntry) &&
          description.performance.freshStartEntries.contains(_entry);
      _waitForUserScroll = fresh;
      setState(() {});
      if (eager) {
        unawaited(
          _finishEntryDescription(
            registry,
            entryGeneration,
            account,
            descriptionCancellation,
          ),
        );
      }
      await _restore(
        fresh ? {...snapshot, 'loadedPages': 1, 'offset': 0} : snapshot,
        navigationGeneration,
      );
    } catch (error) {
      if (mounted && navigationGeneration == _navigationGeneration) {
        setState(() {
          _error = error;
          _loading = false;
        });
      }
    }
  }

  Future<void> _finishEntryDescription(
    SourceRegistry registry,
    int generation,
    int account,
    PluginCancellation cancellation,
  ) async {
    try {
      final description = await registry.descriptionFor(
        widget.instanceId,
        cancellation: cancellation,
      );
      if (!mounted || generation != _entryGeneration) return;
      if (account != registry.accountVersion(widget.instanceId)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      setState(() {
        _description = description;
        _entryReady = true;
      });
    } catch (error) {
      if (!mounted || generation != _entryGeneration) return;
      _cancellation?.cancel();
      ++_generation;
      ++_navigationGeneration;
      setState(() {
        _error = error;
        _loading = false;
        _entryReady = false;
        _items = [];
        _creators = [];
        _comments = [];
        _cursor = null;
        _rawRecords = [];
        _rawTags = [];
        _rawCollections = [];
      });
    }
  }

  Future<void> _restore(
    Map<String, dynamic> snapshot,
    int navigationGeneration,
  ) async {
    // A session may finish its old column in the background, but its former
    // UI waiter cannot submit into this column, including on a cache hit.
    ++_generation;
    _cancellation?.cancel();
    _cancellation = null;
    _inFlight = null;
    _filterDebounce?.cancel();
    // renderSurface owns the data. Do not also start a hidden browse request.
    if (_declaredSurfaceId != null) {
      setState(() {
        _clearResults();
        _restoring = false;
        _loading = false;
      });
      return;
    }
    _restoreHostFilters(snapshot);
    _nestedOffset = 0;
    _restoring = true;
    final cached = _session?.page(_pageKey, _sessionQuery);
    if (cached != null && cached.loaded) {
      _remoteFilters = _controls.remoteValues(_filters);
      setState(() => _applySnapshot(cached));
      snapshot = {...snapshot, ...cached.navigation};
    }
    final pending = _session?.pending(_pageKey, _sessionQuery);
    if (pending != null) {
      try {
        final page = await pending;
        if (!mounted || navigationGeneration != _navigationGeneration) return;
        setState(() => _applySnapshot(page));
        snapshot = {...snapshot, ...page.navigation};
      } catch (error) {
        if (!mounted || navigationGeneration != _navigationGeneration) return;
        setState(() {
          if (cached != null) _applySnapshot(cached);
          _error = error;
          _loading = false;
        });
      }
    } else if (cached == null || !cached.loaded || cached.stale) {
      await _load(restoring: true);
      if (_error == null) snapshot = {...snapshot, 'offset': 0};
    }
    if (!mounted || navigationGeneration != _navigationGeneration) return;
    if (widget.nested) setState(() => _restoring = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || navigationGeneration != _navigationGeneration) return;
      final position = _position;
      // NestedScrollView restores each inner list through PageStorage. Jumping
      // its shared coordinator would collapse the cover and reset other tabs.
      if (!widget.nested) {
        _pendingScrollRestore = (
          generation: navigationGeneration,
          offset: (snapshot['offset'] as num?)?.toDouble() ?? 0,
        );
        _applyPendingScrollRestore();
      }
      if (position != null && widget.nested) {
        setState(
          () => _nestedOffset = (snapshot['offset'] as num?)?.toDouble() ?? 0,
        );
      }
      _restoring = false;
      // Restoring an entry does not itself request another page.
      if (cached == null &&
          _items.isEmpty &&
          _creators.isEmpty &&
          _rawRecords.isEmpty &&
          _rawTags.isEmpty &&
          _rawCollections.isEmpty) {
        _onScroll();
      }
    });
  }

  Future<void>? _inFlight;
  Future<void> _load({bool more = false, bool restoring = false}) {
    if (more && _inFlight != null) return _inFlight!;
    final request =
        _registry?.diagnostics.runInteraction(
          () => _loadPage(more: more, restoring: restoring),
        ) ??
        _loadPage(more: more, restoring: restoring);
    _inFlight = request;
    request.whenComplete(() {
      if (identical(_inFlight, request)) _inFlight = null;
    });
    return request;
  }

  Future<void> _loadPage({bool more = false, bool restoring = false}) async {
    if (more) _waitForUserScroll = false;
    if (more && _loading) return;
    final registry = _registry;
    if (registry == null) {
      return;
    }
    if (_description?.capabilities.supports(_operation) != true) {
      setState(() {
        _clearResults();
        _loading = false;
        _error = const PluginExecutionException(
          '来源当前不支持此操作',
          code: 'unsupported',
        );
      });
      return;
    }
    if (!more) {
      _creatorSelection.reset(notify: false);
      if (!restoring) {
        ++_navigationGeneration;
        _restoring = false;
      }
      _emptyPageFills = 0;
      _filterDebounce?.cancel();
      _cancellation?.cancel();
    }
    final cancellation = PluginCancellation();
    _cancellation = cancellation;
    final generation = ++_generation;
    final query = _sessionQuery;
    final sameQuery = _shownQuery == query;
    setState(() {
      _loading = true;
      _error = null;
      if (!more && !sameQuery) _clearResults();
    });
    final op = _operation;
    final knownVisible = more
        ? _visibleItems.map((v) => '${v['id']}').toSet()
        : <String>{};
    if (!more) _remoteFilters = _controls.remoteValues(_filters);
    try {
      if (!_description!.canOpenPage(op)) {
        throw const PluginExecutionException('来源不支持此页面', code: 'unsupported');
      }
      final page = await cancellation.wait(
        _session!.load(
          _pageKey,
          op,
          _requestParameters(more: more),
          more: more,
          primary:
              widget.operation == 'browse' &&
              widget.parameters['id'] == null &&
              widget.parameters['collection'] == null &&
              widget.parameters['tag'] == null,
          refreshOn: _description!.capabilities
              .refreshOperations(op, _entry)
              .toSet(),
        ),
      );
      final result = page.lastPage;
      if (!mounted || generation != _generation) {
        return;
      }
      setState(() => _applySnapshot(page));
      if (!more && !restoring) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || generation != _generation) return;
          final position = _position;
          if (position != null && position.hasContentDimensions) {
            position.jumpTo(position.minScrollExtent);
          }
        });
      }
      final pageEmpty =
          !_visibleItems.any((v) => !knownVisible.contains('${v['id']}')) &&
          jsonMaps(result['creators']).isEmpty &&
          jsonMaps(result['records']).isEmpty &&
          jsonMaps(result['tags']).isEmpty &&
          jsonMaps(result['collections']).isEmpty;
      _emptyPageFills = pageEmpty ? _emptyPageFills + 1 : 0;
      page.emptyPages = _emptyPageFills;
      if (!(_registry?.dataSaver() ?? false) &&
          !_waitForUserScroll &&
          !_restoring &&
          _cursor != null &&
          _visibleItems.isEmpty &&
          _creators.isEmpty &&
          _rawRecords.isEmpty &&
          _rawTags.isEmpty &&
          _rawCollections.isEmpty &&
          _emptyPageFills < _emptyPageLimit) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              generation == _generation &&
              !_loading &&
              !(_registry?.dataSaver() ?? false)) {
            unawaited(_load(more: true));
          }
        });
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _error =
              error is PluginExecutionException && error.code == 'cancelled'
              ? null
              : error;
          _failedMore = more;
          _loading = false;
        });
      }
    }
  }

  Iterable<SourceWork> Function() _sequenceWorks() {
    final navigation = _navigationGeneration;
    final instance = widget.instanceId;
    return () =>
        mounted &&
            navigation == _navigationGeneration &&
            instance == widget.instanceId
        ? _visibleItems.map((item) => SourceWork.fromJson(instance, item))
        : const <SourceWork>[];
  }

  Future<List<WorkRef>> Function() _sequenceLoader() {
    final navigation = _navigationGeneration;
    final known = _visibleItems.map((v) => '${v['id']}').toSet();
    List<WorkRef> collect() => [
      for (final item in _visibleItems)
        if (known.add('${item['id']}'))
          WorkRef(widget.instanceId, '${item['id']}'),
    ];
    return () async {
      if (!mounted || navigation != _navigationGeneration) {
        throw FormatException(
          ht('hBrowsingConditionsHaveChangedReturnToThe331'),
        );
      }
      final existing = collect();
      if (existing.isNotEmpty) return existing;
      for (
        var pages = 0;
        pages < _emptyPageLimit &&
            _cursor != null &&
            _emptyPageFills < _emptyPageLimit;
        pages++
      ) {
        final previousCursor = jsonEncode(_cursor);
        await _load(more: true);
        if (!mounted || navigation != _navigationGeneration) {
          throw FormatException(ht('hBrowsingConditionsHaveChanged330'));
        }
        if (_error != null) throw _error!;
        final added = collect();
        if (added.isNotEmpty) return added;
        if (_cursor != null && jsonEncode(_cursor) == previousCursor) {
          throw FormatException(
            ht('hTheSourceReturnedARepeatedPageRefresh305'),
          );
        }
      }
      return [];
    };
  }

  GalleryContinuation _continuation() => GalleryContinuation(
    _error != null
        ? GalleryContinuationState.failed
        : _cursor == null
        ? GalleryContinuationState.ended
        : _emptyPageFills >= _emptyPageLimit
        ? GalleryContinuationState.paused
        : GalleryContinuationState.ready,
    error: _error,
  );

  Iterable<WorkRef> Function() _loadedSequenceRefs() {
    final navigation = _navigationGeneration;
    return () => !mounted || navigation != _navigationGeneration
        ? const []
        : _visibleItems.map((v) => WorkRef(widget.instanceId, '${v['id']}'));
  }

  Future<void> Function() _sequenceResume() {
    final navigation = _navigationGeneration;
    return () async {
      if (!mounted || navigation != _navigationGeneration) {
        throw FormatException(
          ht('hBrowsingConditionsHaveChangedReturnToThe331'),
        );
      }
      final more = _error != null ? _failedMore : _cursor != null;
      setState(() => _emptyPageFills = 0);
      final page = _session?.page(_pageKey, _sessionQuery);
      if (page != null) page.emptyPages = 0;
      // Retrying the same first page keeps the reader's navigation context.
      await _load(more: more, restoring: !more);
      if (!mounted || _navigationGeneration != navigation) {
        throw FormatException(
          ht('hBrowsingConditionsHaveChangedReturnToThe331'),
        );
      }
      if (_error != null) throw _error!;
    };
  }

  Widget _options() {
    final isWorkPage =
        _items.isNotEmpty ||
        _operation == 'series' ||
        _description?.isWorkPage(_operation, {'entry': _entry}) == true;
    final hasVisibleSourceFilters = _controls.filters.any((f) {
      if (f['hidden'] == true) return false;
      if (f['type'] == 'group') {
        return BrowseControls.leafFields(
          jsonMaps(f['children']),
        ).any((leaf) => leaf['hidden'] != true);
      }
      return true;
    });
    final hasFilters = hasVisibleSourceFilters || isWorkPage;
    final hasSorts = _controls.sorts.isNotEmpty;
    final activeFilterCount = {..._filters, ..._hostFilters}.entries
        .where(
          (e) =>
              e.key != 'sort' &&
              e.value != null &&
              e.value != false &&
              e.value != '',
        )
        .length;
    final applicableDisplaySections = isWorkPage
        ? const [
            GalleryDisplaySection.layout,
            GalleryDisplaySection.cards,
            GalleryDisplaySection.preview,
            GalleryDisplaySection.quality,
          ]
        : const [GalleryDisplaySection.layout, GalleryDisplaySection.cards];

    return GalleryOptionsButton.declarative(
      spec: GalleryOptionsSpec(
        active: activeFilterCount > 0,
        sections: [
          if (hasFilters)
            GalleryOptionsSectionSpec(
              id: 'filter',
              label: ht('rFilter404'),
              icon: Icons.filter_alt_outlined,
              badgeCount: activeFilterCount,
              builder: (context, refresh) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GalleryScopedConditionSummary(
                    fields: _controls.filters,
                    values: _controls.normalize(_filters),
                    hostValues: _hostFilters,
                    onChanged: (key, value) {
                      _changeFilter(key, value);
                      refresh();
                    },
                    onHostChanged: (key, value) {
                      _changeHostFilter(key, value);
                      refresh();
                    },
                  ),
                  GalleryScopedFields(
                    key: ValueKey(_filterRevision),
                    fields: _controls.filters,
                    values: _controls.normalize(_filters),
                    onChanged: (key, value) {
                      _changeFilter(key, value);
                      refresh();
                    },
                    hostValues: _hostFilters,
                    onHostChanged: isWorkPage
                        ? (key, value) {
                            _changeHostFilter(key, value);
                            refresh();
                          }
                        : null,
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () {
                        final pending = _filterDebounce?.isActive == true;
                        _filterDebounce?.cancel();
                        final oldRemote = jsonEncode(_remoteFilters);
                        setState(() {
                          _filters = {
                            if (_filters.containsKey('sort'))
                              'sort': _filters['sort'],
                          };
                          _hostFilters.clear();
                          _filterRevision++;
                        });
                        if (pending ||
                            oldRemote !=
                                jsonEncode(
                                  _allControls.remoteValues(_filters),
                                )) {
                          _load();
                        }
                        unawaited(_saveNavigation().catchError(_errorMessage));
                        refresh();
                      },
                      icon: const Icon(Icons.restart_alt_rounded, size: 17),
                      label: Text(ht('hBrowseResetFilters')),
                    ),
                  ),
                ],
              ),
            ),
          if (hasSorts)
            GalleryOptionsSectionSpec(
              id: 'sort',
              label: ht('rSort333'),
              icon: Icons.swap_vert_rounded,
              builder: (context, refresh) {
                final scheme = Theme.of(context).colorScheme;
                return WowOptionSectionCard(
                  title: ht('rSort333'),
                  icon: Icons.swap_vert_rounded,
                  action: TextButton(
                    onPressed: () {
                      _changeFilter('sort', _allControls.defaults['sort']);
                      refresh();
                    },
                    child: Text(ht('hBrowseResetSort')),
                  ),
                  child: Column(
                    children: [
                      for (final sort in _controls.sorts)
                        Builder(
                          builder: (_) {
                            final currentSort =
                                _filters['sort'] ?? _controls.defaults['sort'];
                            final isSelected =
                                currentSort == sort['value'] ||
                                (sort['reverse'] != null &&
                                    currentSort == sort['reverse']);
                            return ListTile(
                              dense: true,
                              selected: isSelected,
                              selectedTileColor: scheme.primary.withValues(
                                alpha: 0.08,
                              ),
                              title: Text(
                                '${sort['label']}',
                                style: isSelected
                                    ? const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      )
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
                                      _filters['sort'] == sort['reverse']
                                          ? Icons.arrow_upward_rounded
                                          : Icons.arrow_downward_rounded,
                                      color: isSelected ? scheme.primary : null,
                                    ),
                              onTap: () {
                                _changeFilter(
                                  'sort',
                                  currentSort == sort['value'] &&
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
                );
              },
            ),
          GalleryOptionsSectionSpec(
            id: 'display',
            label: ht('rDisplay566'),
            icon: Icons.palette_outlined,
            builder: (context, refresh) => GalleryBrowseDisplay(
              _registry!,
              widget.instanceId,
              qualities: _description?.mediaQualities,
              sections: applicableDisplaySections,
            ),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> get _visibleItems {
    if (_items.isEmpty) return const [];
    final registry = _registry!;
    // Snapshot rows are replaced together. Keep callbacks live so a viewer
    // and the selection host see later pages and newly hidden rows.
    final key = (
      registry,
      widget.instanceId,
      _description,
      _entry,
      _operation,
      jsonEncode([_filters, _hostFilters]),
      registry.sourceVisibilityRevision,
      registry.gallery.workVisibilityKey(widget.instanceId),
    );
    if (_projectionKey != key) {
      _projected = _filterItems(registry);
      _projectionKey = key;
    }
    return _projected;
  }

  List<Map<String, dynamic>> _filterItems(SourceRegistry registry) {
    final hideAi = _hostFilters['localAi'] == true;
    final animationFilter = _hostFilters['localAnimation'];
    return _controls.applyLoaded(
      _items.where((item) {
        final work = registry.gallery.forDisplay(
          SourceWork.fromJson(widget.instanceId, item),
        );
        if (registry.hidden(work) || (hideAi && work.isAiGenerated)) {
          return false;
        }
        if (animationFilter != 'only' && animationFilter != 'exclude') {
          return true;
        }
        final animated =
            work.type == 'ugoira' ||
            work.type == 'animation' ||
            jsonMap(work.data['animation']).isNotEmpty ||
            work.assets.any((asset) {
              final media = SourceMediaItem.fromJson(asset);
              return media.kind == SourceMediaKind.animatedImage ||
                  media.kind == SourceMediaKind.frameAnimation ||
                  media.data['loop'] == true;
            });
        return animated == (animationFilter == 'only');
      }).toList(),
      _filters,
    );
  }

  SourceWorkSliver _workGrid(SourceRegistry registry) {
    final items = _visibleItems;
    final display = _presetDisplayOverride(registry);
    final key = (
      registry,
      widget.instanceId,
      items,
      _previewContext,
      _navigationGeneration,
      jsonEncode(display),
    );
    if (_grid != null && _gridKey == key) return _grid!;
    _gridKey = key;
    return _grid = SourceWorkSliver(
      registry,
      widget.instanceId,
      items,
      displayOverride: display,
      previewContext: _previewContext,
      loadMore: _sequenceLoader(),
      hasMore: () => _cursor != null,
      continuation: _continuation,
      resume: _sequenceResume(),
      loadedRefs: _loadedSequenceRefs(),
      loadedWorks: _sequenceWorks(),
      isAllowed: (ref) =>
          mounted && _visibleItems.any((item) => '${item['id']}' == ref.id),
    );
  }

  String? _activeCreatorStripFilterKey() => creatorFilterKey(_controls);
  bool get _filterTags =>
      _description?.filterTagsLocally(_entry, _operation) == true;
  VoidCallback? _tagTap(Map<String, dynamic> tag) {
    final target = _description?.tagDestination(
      '${tag['name'] ?? ''}',
      entry: _entry,
      operation: _operation,
      filters: _controls.normalize(_filters),
    );
    if (target == null) return null;
    return () => context.push(
      target.operation == 'browse'
          ? Uri(
              path: sourcePath(widget.instanceId),
              queryParameters: {
                for (final e in target.parameters.entries) e.key: '${e.value}',
              },
            ).toString()
          : browsePath(widget.instanceId, target.operation, target.parameters),
    );
  }

  SourceBrowseTarget? _collection(Map<String, dynamic> collection) =>
      _description?.collectionDestination(
        collection,
        entry: _entry,
        filters: _controls.normalize(_filters),
      );

  void _openCollection(Map<String, dynamic> collection) {
    final target = _collection(collection);
    if (target == null) return;
    _open(
      target.operation,
      target.parameters,
      '${collection['name'] ?? collection['title'] ?? collection['id']}',
    );
  }

  void _onTabBarsChanged() {
    if (mounted) setState(() {});
  }

  void _onPolicyChanged() {
    final registry = _registry;
    if (!mounted || registry == null) return;
    final nextRev = registry.capabilityPolicies.revision(widget.instanceId);
    if (nextRev == _seenPolicyRevision) return;
    _seenPolicyRevision = nextRev;
    unawaited(_refreshAfterPolicyChange());
  }

  Future<void> _refreshAfterPolicyChange() async {
    final registry = _registry;
    if (!mounted || registry == null) return;
    try {
      final nextDescription = await registry.specification(widget.instanceId);
      if (!mounted) return;
      final browseDests = nextDescription.navigation.destinations
          .where((d) => d.kind == 'browse' && d.section == _section)
          .toList();
      final activeDest =
          browseDests.where((d) => d.id == _destination).firstOrNull ??
          browseDests.firstOrNull;
      final nextEntry =
          activeDest != null && activeDest.entries.contains(_entry)
          ? _entry
          : activeDest?.entries.firstOrNull;
      final changedTarget =
          activeDest?.id != _destination || nextEntry != _entry;
      setState(() {
        _description = nextDescription;
        _subChromeCollapsed = false;
        _subChromeScrollTravel = 0;
      });
      if (changedTarget && activeDest != null) {
        if (activeDest.id != _destination) {
          await _selectDestination(activeDest);
        } else if (nextEntry != null) {
          await _selectEntry(nextEntry, direction: 0);
        }
      }
    } catch (_) {
      // Keep the current description if policy refresh fails transiently.
    }
  }

  Future<void> _openPartitionManager(
    BuildContext context, {
    required _PartitionManageScope scope,
  }) async {
    final registry = _registry;
    if (registry == null || _description == null) return;
    final raw =
        registry.cachedRawDescription(widget.instanceId) ?? _description!;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final sectionDestinations = raw.navigation.destinations
        .where((d) => d.kind == 'browse' && d.section == _section)
        .toList();
    final targetDestinations = scope == _PartitionManageScope.destinations
        ? sectionDestinations
        : sectionDestinations.where((d) => d.id == _destination).toList();
    final allSectionEntryIds = <String>{
      for (final d in sectionDestinations) ...d.entries,
    };
    final entryLabels = <String, String>{
      for (final entry in raw.capabilities.entries)
        if ('${entry['id'] ?? ''}'.isNotEmpty)
          '${entry['id']}': '${entry['label'] ?? entry['id']}',
    };

    await showWowActionSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final policy = registry.capabilityPolicies.policyFor(
            widget.instanceId,
          );
          final disabledEntries = policy.disabledEntries;
          final enabledSectionCount = allSectionEntryIds
              .where((id) => !disabledEntries.contains(id))
              .length;
          final hasHiddenInScope = targetDestinations.any(
            (d) => d.entries.any(disabledEntries.contains),
          );

          Future<void> toggleEntry(String entryId, bool enabled) async {
            if (!enabled && enabledSectionCount <= 1) {
              showWowToast(
                sheetContext,
                isZh ? '至少保留一个可见分区' : 'Keep at least one visible section',
              );
              return;
            }
            await registry.capabilityPolicies.setEntryEnabled(
              widget.instanceId,
              entryId,
              enabled,
            );
            if (!sheetContext.mounted) return;
            setSheetState(() {});
          }

          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            scope == _PartitionManageScope.destinations
                                ? (isZh ? '管理频道与分区' : 'Manage sections')
                                : (isZh ? '管理当前子栏目' : 'Manage sub-sections'),
                            style: Theme.of(sheetContext).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (hasHiddenInScope)
                          TextButton(
                            key: const ValueKey('partition-manager-restore'),
                            onPressed: () async {
                              final nextDisabled = {...disabledEntries};
                              for (final d in targetDestinations) {
                                nextDisabled.removeAll(d.entries);
                              }
                              await registry.capabilityPolicies.setPolicy(
                                widget.instanceId,
                                policy.copyWith(disabledEntries: nextDisabled),
                              );
                              await registry.tabBars.resetScope(
                                widget.instanceId,
                                SourceTabBarStore.browseDestinationsScope(
                                  _section,
                                ),
                              );
                              for (final d in targetDestinations) {
                                await registry.tabBars.resetScope(
                                  widget.instanceId,
                                  SourceTabBarStore.browseEntriesScope(d.id),
                                );
                              }
                              if (!sheetContext.mounted) return;
                              setSheetState(() {});
                            },
                            child: Text(isZh ? '恢复默认' : 'Restore'),
                          ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                      children: [
                        for (final dest in targetDestinations) ...[
                          if (scope == _PartitionManageScope.destinations)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                              child: Text(
                                dest.label,
                                style: Theme.of(sheetContext)
                                    .textTheme
                                    .labelLarge
                                    ?.copyWith(
                                      color: Theme.of(
                                        sheetContext,
                                      ).colorScheme.primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ),
                          for (final entryId in dest.entries)
                            Builder(
                              builder: (_) {
                                final enabled = !disabledEntries.contains(
                                  entryId,
                                );
                                final label = entryLabels[entryId] ?? entryId;
                                final active =
                                    dest.id == _destination &&
                                    entryId == _entry;
                                return SwitchListTile(
                                  key: ValueKey('partition-toggle:$entryId'),
                                  dense: true,
                                  title: Text(
                                    label,
                                    style: active
                                        ? const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          )
                                        : null,
                                  ),
                                  subtitle: active
                                      ? Text(
                                          isZh ? '当前显示' : 'Current',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Theme.of(
                                              sheetContext,
                                            ).colorScheme.primary,
                                          ),
                                        )
                                      : null,
                                  value: enabled,
                                  onChanged: (next) =>
                                      unawaited(toggleEntry(entryId, next)),
                                );
                              },
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  bool _handleSubChromeScroll(ScrollNotification notification) {
    if (widget.nested ||
        widget.operation != 'browse' ||
        widget.personalSubpage ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical ||
        _selectingVideos ||
        _creatorSelection.active) {
      return false;
    }
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _subChromeScrollTravel = 0;
    }
    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      final delta = notification.scrollDelta ?? 0;
      if (delta == 0) return false;
      final towardLater = notification.metrics.axisDirection == AxisDirection.up
          ? -delta
          : delta;
      if (_subChromeScrollTravel.sign != towardLater.sign) {
        _subChromeScrollTravel = 0;
      }
      _subChromeScrollTravel += towardLater;
      if (notification.metrics.extentBefore <= 1 ||
          _subChromeScrollTravel <= -14) {
        if (_subChromeCollapsed) {
          setState(() => _subChromeCollapsed = false);
        }
      } else if (_subChromeScrollTravel >= 14) {
        if (!_subChromeCollapsed) {
          setState(() => _subChromeCollapsed = true);
        }
      }
    }
    return false;
  }

  Widget _wrapDestinationSwipe(
    BuildContext context,
    Widget child,
    List<SourceDestination> swipeableDestinations,
  ) {
    final canSwipe =
        widget.operation == 'browse' &&
        !widget.personalSubpage &&
        swipeableDestinations.length > 1 &&
        !_selectingVideos &&
        !_creatorSelection.active;
    if (!canSwipe) return child;
    final isLtr = Directionality.of(context) == TextDirection.ltr;

    return GestureDetector(
      key: const ValueKey('browse-content-swipe-area'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) {
        _swipeDragDisplacement = 0;
      },
      onHorizontalDragUpdate: (details) {
        _swipeDragDisplacement += details.delta.dx;
      },
      onHorizontalDragCancel: () {
        _swipeDragDisplacement = 0;
      },
      onHorizontalDragEnd: (details) {
        final displacement = _swipeDragDisplacement;
        _swipeDragDisplacement = 0;
        final velocity = details.primaryVelocity ?? 0;
        final absDisp = displacement.abs();
        final absVel = velocity.abs();
        if (absDisp < 56 && absVel < 360) {
          return;
        }
        final travel = absDisp >= 56 ? displacement : velocity;
        // Swiping left (negative dx in LTR) advances to the next destination.
        final delta = (travel * (isLtr ? 1 : -1)) < 0 ? 1 : -1;
        final currentIndex = swipeableDestinations.indexWhere(
          (d) => d.id == _destination,
        );
        if (currentIndex < 0) {
          return;
        }
        final targetIndex = currentIndex + delta;
        if (targetIndex < 0 || targetIndex >= swipeableDestinations.length) {
          return;
        }
        unawaited(WowHaptics.selectionClick());
        _transitionDirection = delta;
        unawaited(_selectDestination(swipeableDestinations[targetIndex]));
      },
      child: child,
    );
  }

  List<Map<String, dynamic>> _inlineQuickFilterFields() {
    final explicit = <Map<String, dynamic>>[];
    final promoted = <Map<String, dynamic>>[];
    for (final field in _controls.leaves) {
      if (field['type'] != 'select' || field['hidden'] == true) continue;
      if (widget.excludedInlineFilterKeys.contains('${field['key']}')) {
        continue;
      }
      if (field['placement'] == 'inline') {
        explicit.add(field);
        continue;
      }
      if (field['placement'] == 'sheet' || field['scope'] == 'loaded') continue;
      final options = jsonMaps(field['options']);
      if (options.length >= 2 && options.length <= 4) {
        promoted.add(field);
      }
    }
    return [...explicit, if (explicit.isEmpty) ...promoted.take(2)];
  }

  Widget _buildInlineFilterRail(
    BuildContext context,
    Map<String, dynamic> field,
  ) {
    final key = '${field['key']}';
    final options = jsonMaps(field['options']);
    if (options.isEmpty) return const SizedBox.shrink();
    final normalized = _controls.normalize(_filters);
    final selectedValue = normalized[key] ?? field['default'];
    final scheme = Theme.of(context).colorScheme;
    final showGridTrigger = options.length > 6;
    final items = <WowScopeItem>[
      for (final option in options)
        WowScopeItem(
          id: '${option['value'] ?? ''}',
          label: '${option['label'] ?? option['value']}',
        ),
    ];
    final selectedId = selectedValue == null ? '' : '$selectedValue';
    return WowSubScopeRail(
      key: ValueKey(('inline-filter-rail', key)),
      compact: true,
      items: items,
      selectedId: selectedId,
      onSelected: (pickedId) {
        final match = options
            .where((option) => '${option['value'] ?? ''}' == pickedId)
            .firstOrNull;
        if (match == null) return;
        final value = match['value'];
        if (value == selectedValue) return;
        final oldIdx = options.indexWhere((o) => o['value'] == selectedValue);
        final newIdx = options.indexOf(match);
        final dir = oldIdx >= 0 && newIdx >= 0 ? (newIdx - oldIdx).sign : 0;
        _changeFilter(key, value, direction: dir);
      },
      trailing: showGridTrigger
          ? IconButton(
              key: ValueKey(('inline-filter-all', key)),
              tooltip: '${field['label'] ?? ''}',
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: scheme.surfaceContainerHigh,
                foregroundColor: scheme.onSurfaceVariant,
              ),
              icon: const Icon(Icons.grid_view_rounded, size: 18),
              onPressed: () async {
                final picked = await showWowActionSheet<dynamic>(
                  context: context,
                  showDragHandle: true,
                  builder: (sheetContext) => SafeArea(
                    top: false,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${field['label'] ?? key}',
                              style: Theme.of(sheetContext)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 12),
                            GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 3,
                                    mainAxisSpacing: 8,
                                    crossAxisSpacing: 8,
                                    childAspectRatio: 2.6,
                                  ),
                              itemCount: options.length,
                              itemBuilder: (_, idx) {
                                final opt = options[idx];
                                final isSelected =
                                    opt['value'] == selectedValue;
                                return FilledButton.tonal(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: isSelected
                                        ? scheme.primaryContainer
                                        : scheme.surfaceContainerHigh,
                                    foregroundColor: isSelected
                                        ? scheme.onPrimaryContainer
                                        : scheme.onSurface,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  onPressed: () =>
                                      Navigator.pop(sheetContext, opt['value']),
                                  child: Text(
                                    '${opt['label'] ?? opt['value']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
                if (picked != null && picked != selectedValue && mounted) {
                  _changeFilter(key, picked);
                }
              },
            )
          : null,
    );
  }

  Widget _buildCreatorStrip(BuildContext context, SourceRegistry registry) {
    final scheme = Theme.of(context).colorScheme;
    final filterKey = _activeCreatorStripFilterKey();
    final selectedId = filterKey == null ? '' : '${_filters[filterKey] ?? ''}';
    return SizedBox(
      key: const ValueKey('browse-creator-strip'),
      height: 82,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: WowDesignTokens.space12,
          vertical: 6,
        ),
        itemCount: _creatorStrip.length + (filterKey != null ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          if (filterKey != null && index == 0) {
            final allSelected = selectedId.isEmpty;
            return InkWell(
              key: const ValueKey('creator-strip-all'),
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                if (!allSelected) _changeFilter(filterKey, '');
              },
              child: SizedBox(
                width: 56,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: allSelected
                            ? scheme.primaryContainer
                            : scheme.surfaceContainerHigh,
                        border: allSelected
                            ? Border.all(color: scheme.primary, width: 2)
                            : null,
                      ),
                      child: Icon(
                        Icons.people_alt_rounded,
                        size: 20,
                        color: allSelected
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      ht('hAll400'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontWeight: allSelected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: allSelected ? scheme.primary : null,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          final creator = _creatorStrip[filterKey != null ? index - 1 : index];
          final id = '${creator['id'] ?? ''}';
          final name = '${creator['displayName'] ?? creator['name'] ?? id}';
          final avatarUrl = '${creator['avatarUrl'] ?? ''}';
          final selected = filterKey != null && selectedId == id;
          final hasUpdate = creator['hasUpdate'] == true;
          return InkWell(
            key: ValueKey(('creator-strip-item', id)),
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              if (filterKey != null) {
                unawaited(WowHaptics.selectionClick());
                _changeFilter(filterKey, selected ? '' : id);
              } else if (id.isNotEmpty) {
                final targetId = '${creator['lookupKey'] ?? id}';
                context.push(
                  creatorPath(widget.instanceId, targetId),
                  extra: CreatorRoutePreview.capture(
                    registry: _registry,
                    ref: CreatorRef(widget.instanceId, targetId),
                    creator: creator,
                  ),
                );
              }
            },
            child: SizedBox(
              width: 56,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected
                                ? scheme.primary
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: ClipOval(
                          child: avatarUrl.isNotEmpty
                              ? SourceImage(
                                  registry: registry,
                                  ref: AssetRef(
                                    WorkRef(widget.instanceId, 'creator:$id'),
                                    'avatar',
                                    quality: 'thumbnail',
                                  ),
                                  asset: {'thumbnailUrl': avatarUrl},
                                  fit: BoxFit.cover,
                                )
                              : ColoredBox(
                                  color: scheme.surfaceContainerHigh,
                                  child: Icon(
                                    Icons.person_outline_rounded,
                                    size: 20,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                        ),
                      ),
                      if (hasUpdate && !selected)
                        Positioned(
                          right: 1,
                          bottom: 1,
                          child: Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: scheme.primary,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: scheme.surface,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? scheme.primary : null,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _open(String operation, Map<String, dynamic> parameters, String title) {
    context.push(
      browsePath(widget.instanceId, operation, parameters),
      extra: title,
    );
  }

  Iterable<Map<String, dynamic>> _recordActions(Map<String, dynamic> record) =>
      jsonMaps(record['actions']).where(
        (action) =>
            _description != null &&
            sourceActionAvailable(_description!, action, entity: record),
      );

  Future<void> _recordAction(
    Map<String, dynamic> record,
    Map<String, dynamic> action,
  ) async {
    final registry = _registry!;
    final session = registry.browseSessionContext(widget.instanceId);
    final current = _description;
    if (current == null ||
        !sourceActionAvailable(current, action, entity: record)) {
      return;
    }
    try {
      if (action['read'] != null || action['fields'] != null) {
        if (await showGalleryAction(
          context,
          _registry!,
          WorkRef(widget.instanceId, '${record['id'] ?? ''}'),
          action,
          entity: record,
        )) {
          await _load();
        }
        return;
      }
      if (action['confirm'] == true && mounted) {
        final accepted = await showWowConfirmDialog(
          context: context,
          title: '${action['label']}',
          message: '${record['title'] ?? record['name']}',
          confirmLabel: ht('hConfirm415'),
        );
        if (!accepted) {
          return;
        }
      }
      final bytes = List.generate(16, (_) => Random.secure().nextInt(256));
      bytes[6] = (bytes[6] & 15) | 64;
      bytes[8] = (bytes[8] & 63) | 128;
      final hex = bytes
          .map((value) => value.toRadixString(16).padLeft(2, '0'))
          .join();
      final requestId =
          '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
      if (!mounted ||
          !identical(current, _description) ||
          registry.browseSessionContext(widget.instanceId) != session) {
        return;
      }
      await registry
          .call(widget.instanceId, SourceActionBinding(action).operation!, {
            ...jsonMap(action['parameters']),
            'id': record['id'],
            'requestId': requestId,
          });
      await _load();
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  @override
  void dispose() {
    _creatorSelection.removeListener(_creatorSelectionChanged);
    _creatorSelection.dispose();
    _descriptionCancellation?.cancel();
    ++_entryGeneration;
    _cancellation?.cancel();
    _filterDebounce?.cancel();
    _registry?.capabilityPolicies.removeListener(_onPolicyChanged);
    _registry?.tabBars.removeListener(_onTabBarsChanged);
    _registry?.gallery.presentation.removeListener(_galleryChanged);
    _session?.removeListener(_sessionChanged);
    unawaited(_saveNavigation().catchError(_errorMessage));
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _saveNavigation() async {
    final registry = _registry;
    if (registry == null ||
        _needsReload ||
        _isPersonalHub ||
        _declaredSurfaceId != null) {
      return;
    }
    final key = _pageKey;
    final destination = _destination;
    final sectionName = _section;
    final section = <String, dynamic>{
      'entry': _entry,
      'query': _activeQuery,
      'filters': Map<String, dynamic>.from(_filters),
      'hostFilters': Map<String, dynamic>.from(_hostFilters),
      'loadedPages': _loadedPages,
      'offset': _position?.pixels ?? _lastOffset,
    };
    if (!_needsReload && _shownQuery != null) {
      _session?.saveNavigation(key, _shownQuery!, section);
    }
    final root =
        widget.operation == 'browse' && widget.parameters['collection'] == null;
    await registry.gallery.savePage(
      widget.instanceId,
      key,
      section,
      withSection: !root
          ? null
          : (navigation) => {
              ...navigation,
              if (_primaryActive || !_retainedPrimary) ...section,
              if (_primaryActive || !_retainedPrimary)
                'destination': destination,
              'sectionDestinations': {
                ...jsonMap(navigation['sectionDestinations']),
                if (destination != null) sectionName: destination,
              },
              'sections': {
                ...jsonMap(navigation['sections']),
                if (destination != null) destination: section,
              },
            },
    );
  }

  Future<void> _selectDestination(
    SourceDestination tab, {
    int? direction,
  }) async {
    if (tab.kind == 'history') {
      final generation = ++_navigationGeneration;
      await _saveNavigation();
      if (mounted && generation == _navigationGeneration) {
        await context.push('${sourcePath(widget.instanceId)}/history');
      }
      return;
    }
    if (_description == null) {
      _openPublicDestination(tab);
      return;
    }
    if (tab.kind == 'browse' &&
        tab.id == _destination &&
        widget.operation == 'browse' &&
        widget.parameters['collection'] == null) {
      return;
    }
    final dests = _description!.navigation.destinations
        .where(
          (d) =>
              (d.kind == 'browse' || d.kind == 'history') &&
              d.section == _section,
        )
        .toList();
    final computedDirection =
        direction ??
        (() {
          final oldIdx = dests.indexWhere((d) => d.id == _destination);
          final newIdx = dests.indexWhere((d) => d.id == tab.id);
          if (oldIdx < 0 || newIdx < 0) return 0;
          return (newIdx - oldIdx).sign;
        })();
    _transitionDirection = computedDirection;
    _subChromeCollapsed = false;
    _subChromeScrollTravel = 0;
    _waitForUserScroll = false;
    final generation = ++_navigationGeneration;
    // A cached column can restore entirely in microtasks. Let the pressed
    // state paint before mounting its cards, even when the save is a no-op.
    // Detach an in-flight refresh immediately so a late result cannot win.
    final feedback =
        tab.kind == 'browse' &&
            !_loading &&
            _inFlight == null &&
            widget.operation == 'browse' &&
            widget.parameters['collection'] == null
        ? WidgetsBinding.instance.endOfFrame
        : null;
    await _saveNavigation();
    if (feedback != null) await feedback;
    if (!mounted || generation != _navigationGeneration) return;
    if (tab.kind == 'settings') {
      _creatorSelection.reset();
      context.go('${sourcePath(widget.instanceId)}/settings');
      return;
    }
    if (widget.operation != 'browse' ||
        widget.parameters['collection'] != null) {
      context.go(
        Uri(
          path: sourcePath(widget.instanceId),
          queryParameters: {'destination': tab.id},
        ).toString(),
      );
      return;
    }
    final settings = _registry!.store.selectSettings(
      widget.instanceId,
      configKeys: const {},
      navigationKeys: const {'sections'},
    );
    if (settings == null) return;
    final section = jsonMap(jsonMap(settings.navigation['sections'])[tab.id]);
    _destination = tab.id;
    _section = tab.section;
    _configuredStartSurface = null;
    _entry = tab.entries.contains(section['entry'])
        ? '${section['entry']}'
        : tab.entries.firstOrNull;
    if (_entry == null) {
      ++_generation;
      _cancellation?.cancel();
      setState(() {
        _clearResults();
        _loading = false;
      });
      await _saveNavigation();
      return;
    }
    _activeQuery = '${section['query'] ?? ''}'.trim();
    final page = _registry!.gallery.page(widget.instanceId, _pageKey);
    final snapshot = page.isNotEmpty ? page : section;
    _query.text = '${snapshot['query'] ?? ''}';
    _activeQuery = _query.text.trim();
    _filters = jsonMap(snapshot['filters']);
    _restoreSortPreference();
    await _restore(snapshot, generation);
    if (!mounted || generation != _navigationGeneration) return;
    // Restore the saved scroll position before persisting this column. A
    // newer selection owns the page if the user switched again meanwhile.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && generation == _navigationGeneration) await _saveNavigation();
  }

  Future<void> _openSettings() async {
    await _saveNavigation();
    if (!mounted) return;
    await context.push('${sourcePath(widget.instanceId)}/settings');
    if (mounted) _sessionChanged();
  }

  Future<void> _selectSection(String section) async {
    _configuredStartSurface = null;
    if (section == 'local' || section == 'settings') {
      await _saveNavigation();
      if (mounted) context.go('${sourcePath(widget.instanceId)}/$section');
      return;
    }
    if (section == 'personal') {
      await _saveNavigation();
      if (mounted) {
        context.go(
          Uri(
            path: sourcePath(widget.instanceId),
            queryParameters: {'section': section},
          ).toString(),
        );
      }
      return;
    }
    final tabs =
        (_description ?? _navigationDeclaration)?.navigation.destinations
            .where(
              (d) =>
                  (d.kind == 'browse' || d.kind == 'history') &&
                  d.section == section,
            )
            .toList() ??
        [];
    final saved = jsonMap(
      _registry?.store
          .find(widget.instanceId)
          .navigation['sectionDestinations'],
    )[section];
    final target =
        tabs.where((d) => d.id == saved).firstOrNull ?? tabs.firstOrNull;
    if (target != null) {
      await _selectDestination(target);
    } else {
      await _saveNavigation();
      if (mounted) {
        context.go(
          Uri(
            path: sourcePath(widget.instanceId),
            queryParameters: {'section': section},
          ).toString(),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    super.build(context);
    ref.watch(sourceSessionProvider(widget.instanceId));
    final registry = _registry;
    final body = _withOrderedVideoSelection(_body(context), registry);
    if (widget.nested) {
      return GalleryInteractionScope(ready: _entryReady, child: body);
    }
    final effectiveSpec = _description ?? _navigationDeclaration;
    final canSearch =
        _description?.canOpenPage('search') == true &&
        _description!.search.targets.isNotEmpty;
    final sourceLabel = widget.personalSubpage
        ? _currentDestinationLabel ?? widget.title
        : widget.title ??
              (widget.showSourceName
                  ? registry?.store.metadata(widget.instanceId)?.name
                  : null);

    return SourceScaffold(
      immersive: widget.immersive,
      showNavigation: widget.operation == 'browse' && !widget.personalSubpage,
      instanceId: widget.instanceId,
      description: effectiveSpec,
      resolveDescription: false,
      destination: _destination,
      section: _section,
      onSectionSelected: (section) => unawaited(_selectSection(section)),
      onDestinationSelected: (tab) => _selectDestination(tab),
      title: sourceLabel,
      titleWidget: canSearch
          ? WowPillSearchTrigger(
              hintText: sourceLabel != null && sourceLabel.isNotEmpty
                  ? '$sourceLabel · ${ht('hSearch465')}'
                  : ht('hSearchLinkId466'),
              heroTag: sourceSearchHeroTag(widget.instanceId),
              onTap: () => context.push(
                sourceSearchPath(widget.instanceId, {
                  if (_destination != null) 'destination': _destination!,
                }),
              ),
            )
          : null,
      actions: [
        if (widget.personalSubpage && _personalDestinations.length > 1)
          IconButton(
            key: const ValueKey('personal-subpage-switcher'),
            tooltip: HostStrings.locale.languageCode == 'zh'
                ? '切换个人分区'
                : 'Switch personal section',
            icon: const Icon(Icons.swap_horiz_rounded),
            onPressed: _switchPersonalSubpage,
          ),
        for (final action in _description?.actions ?? <Map<String, dynamic>>[])
          if (!_isPersonalHub &&
              action['pageEntry'] == _entry &&
              sourceActionAvailable(_description!, action))
            IconButton(
              tooltip: '${action['label']}',
              icon: const Icon(Icons.add),
              onPressed: () =>
                  _recordAction({'id': '', 'title': action['label']}, action),
            ),
        if (!_isPersonalHub &&
            _useMediaTimeline &&
            _entryPresentation?.allowPinchDensity != false)
          IconButton(
            key: const Key('timeline-density-toggle'),
            tooltip: ht('hTimelineColumns', [
              _resolvedTimelineColumns(context),
            ]),
            icon: const Icon(Icons.grid_view_rounded),
            onPressed: _cycleTimelineColumns,
          ),
        if (!_isPersonalHub && registry != null && _description != null)
          _options(),
      ],
      body: GalleryInteractionScope(
        ready: _entryReady,
        child: Stack(
          fit: StackFit.expand,
          children: [
            body,
            if (_waitingForFirstPage)
              IgnorePointer(
                child: SourceEntryProgress(key: widget.entryProgressKey),
              ),
          ],
        ),
      ),
    );
  }

  String? get _declaredSurfaceId {
    if (widget.operation != 'browse' || _isPersonalHub) return null;
    final configured = _configuredStartSurface;
    if (configured != null &&
        resolveDeclaredSurfaces(
          _description,
        ).any((s) => s.surfaceId == configured)) {
      return configured;
    }
    if (_entry == null) return null;
    return resolveDeclaredSurfaceId(_description, entryId: _entry);
  }

  bool get _waitingForFirstPage =>
      !widget.nested &&
      _error == null &&
      _loading &&
      _loadedPages == 0 &&
      _declaredSurfaceId == null;

  Widget _body(BuildContext context) {
    final visualTier = effectiveVisualQualityTier(context, ref);
    final registry = _registry;
    final declaredSurfaceId = _declaredSurfaceId;
    if (registry != null && declaredSurfaceId != null) {
      return SourceDeclarativeSurfaceHost(
        key: ValueKey('surface:${widget.instanceId}:$declaredSurfaceId'),
        registry: registry,
        instanceId: widget.instanceId,
        surfaceId: declaredSurfaceId,
        params: widget.parameters,
      );
    }
    if (registry != null &&
        _description != null &&
        _entry == null &&
        !_loading) {
      if (_section == 'personal') {
        return SourcePersonalSignedOutCard(
          registry: registry,
          instanceId: widget.instanceId,
          onOpenSettings: _openSettings,
        );
      }
      return Center(
        child: TextButton.icon(
          onPressed: _openSettings,
          icon: const Icon(Icons.person_outline),
          label: Text(ht('hSourceNoEntry')),
        ),
      );
    }
    if (_description != null &&
        !hostTemplates.contains(_description!.capabilities.template(_entry))) {
      return _emptyBody(
        context,
        SourceFailure(
          FormatException(ht('hThisDestinationRequiresANewerAppVersion137')),
        ),
      );
    }
    // Wait for all saved pages before mounting the nested list. Otherwise its
    // saved offset is clamped to the first page while the rest are loading.
    if (widget.nested && _restoring) {
      return _emptyBody(
        context,
        const Center(child: CircularProgressIndicator()),
      );
    }
    if (registry != null && _description != null && _isPersonalHub) {
      return SourcePersonalHub(
        registry: registry,
        instanceId: widget.instanceId,
        description: _description!,
        destinations: _personalDestinations,
        onOpenDestination: _openPersonalSubpage,
        onOpenSettings: _openSettings,
        onRefresh: _start,
      );
    }
    return registry == null || _description == null
        ? _emptyBody(
            context,
            _error == null
                ? widget.nested
                      ? const SourceEntryProgress()
                      : const SizedBox.expand()
                : SourceFailure(
                    _error!,
                    retry: _start,
                    settings: _openSettings,
                  ),
          )
        : Builder(
            builder: (context) {
              final rawDescription =
                  registry.cachedRawDescription(widget.instanceId) ??
                  _description!;
              final rawBrowseDestinations = _description!
                  .navigation
                  .destinations
                  .where(
                    (d) =>
                        (d.kind == 'browse' || d.kind == 'history') &&
                        d.section == _section,
                  )
                  .toList();
              final destScope = SourceTabBarStore.browseDestinationsScope(
                _section,
              );
              final browseDestinations = registry.tabBars
                  .layoutFor(widget.instanceId, destScope)
                  .resolve(rawBrowseDestinations, (d) => d.id, minVisible: 1)
                  .visible;
              final swipeableBrowseDestinations = browseDestinations
                  .where((d) => d.kind == 'browse')
                  .toList();
              final rawDestinations = rawDescription.navigation.destinations
                  .where(
                    (d) =>
                        (d.kind == 'browse' || d.kind == 'history') &&
                        d.section == _section,
                  )
                  .toList();
              final hiddenDestinationCount =
                  rawDestinations.length - browseDestinations.length;
              final activeDestination = _description!.navigation.destinations
                  .where((tab) => tab.id == _destination)
                  .firstOrNull;
              final rawActiveDestination = rawDescription
                  .navigation
                  .destinations
                  .where((tab) => tab.id == _destination)
                  .firstOrNull;
              final visibleEntryIds =
                  activeDestination?.entries ?? const <String>[];
              final rawEntryIds =
                  rawActiveDestination?.entries ?? visibleEntryIds;
              final hiddenEntryCount = rawEntryIds
                  .where((id) => !visibleEntryIds.contains(id))
                  .length;
              final rawVisibleEntries = [
                for (final entry in _description!.capabilities.entries)
                  if (visibleEntryIds.contains(entry['id'])) entry,
              ];
              final entryScope = _destination == null
                  ? null
                  : SourceTabBarStore.browseEntriesScope(_destination!);
              final visibleEntries = entryScope == null
                  ? rawVisibleEntries
                  : registry.tabBars
                        .layoutFor(widget.instanceId, entryScope)
                        .resolve(
                          rawVisibleEntries,
                          (e) => '${e['id']}',
                          minVisible: 1,
                        )
                        .visible;
              final showDestinationBar =
                  widget.operation == 'browse' &&
                  !widget.personalSubpage &&
                  (browseDestinations.length > 1 || hiddenDestinationCount > 0);
              final showEntryRail =
                  widget.operation == 'browse' &&
                  (visibleEntries.length > 1 || hiddenEntryCount > 0);
              final inlineFields = _inlineQuickFilterFields();
              final reducedMotion = MediaQuery.disableAnimationsOf(context);
              final isZh = HostStrings.locale.languageCode == 'zh';
              final totalHiddenCount =
                  (hiddenDestinationCount > 0 ? hiddenDestinationCount : 0) +
                  hiddenEntryCount;
              final sectionRawEntryIds = <String>{
                for (final d in rawDestinations) ...d.entries,
              };
              final policy = registry.capabilityPolicies.policyFor(
                widget.instanceId,
              );
              final enabledSectionEntryCount = sectionRawEntryIds
                  .where((id) => !policy.disabledEntries.contains(id))
                  .length;
              final canEditTabs = !widget.personalSubpage;

              Future<void> removeDestination(String destId) async {
                final target = rawBrowseDestinations
                    .where((d) => d.id == destId)
                    .firstOrNull;
                if (target == null || target.entries.isEmpty) return;
                final nextDisabled = {
                  ...policy.disabledEntries,
                  ...target.entries,
                };
                final remaining = sectionRawEntryIds
                    .where((id) => !nextDisabled.contains(id))
                    .length;
                if (remaining < 1) {
                  showWowToast(
                    context,
                    isZh ? '至少保留一个可见分区' : 'Keep at least one visible section',
                  );
                  return;
                }
                await registry.capabilityPolicies.setPolicy(
                  widget.instanceId,
                  policy.copyWith(disabledEntries: nextDisabled),
                );
                if (!context.mounted) return;
                showWowToast(
                  context,
                  isZh ? '已隐藏频道，可点击 + 恢复' : 'Channel hidden — tap + to restore',
                );
              }

              Future<void> removeEntry(String entryId) async {
                if (enabledSectionEntryCount <= 1) {
                  showWowToast(
                    context,
                    isZh ? '至少保留一个可见分区' : 'Keep at least one visible section',
                  );
                  return;
                }
                await registry.capabilityPolicies.setEntryEnabled(
                  widget.instanceId,
                  entryId,
                  false,
                );
                if (!context.mounted) return;
                showWowToast(
                  context,
                  isZh
                      ? '已隐藏子栏目，可点击 + 恢复'
                      : 'Section hidden — tap + to restore',
                );
              }

              return Column(
                children: [
                  if (_isSinglePersonalInline)
                    SourcePersonalIdentityBanner(
                      registry: registry,
                      instanceId: widget.instanceId,
                      description: _description!,
                      onOpenSettings: _openSettings,
                    ),
                  if (showDestinationBar || showEntryRail)
                    WowIntegratedScopeHeader(
                      primaryKey: const ValueKey('browse-destination-pill-bar'),
                      secondaryKey: const ValueKey('browse-entry-rail'),
                      primaryItems: showDestinationBar
                          ? [
                              for (final group in browseDestinations)
                                WowScopeItem(
                                  id: group.id,
                                  label: group.label,
                                  removable:
                                      canEditTabs &&
                                      browseDestinations.length > 1 &&
                                      group.entries.isNotEmpty,
                                ),
                            ]
                          : const [],
                      selectedPrimaryId: _destination,
                      onPrimarySelected: (id) {
                        final target = browseDestinations
                            .where((d) => d.id == id)
                            .firstOrNull;
                        if (target != null) {
                          unawaited(_selectDestination(target));
                        }
                      },
                      onPrimaryReorder: canEditTabs && showDestinationBar
                          ? (oldIdx, newIdx) => unawaited(
                              registry.tabBars.reorder(
                                widget.instanceId,
                                destScope,
                                [for (final d in browseDestinations) d.id],
                                oldIdx,
                                newIdx,
                              ),
                            )
                          : null,
                      onPrimaryRemove: canEditTabs && showDestinationBar
                          ? (id) => unawaited(removeDestination(id))
                          : null,
                      secondaryItems: showEntryRail
                          ? [
                              for (final entry in visibleEntries)
                                WowScopeItem(
                                  id: '${entry['id']}',
                                  label: '${entry['label']}',
                                  removable:
                                      canEditTabs && visibleEntries.length > 1,
                                ),
                            ]
                          : const [],
                      selectedSecondaryId: _entry,
                      secondaryEnabled: !_loading,
                      secondaryCollapsed: _subChromeCollapsed,
                      onSecondarySelected: showEntryRail
                          ? (id) => unawaited(_selectEntry(id))
                          : null,
                      onSecondaryReorder:
                          canEditTabs && showEntryRail && entryScope != null
                          ? (oldIdx, newIdx) => unawaited(
                              registry.tabBars.reorder(
                                widget.instanceId,
                                entryScope,
                                [for (final e in visibleEntries) '${e['id']}'],
                                oldIdx,
                                newIdx,
                              ),
                            )
                          : null,
                      onSecondaryRemove: canEditTabs && showEntryRail
                          ? (id) => unawaited(removeEntry(id))
                          : null,
                      onAdd: widget.personalSubpage
                          ? null
                          : () => unawaited(
                              _openPartitionManager(
                                context,
                                scope: showDestinationBar
                                    ? _PartitionManageScope.destinations
                                    : _PartitionManageScope.entries,
                              ),
                            ),
                      addButtonKey: const ValueKey('browse-partitions-add'),
                      addTooltip: isZh ? '管理频道与分区' : 'Manage sections',
                      addBadgeCount: totalHiddenCount,
                      doneLabel: isZh ? '完成' : 'Done',
                    ),
                  if (!widget.nested && inlineFields.isNotEmpty)
                    ClipRect(
                      child: AnimatedAlign(
                        alignment: Alignment.topCenter,
                        heightFactor: _subChromeCollapsed ? 0.0 : 1.0,
                        duration: reducedMotion
                            ? Duration.zero
                            : WowDesignTokens.standardMotion,
                        curve: WowDesignTokens.emphasizedDecelerate,
                        child: AnimatedOpacity(
                          opacity: _subChromeCollapsed ? 0.0 : 1.0,
                          duration: reducedMotion
                              ? Duration.zero
                              : WowDesignTokens.fastMotion,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Render explicit inline filters plus compact remote single-select
                              // filters (2..4 options, e.g. public/private or illust/manga) so
                              // high-frequency toggles stay one tap away without opening a sheet.
                              for (final field in inlineFields)
                                _buildInlineFilterRail(context, field),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_records.any((record) => _videoTarget(record) != null))
                    _videoSelectionEntry(registry),
                  Expanded(
                    child: _wrapDestinationSwipe(
                      context,
                      _error != null &&
                              _items.isEmpty &&
                              _creators.isEmpty &&
                              _comments.isEmpty &&
                              _records.isEmpty
                          ? _failureBody(context)
                          : CreatorImportSelectionHost(
                              registry: _registry!,
                              instanceId: widget.instanceId,
                              creators: _visibleCreators,
                              controller: _creatorSelection,
                              contextKey:
                                  '$_pageKey/$_sessionQuery/${_registry!.accountVersion(widget.instanceId)}',
                              scrollController: widget.nested ? null : _scroll,
                              child: WorkSelectionHost(
                                registry: _registry!,
                                scopeKey:
                                    '${widget.instanceId}|$_pageKey|$_shownQuery|${_registry!.accountVersion(widget.instanceId)}',
                                scrollController: widget.nested
                                    ? null
                                    : _scroll,
                                allLoadedWorks: () => _visibleItems
                                    .map(
                                      (item) => SourceWork.fromJson(
                                        widget.instanceId,
                                        item,
                                      ),
                                    )
                                    .toList(growable: false),
                                child: TimelinePinchScaleWrapper(
                                  grid:
                                      _visibleItems.isEmpty ||
                                          _selectingVideos ||
                                          _useMediaTimeline ||
                                          _entryPresentation
                                                  ?.allowPinchDensity ==
                                              false
                                      ? null
                                      : gridPinchConfig(
                                          registry.gallery,
                                          widget.instanceId,
                                          _presetDisplayOverride(registry) ??
                                              registry.gallery.display(
                                                widget.instanceId,
                                              ),
                                        ),
                                  enabled:
                                      _useMediaTimeline &&
                                      _entryPresentation?.allowPinchDensity !=
                                          false,
                                  columns: _resolvedTimelineColumns(context),
                                  baseColumns: _baseTimelineColumns,
                                  onColumnsChanged: _setTimelineColumns,
                                  child: NotificationListener<Notification>(
                                    onNotification: (notification) {
                                      if (notification
                                              is ScrollMetricsNotification &&
                                          notification.depth == 0 &&
                                          notification.metrics.axis ==
                                              Axis.vertical) {
                                        _applyPendingScrollRestore();
                                      }
                                      if (notification is! ScrollNotification) {
                                        return false;
                                      }
                                      _handleSubChromeScroll(notification);
                                      if (notification
                                              is UserScrollNotification &&
                                          notification.direction !=
                                              ScrollDirection.idle) {
                                        _waitForUserScroll = false;
                                      }
                                      if (notification.depth == 0 &&
                                          notification.metrics.axis ==
                                              Axis.vertical) {
                                        _lastOffset =
                                            notification.metrics.pixels;
                                        if (widget.nested) _onScroll();
                                      }
                                      return false;
                                    },
                                    child: Builder(
                                      builder: (context) {
                                        final results = RefreshIndicator(
                                          onRefresh: _load,
                                          child: CustomScrollView(
                                            key: PageStorageKey(_pageKey),
                                            controller: widget.nested
                                                ? null
                                                : _scroll,
                                            primary: widget.nested,
                                            // Selection no longer adds a row to every card.
                                            // Pull-to-refresh must work for short directories.
                                            physics: _selectingVideos
                                                ? const AlwaysScrollableScrollPhysics()
                                                : null,
                                            scrollCacheExtent:
                                                const ScrollCacheExtent.viewport(
                                                  0.45,
                                                ),
                                            slivers: [
                                              if (widget.nested)
                                                GalleryScrollRestore(
                                                  _nestedOffset,
                                                  key: _positionKey,
                                                )
                                              else
                                                SliverToBoxAdapter(
                                                  key: _positionKey,
                                                  child:
                                                      const SizedBox.shrink(),
                                                ),
                                              if (widget.nested)
                                                SliverOverlapInjector(
                                                  handle:
                                                      NestedScrollView.sliverOverlapAbsorberHandleFor(
                                                        context,
                                                      ),
                                                ),
                                              if (_article.isNotEmpty)
                                                SliverToBoxAdapter(
                                                  child: GalleryArticle(
                                                    registry,
                                                    widget.instanceId,
                                                    _article,
                                                  ),
                                                ),
                                              if (_series.isNotEmpty)
                                                SliverToBoxAdapter(
                                                  child: GallerySeriesCard(
                                                    registry,
                                                    widget.instanceId,
                                                    _series,
                                                    action:
                                                        _description!
                                                            .capabilities
                                                            .supports(
                                                              'watchSeries',
                                                            )
                                                        ? FilledButton.tonal(
                                                            onPressed: _watching
                                                                ? null
                                                                : () async {
                                                                    setState(
                                                                      () => _watching =
                                                                          true,
                                                                    );
                                                                    try {
                                                                      await registry.call(
                                                                        widget
                                                                            .instanceId,
                                                                        'watchSeries',
                                                                        {
                                                                          'id':
                                                                              _series['id'],
                                                                          'value':
                                                                              _series['isWatched'] !=
                                                                              true,
                                                                        },
                                                                      );
                                                                      await _load();
                                                                    } catch (
                                                                      error
                                                                    ) {
                                                                      _errorMessage(
                                                                        error,
                                                                      );
                                                                    } finally {
                                                                      if (mounted) {
                                                                        setState(
                                                                          () => _watching =
                                                                              false,
                                                                        );
                                                                      }
                                                                    }
                                                                  },
                                                            child: Text(
                                                              _series['isWatched'] ==
                                                                      true
                                                                  ? ht(
                                                                      'hStopFollowingUpdates399',
                                                                    )
                                                                  : ht(
                                                                      'hFollowUpdates673',
                                                                    ),
                                                            ),
                                                          )
                                                        : null,
                                                  ),
                                                ),
                                              if (_filterTags)
                                                SliverToBoxAdapter(
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.all(
                                                          12,
                                                        ),
                                                    child: TextField(
                                                      decoration: InputDecoration(
                                                        labelText: ht(
                                                          'hFilterLoadedFavoriteTags419',
                                                        ),
                                                        prefixIcon: Icon(
                                                          Icons
                                                              .filter_alt_outlined,
                                                        ),
                                                      ),
                                                      onChanged: (v) =>
                                                          setState(
                                                            () => _tagQuery = v,
                                                          ),
                                                    ),
                                                  ),
                                                ),
                                              if (widget.header != null)
                                                SliverToBoxAdapter(
                                                  child: widget.header,
                                                ),
                                              if (widget.nested &&
                                                  inlineFields.isNotEmpty)
                                                SliverToBoxAdapter(
                                                  child: Column(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      for (final field
                                                          in inlineFields)
                                                        _buildInlineFilterRail(
                                                          context,
                                                          field,
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              if (_creatorStrip.isNotEmpty)
                                                SliverToBoxAdapter(
                                                  child: _buildCreatorStrip(
                                                    context,
                                                    registry,
                                                  ),
                                                ),
                                              if (_warning != null)
                                                SliverToBoxAdapter(
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.all(
                                                          12,
                                                        ),
                                                    child: Text(_warning!),
                                                  ),
                                                ),
                                              if (_error != null)
                                                SliverToBoxAdapter(
                                                  child: SourceFailure(
                                                    _error!,
                                                    retry: () => _load(
                                                      more: _failedMore,
                                                    ),
                                                  ),
                                                ),
                                              if (_useAlbumGrid)
                                                AlbumGridSliver(
                                                  registry: registry,
                                                  instanceId: widget.instanceId,
                                                  collections: _collections,
                                                  presentation:
                                                      _entryPresentation!,
                                                  onTap: _openCollection,
                                                ),
                                              SliverList.list(
                                                children: [
                                                  if (!_useAlbumGrid)
                                                    for (final collection
                                                        in _collections)
                                                      ListTile(
                                                        leading: const Icon(
                                                          Icons.folder_outlined,
                                                        ),
                                                        title: Text(
                                                          '${collection['name']}',
                                                        ),
                                                        trailing:
                                                            collection['count'] ==
                                                                null
                                                            ? null
                                                            : Text(
                                                                HostStrings.value(
                                                                  collection['count'],
                                                                ),
                                                              ),
                                                        onTap:
                                                            _collection(
                                                                  collection,
                                                                ) ==
                                                                null
                                                            ? null
                                                            : () =>
                                                                  _openCollection(
                                                                    collection,
                                                                  ),
                                                      ),
                                                  for (final creator
                                                      in _visibleCreators)
                                                    GalleryCreatorCard(
                                                      registry,
                                                      widget.instanceId,
                                                      creator,
                                                      canFollow: _description!
                                                          .canFollowCreator(
                                                            creator,
                                                          ),
                                                      followSettings:
                                                          galleryLongPressAction(
                                                            _description,
                                                            'follow',
                                                          ),
                                                    ),
                                                  for (final comment
                                                      in _comments)
                                                    ListTile(
                                                      title: Text(
                                                        '${comment['author']?['name'] ?? ''}',
                                                      ),
                                                      subtitle: Text(
                                                        '${comment['text'] ?? ''}',
                                                      ),
                                                      trailing:
                                                          comment['hasReplies'] ==
                                                                  true &&
                                                              _description !=
                                                                  null &&
                                                              SourceComments(
                                                                    _description!,
                                                                  ).replies !=
                                                                  null
                                                          ? IconButton(
                                                              tooltip: ht(
                                                                'hViewReplies109',
                                                              ),
                                                              icon: const Icon(
                                                                Icons.reply,
                                                              ),
                                                              onPressed: () => _open(
                                                                SourceComments(
                                                                  _description!,
                                                                ).replies!,
                                                                {
                                                                  'id':
                                                                      comment['id'],
                                                                },
                                                                ht('hReply250'),
                                                              ),
                                                            )
                                                          : null,
                                                    ),
                                                  for (final record in _records)
                                                    if (GalleryOrderedRecord.supports(
                                                      record,
                                                    ))
                                                      _orderedRecord(
                                                        registry,
                                                        record,
                                                      )
                                                    else if (record['kind'] ==
                                                        'article')
                                                      GalleryArticle(
                                                        registry,
                                                        widget.instanceId,
                                                        record,
                                                        onTap:
                                                            _description!
                                                                .capabilities
                                                                .supports(
                                                                  'article',
                                                                )
                                                            ? () => _open(
                                                                'article',
                                                                {
                                                                  'id':
                                                                      record['id'],
                                                                  ...jsonMap(
                                                                    record['parameters'],
                                                                  ),
                                                                },
                                                                '${record['title']}',
                                                              )
                                                            : null,
                                                      )
                                                    else if (record['browseOperation'] ==
                                                        'series')
                                                      GallerySeriesCard(
                                                        registry,
                                                        widget.instanceId,
                                                        record,
                                                        onTap: () =>
                                                            showGallerySeriesSheet(
                                                              context,
                                                              registry:
                                                                  registry,
                                                              instanceId: widget
                                                                  .instanceId,
                                                              seriesId:
                                                                  '${record['id']}',
                                                              title:
                                                                  '${record['title'] ?? ''}',
                                                              description:
                                                                  _description,
                                                            ),
                                                      )
                                                    else
                                                      ListTile(
                                                        onTap:
                                                            record['browseOperation'] !=
                                                                null
                                                            ? () => _open(
                                                                '${record['browseOperation']}',
                                                                {
                                                                  'id':
                                                                      record['id'],
                                                                },
                                                                '${record['title']}',
                                                              )
                                                            : Uri.tryParse(
                                                                        '${record['url']}',
                                                                      )?.scheme ==
                                                                      'https' ||
                                                                  Uri.tryParse(
                                                                        '${record['url']}',
                                                                      )?.scheme ==
                                                                      'http'
                                                            ? () => launchUrl(
                                                                Uri.parse(
                                                                  '${record['url']}',
                                                                ),
                                                                mode: LaunchMode
                                                                    .externalApplication,
                                                              )
                                                            : null,
                                                        title: Text(
                                                          '${record['title'] ?? record['name'] ?? record['id']}',
                                                        ),
                                                        subtitle: Text(
                                                          '${record['subtitle'] ?? record['status'] ?? ''}',
                                                        ),
                                                        trailing:
                                                            _recordActions(
                                                              record,
                                                            ).isEmpty
                                                            ? null
                                                            : PopupMenuButton<
                                                                Map<
                                                                  String,
                                                                  dynamic
                                                                >
                                                              >(
                                                                onSelected:
                                                                    (
                                                                      action,
                                                                    ) => _recordAction(
                                                                      record,
                                                                      action,
                                                                    ),
                                                                itemBuilder: (context) => [
                                                                  for (final action
                                                                      in _recordActions(
                                                                        record,
                                                                      ))
                                                                    PopupMenuItem(
                                                                      value:
                                                                          action,
                                                                      child: Text(
                                                                        '${action['label']}',
                                                                      ),
                                                                    ),
                                                                ],
                                                              ),
                                                      ),
                                                  for (final tag in _tags.where(
                                                    (v) =>
                                                        !_filterTags ||
                                                        '${v['label'] ?? v['name']}'
                                                            .toLowerCase()
                                                            .contains(
                                                              _tagQuery
                                                                  .toLowerCase(),
                                                            ),
                                                  ))
                                                    GalleryTagCard(
                                                      registry,
                                                      widget.instanceId,
                                                      tag,
                                                      onTap: _tagTap(tag),
                                                    ),
                                                ],
                                              ),
                                              if (_usePresetMediaTimeline)
                                                ...buildMediaTimelineSlivers(
                                                  context: context,
                                                  registry: registry,
                                                  instanceId: widget.instanceId,
                                                  items: _visibleItems,
                                                  presentation:
                                                      _entryPresentation!,
                                                  columns:
                                                      _resolvedTimelineColumns(
                                                        context,
                                                      ),
                                                  previewContext:
                                                      _previewContext,
                                                  loadMore: _sequenceLoader(),
                                                  hasMore: () =>
                                                      _cursor != null,
                                                  continuation: _continuation,
                                                  resume: _sequenceResume(),
                                                  loadedRefs:
                                                      _loadedSequenceRefs(),
                                                  loadedWorks: _sequenceWorks(),
                                                  isAllowed: (ref) =>
                                                      mounted &&
                                                      _visibleItems.any(
                                                        (item) =>
                                                            '${item['id']}' ==
                                                            ref.id,
                                                      ),
                                                )
                                              else
                                                _workGrid(registry),
                                              if (_waitingForFirstPage)
                                                const SliverToBoxAdapter()
                                              else if (_loading)
                                                const SliverToBoxAdapter(
                                                  child: Padding(
                                                    padding: EdgeInsets.all(24),
                                                    child: Center(
                                                      child:
                                                          CircularProgressIndicator(),
                                                    ),
                                                  ),
                                                )
                                              else if (_cursor != null)
                                                SliverLayoutBuilder(
                                                  builder: (context, bounds) {
                                                    if (_error != null) {
                                                      return const SliverToBoxAdapter();
                                                    }
                                                    final manual =
                                                        _creatorSelection
                                                            .active ||
                                                        _creatorSelection
                                                            .running ||
                                                        registry.dataSaver() ||
                                                        _waitForUserScroll ||
                                                        _emptyPageFills >=
                                                            _emptyPageLimit ||
                                                        bounds.precedingScrollExtent <=
                                                            bounds
                                                                .viewportMainAxisExtent;
                                                    if (!manual) {
                                                      return const SliverToBoxAdapter();
                                                    }
                                                    return SliverToBoxAdapter(
                                                      child: Padding(
                                                        padding:
                                                            const EdgeInsets.all(
                                                              12,
                                                            ),
                                                        child: FilledButton.tonal(
                                                          onPressed:
                                                              _creatorSelection
                                                                  .running
                                                              ? null
                                                              : () => _load(
                                                                  more: true,
                                                                ),
                                                          child: Text(
                                                            _emptyPageFills >=
                                                                    _emptyPageLimit
                                                                ? ht(
                                                                    'hFindMoreImages263',
                                                                  )
                                                                : ht(
                                                                    'hLoadMore266',
                                                                  ),
                                                          ),
                                                        ),
                                                      ),
                                                    );
                                                  },
                                                )
                                              else if (_items.isEmpty &&
                                                  _creators.isEmpty &&
                                                  _collections.isEmpty &&
                                                  _comments.isEmpty &&
                                                  _records.isEmpty &&
                                                  _tags.isEmpty)
                                                SliverToBoxAdapter(
                                                  child: Padding(
                                                    padding: EdgeInsets.all(24),
                                                    child: Center(
                                                      child: Text(
                                                        ht(
                                                          'hNoContentMatchesTheseConditions159',
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              SliverToBoxAdapter(
                                                child: SizedBox(
                                                  height: max(
                                                    MediaQuery.paddingOf(
                                                          context,
                                                        ).bottom +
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
                                        );
                                        final scrollChild =
                                            WowResultsTransition(
                                              revision: (_pageKey, _shownQuery),
                                              direction: _transitionDirection,
                                              child: Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  results,
                                                  if (_visibleItems
                                                          .isNotEmpty &&
                                                      !widget.nested)
                                                    WowGalleryEdges(
                                                      tier: visualTier,
                                                    ),
                                                ],
                                              ),
                                            );
                                        return scrollChild;
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            ),
                      swipeableBrowseDestinations,
                    ),
                  ),
                ],
              );
            },
          );
  }

  Widget _failureBody(BuildContext context) {
    final original = _description?.capabilities.entries
        .where((entry) => entry['id'] == _entry)
        .firstOrNull?['pageUrl'];
    final failure = SourceFailure(
      _error!,
      retry: _entryReady ? _load : _start,
      settings: _openSettings,
      original: original is String
          ? () async {
              try {
                final instance = _registry!.store.find(widget.instanceId);
                final source = await _registry!.package(instance.pluginId);
                final uri = Uri.parse(original);
                _registry!.bridge.checkUri(source.manifest, instance, uri);
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              } catch (error) {
                _errorMessage(error);
              }
            }
          : null,
    );
    return _emptyBody(
      context,
      widget.nested
          ? failure
          : LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: failure,
                ),
              ),
            ),
    );
  }

  Widget _emptyBody(BuildContext context, Widget child) {
    if (widget.nested) {
      return CustomScrollView(
        key: PageStorageKey('$_pageKey/placeholder'),
        primary: true,
        slivers: [
          SliverOverlapInjector(
            handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
          ),
          if (widget.header != null) SliverToBoxAdapter(child: widget.header),
          SliverPadding(
            padding: const EdgeInsets.all(24),
            sliver: SliverToBoxAdapter(child: child),
          ),
        ],
      );
    }
    final declaration = _navigationDeclaration;
    if (_error != null &&
        declaration != null &&
        widget.operation == 'browse' &&
        widget.parameters['collection'] == null &&
        _description == null) {
      final tabs = declaration.navigation.destinations
          .where(
            (tab) =>
                (tab.kind == 'browse' || tab.kind == 'history') &&
                tab.section == _section,
          )
          .toList();
      final selected = tabs.where((tab) => tab.id == _destination).firstOrNull;
      return SingleChildScrollView(
        child: Column(
          children: [
            if (tabs.length > 1 || (selected?.entries.length ?? 0) > 1)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  widget.immersive ? 16 : 12,
                  12,
                  12,
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (tabs.length > 1)
                      for (final tab in tabs)
                        ActionChip(
                          label: Text(tab.label),
                          onPressed: () => _openPublicDestination(tab),
                        ),
                    if (selected != null && selected.entries.length > 1)
                      for (final id in selected.entries)
                        ActionChip(
                          label: Text(
                            '${declaration.capabilities.entries.where((entry) => entry['id'] == id).firstOrNull?['label'] ?? id}',
                          ),
                          onPressed: () =>
                              _openPublicDestination(selected, entry: id),
                        ),
                  ],
                ),
              ),
            child,
          ],
        ),
      );
    }
    return widget.header == null
        ? child
        : Column(
            children: [
              widget.header!,
              Expanded(child: child),
            ],
          );
  }
}
