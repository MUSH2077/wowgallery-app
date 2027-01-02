import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/visual_quality_tier.dart';
import '../../shared/widgets/shaders/wow_2d_shaders.dart';
import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:collection/collection.dart'
    show DeepCollectionEquality, IterableExtension;
import 'creator_selection_overlay.dart'
    show SelectableCreator, SelectableCreatorAvatar;
import 'gallery_browse_display.dart';
import 'source_identity_icon.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_containers.dart';
import 'dart:async';
import '../../plugins/creator_updates.dart';
import 'dart:convert';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'primary_navigation.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../library/mixed_feed_cache.dart';
import '../../plugins/creator_library.dart';
import 'mixed_feed_settings.dart';
import '../../plugins/gallery_preferences.dart';
import 'gallery_pinch_config.dart';
import '../../plugins/mixed_creator_controller.dart';
import '../../plugins/mixed_creator_preferences.dart';
import '../../plugins/mixed_browse_scheme.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/gallery_options_sheet.dart';
import 'creator_library_actions.dart';
import 'gallery_declarative_layouts.dart';
import 'work_selection_overlay.dart';
import 'gallery_grid.dart';
import 'source_widgets.dart';
import 'mixed_creator_settings.dart';
import 'mixed_participant_picker.dart';
import '../../shared/widgets/wow_toast.dart';

class MixedCreatorBrowser extends StatefulWidget {
  const MixedCreatorBrowser(
    this.registry,
    this.library, {
    this.creatorId,
    this.nested = false,
    this.activeTab = 0,
    this.scheme,
    this.enabled = true,
    this.onSpecifications,
    this.onManage,
    super.key,
  });
  final SourceRegistry registry;
  final CreatorLibraryStore library;
  final String? creatorId;
  final bool nested;
  final int activeTab;
  final MixedBrowseScheme? scheme;
  final bool enabled;
  final VoidCallback? onManage;
  final void Function(Map<String, SourceDescription>)? onSpecifications;
  @override
  State<MixedCreatorBrowser> createState() => _MixedCreatorBrowserState();
}

class _MixedCreatorBrowserState extends State<MixedCreatorBrowser>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  late final _feed = MixedCreatorController(
    _request,
    automaticPublication: true,
    deferAutomaticPublication: () => _scrolling,
    readCache: widget.registry.useHostPersistence ? _readCache : null,
    writeCache: widget.registry.useHostPersistence ? _writeCache : null,
    observeHead: (stream) =>
        CreatorUpdates.of(widget.registry)?.observe(stream) ?? (_) {},
    visibilityRevision: () => (
      _filterVersion,
      widget.registry.sourceVisibilityRevision,
      _settings['onlyUnseen'],
      _settings['mediaRange'],
    ),
    isVisible: (w) =>
        !widget.registry.hidden(w) &&
        (_settings['onlyUnseen'] != true ||
            _seenAtPublication[mixedWorkKey(w.ref)] != true) &&
        w.mediaItems.any(
          (m) =>
              _settings['mediaRange'] == 'all' ||
              (_settings['mediaRange'] == 'video'
                  ? m.kind == SourceMediaKind.video
                  : m.previewSupported),
        ),
  );
  int _filterVersion = 0, _removalVersion = 0;
  bool _deferredBuild = false;
  SourceWorkSliver? _grid;
  bool _scrolling = false;
  Timer? _refreshTimer;
  Duration? _refreshInterval;
  final _cacheScopes = <String, (String, int, Future<String?>)>{};

  MixedFeedPolicy get _feedPolicy => MixedFeedPolicy(widget.library.settings);

  void _updateRefreshSchedule() {
    final next = _active ? _feedPolicy.refreshInterval : null;
    if (_refreshInterval == next) return;
    _refreshTimer?.cancel();
    _refreshInterval = next;
    if (next != null) {
      _refreshTimer = Timer.periodic(
        next,
        (_) => _refreshIfDue(retryPreparation: true),
      );
      scheduleMicrotask(_refreshIfDue);
    }
  }

  void _refreshIfDue({bool retryPreparation = false}) {
    final interval = _refreshInterval;
    if (!mounted ||
        !_active ||
        _preparing ||
        widget.registry.dataSaver() ||
        interval == null) {
      return;
    }
    if (retryPreparation &&
        _feed.bindings.any((b) => b.reason == MixedAccountState.failed)) {
      _signature = '';
      unawaited(_sync());
      return;
    }
    _feed.refreshDue(interval, DateTime.now());
    unawaited(_coverFirstPages());
  }

  bool _cacheContextCurrent(CreatorFeedStream stream, int revision) {
    final id = stream.binding.account.instanceId;
    final registry = widget.registry;
    return mounted &&
        _feedPolicy.cacheBytes > 0 &&
        registry.browseSessionContext(id) == stream.binding.context &&
        registry.store.secrets.revision(id) == revision &&
        registry.accountAccessFailure(id) == null;
  }

  Future<String?> _cacheScope(CreatorFeedStream stream, int revision) async {
    final id = stream.binding.account.instanceId;
    if (!_cacheContextCurrent(stream, revision)) return null;
    final context = stream.binding.context;
    final previous = _cacheScopes[id];
    if (previous != null && previous.$1 == context && previous.$2 == revision) {
      return previous.$3;
    }
    final pending = widget.registry.mixedFeedCacheScope(id);
    _cacheScopes[id] = (context, revision, pending);
    try {
      return await pending;
    } catch (_) {
      if (identical(_cacheScopes[id]?.$3, pending)) _cacheScopes.remove(id);
      rethrow;
    }
  }

  Future<Map<CreatorFeedStream, MixedFeedSnapshot>> _readCache(
    List<CreatorFeedStream> batch,
    bool Function(CreatorFeedStream) current,
  ) async {
    try {
      if (_feedPolicy.cacheBytes == 0) return const {};
      final first = batch.first;
      final id = first.binding.account.instanceId;
      final revision = widget.registry.store.secrets.revision(id);
      final cache = await widget.registry.mixedFeedCache;
      if (cache == null || !batch.any(current)) return const {};
      final generation = cache.generation;
      bool valid() =>
          generation == cache.generation &&
          batch.any(current) &&
          _cacheContextCurrent(first, revision);
      final scope = await _cacheScope(first, revision);
      if (scope == null || !valid()) return const {};
      final keys = {
        for (final stream in batch.where(current))
          stream: mixedFeedStreamKey(
            id,
            stream.binding.account.creatorId,
            stream.entry,
          ),
      };
      final pages = await cache.readBatch(keys.values.toSet(), scope);
      if (pages.isEmpty || !valid()) return const {};
      final snapshots = <CreatorFeedStream, MixedFeedSnapshot>{
        for (final entry in keys.entries)
          if (current(entry.key) && pages[entry.value] != null)
            entry.key: pages[entry.value]!,
      };
      await _rememberSeen([
        for (final snapshot in snapshots.values)
          for (final row in snapshot.works) WorkRef(id, '${row['id']}'),
      ], () {});
      return valid() ? snapshots : const {};
    } catch (error) {
      assert(() {
        debugPrint('Mixed feed cache read: ${error.runtimeType}');
        return true;
      }());
      return const {};
    }
  }

  Future<void> _writeCache(
    CreatorFeedStream stream,
    List<SourceWork> works,
    bool head,
    bool Function() current,
  ) async {
    try {
      if (!current() || works.isEmpty || _feedPolicy.cacheBytes == 0) return;
      final cache = await widget.registry.mixedFeedCache;
      if (cache == null || !current()) return;
      final generation = cache.generation;
      final account = stream.binding.account;
      final revision = widget.registry.store.secrets.revision(
        account.instanceId,
      );
      final scope = await _cacheScope(stream, revision);
      if (scope == null) return;
      await cache.write(
        key: mixedFeedStreamKey(
          account.instanceId,
          account.creatorId,
          stream.entry,
        ),
        instance: account.instanceId,
        scope: scope,
        works: works,
        head: head,
        byteBudget: () => _feedPolicy.cacheBytes,
        current: () =>
            current() &&
            cache.generation == generation &&
            _cacheContextCurrent(stream, revision),
      );
    } catch (error) {
      assert(() {
        debugPrint('Mixed feed cache write: ${error.runtimeType}');
        return true;
      }());
    }
  }

  final _seenRefs = <String, WorkRef>{};
  final _seenCurrent = <String, bool>{};
  final _seenAtPublication = <String, bool>{};
  int _seenReadVersion = 0;
  bool _seenDirty = false;
  bool _applySeenPending = false;
  int _timelineColumns = 4;
  bool get _seenFilterPending =>
      _settings['onlyUnseen'] == true &&
      _seenCurrent.entries.any((e) => e.value != _seenAtPublication[e.key]);

  Future<Map<String, dynamic>> _request(
    String id,
    String operation,
    Map<String, dynamic> parameters,
    PluginCancellation cancellation,
  ) async {
    final result = await widget.registry.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    cancellation.check();
    final refs = SourcePage.fromJson(
      id,
      result,
    ).works.map((w) => w.ref).toList();
    await _rememberSeen(refs, cancellation.check);
    return result;
  }

  Future<void> _rememberSeen(List<WorkRef> refs, void Function() check) async {
    if (!mounted || refs.isEmpty) return;
    if (_settings['onlyUnseen'] != true) {
      for (final ref in refs) {
        final key = mixedWorkKey(ref);
        _seenRefs[key] = ref;
        _seenAtPublication.putIfAbsent(key, () => false);
      }
      // Badges are optional metadata: publish the actual page immediately.
      // Only an enabled unseen filter needs this read before publication.
      if (_active) {
        unawaited(_readSeenBatch(refs));
      } else {
        _seenDirty = true;
      }
      return;
    }
    final states = await widget.registry.gallery.seen.states(refs);
    check();
    if (!mounted) return;
    for (final ref in refs) {
      final key = mixedWorkKey(ref);
      _seenRefs[key] = ref;
      _seenCurrent[key] = states[key] ?? false;
      // Existing published items keep their visibility until explicit apply.
      _seenAtPublication.putIfAbsent(key, () => states[key] ?? false);
    }
  }

  Future<void> _readSeenBatch(List<WorkRef> refs) async {
    final version = _seenReadVersion;
    try {
      final states = await widget.registry.gallery.seen.states(refs);
      // A later full read already includes these registered references.
      if (!mounted || version != _seenReadVersion) return;
      final changed = states.entries.any(
        (entry) => (_seenCurrent[entry.key] ?? false) != entry.value,
      );
      _seenCurrent.addAll(states);
      if (changed) {
        _grid = null;
        _refreshView();
      }
    } catch (e) {
      if (mounted && version == _seenReadVersion) setState(() => _error = e);
    }
  }

  Future<void> _readSeen({bool apply = false}) async {
    _applySeenPending |= apply;
    final version = ++_seenReadVersion;
    try {
      final states = await widget.registry.gallery.seen.states(
        _seenRefs.values,
      );
      if (!mounted || version != _seenReadVersion) return;
      final shouldApply = _applySeenPending;
      _seenDirty = false;
      _seenCurrent.addAll(states);
      _grid = null;
      if (shouldApply) {
        _applySeenPending = false;
        _seenAtPublication
          ..clear()
          ..addAll(_seenCurrent);
        _lastCoverage = null;
        _filterVersion++;
      }
      _refreshView(immediate: shouldApply);
      if (shouldApply && !_feed.stableTimeline) {
        _feed.applyPending(preserveOrder: true);
      }
    } catch (e) {
      if (mounted && version == _seenReadVersion) setState(() => _error = e);
    }
  }

  void _seenChanged() {
    final ref = widget.registry.gallery.seen.changedRef;
    if (ref != null) {
      // Recording one detail must not start a query for the entire mixed
      // feed on return. Keep publication visibility frozen until apply.
      if (_seenRefs.containsKey(mixedWorkKey(ref))) {
        unawaited(_readSeenBatch([ref]));
      }
      return;
    }
    _seenDirty = true;
    if (_active) unawaited(_readSeen());
  }

  PluginCancellation? _bindingCancellation;
  final _scroll = ScrollController();
  String _signature = '';
  List<(String, String)>? _sourceInputs;

  void _libraryChanged() {
    _sourceInputs = null;
    _selectionChanged();
  }

  final _specifications = <String, SourceDescription>{};
  String get _settingsKey => widget.scheme == null
      ? 'mixed/${widget.creatorId ?? 'all'}'
      : 'mixed/scheme/${widget.scheme!.id}';
  // The visibility predicate runs for every work in every source. Build the
  // effective preferences once per selection/display change.
  Map<String, dynamic>? _effectiveSettings;
  Map<String, dynamic> get _settings => _effectiveSettings ??= {
    ...widget.registry.gallery.hostDisplay(_settingsKey),
    if (!widget.registry.gallery.hasHostDisplay(_settingsKey))
      ...GalleryPreferences.normalize(widget.library.settings[_settingsKey]),
    'sort': 'newest',
    'mediaRange': 'image',
    for (final entry in jsonMap(widget.library.settings[_settingsKey]).entries)
      if (!GalleryPreferences.defaults.containsKey(entry.key))
        entry.key: entry.value,
    if (widget.scheme case final scheme?) ...{
      'sort': scheme.sort,
      'mediaRange': scheme.mediaRange,
    },
  };
  List<LibraryCreator> get _creators => widget.library.items
      .where((c) => widget.creatorId == null || c.id == widget.creatorId)
      .toList();
  Object? _error;
  final _loading = ValueNotifier<bool>(false);
  bool _preparing = false;
  void _setPreparing(bool value) {
    _preparing = value;
    _loading.value = value || _feed.busy;
  }

  TabController? _tab;
  double _readingOffset = 0;
  int _refreshVersion = 0;
  bool _pendingRefreshScroll = false;
  bool _userScrolled = false;
  bool _foreground = true, _routeVisible = true;
  bool _deferredFirstPages = false;
  bool get _active =>
      widget.enabled &&
      _foreground &&
      _routeVisible &&
      (_tab == null || _tab!.index == widget.activeTab);
  @override
  bool get wantKeepAlive => true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(
      widget.registry.gallery
          .migrateHostDisplay(
            _settingsKey,
            widget.library.settings[_settingsKey],
          )
          .catchError((Object error) {
            if (mounted) setState(() => _error = error);
          }),
    );
    _feed.addListener(_changed);
    widget.library.addListener(_libraryChanged);
    widget.registry.store.addListener(_selectionChanged);
    widget.registry.gallery.presentation.addListener(_selectionChanged);
    widget.registry.gallery.seen.addListener(_seenChanged);
    _scroll.addListener(_nearEnd);
  }

  @override
  void didUpdateWidget(covariant MixedCreatorBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selectionChanged =
        oldWidget.scheme != widget.scheme ||
        oldWidget.creatorId != widget.creatorId ||
        oldWidget.registry != widget.registry ||
        oldWidget.library != widget.library;
    if (selectionChanged) {
      _sourceInputs = null;
      _lastCoverage = null;
      _filterVersion++;
      _effectiveSettings = null;
    }
    if (oldWidget.enabled && !widget.enabled) {
      _bindingCancellation?.cancel(
        reason: PluginCancellationReason.selectionChanged,
      );
      _feed.pause();
      if (_preparing) _signature = '';
      _setPreparing(false);
    }
    _feed.setVisible(_active);
    _updateRefreshSchedule();
    if (oldWidget.scheme?.sort != widget.scheme?.sort ||
        oldWidget.scheme?.mediaRange != widget.scheme?.mediaRange) {
      _feed.applyPending(order: widget.scheme?.sort);
    }
    if (selectionChanged ||
        oldWidget.enabled != widget.enabled ||
        oldWidget.activeTab != widget.activeTab) {
      unawaited(_sync());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    final columns = resolveTimelineColumns(context, _timelineColumns);
    _feed.firstScreenSize = size.width > 0
        ? (size.height * columns / size.width).ceil() * columns
        : 1;
    final routeVisible = PrimaryPageScope.isActive(context);
    if (_routeVisible && !routeVisible && _feed.displayedWorks.isNotEmpty) {
      _feed.beginReading();
      _scrolling = false;
      if (_feed.hasPending) {
        scheduleMicrotask(() {
          if (mounted) _feed.publishAutomatically();
        });
      }
    }
    _routeVisible = routeVisible;
    final tab = DefaultTabController.maybeOf(context);
    if (!identical(tab, _tab)) {
      _tab?.removeListener(_tabChanged);
      _tab = tab;
      _tab?.addListener(_tabChanged);
    }
    _feed.setVisible(_active);
    _updateRefreshSchedule();
    if (_active && _pendingRefreshScroll) _scrollToLatest();
    Future.microtask(() {
      if (mounted && _active) unawaited(_sync());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _feed.setVisible(_active);
    _updateRefreshSchedule();
    if (_foreground && _active) {
      if (_deferredBuild) _refreshView();
      unawaited(_sync());
      _refreshIfDue();
    } else if (!_foreground && _feed.busy) {
      _feed.pause();
    }
  }

  void _tabChanged() {
    _feed.setVisible(_active);
    _updateRefreshSchedule();
    if (_active) {
      if (_deferredBuild) _refreshView();
      if (_pendingRefreshScroll) _scrollToLatest();
      unawaited(_sync());
    }
  }

  void _changed() {
    _lastCoverage = null;
    if (!mounted) return;
    _loading.value = _preparing || _feed.busy;
    if (_refreshVersion != _feed.refreshVersion) {
      _refreshVersion = _feed.refreshVersion;
      _readingOffset = 0;
      _userScrolled = false;
      _pendingRefreshScroll = true;
      _scrollToLatest();
    }
    final removed = _removalVersion != _feed.removalVersion;
    _removalVersion = _feed.removalVersion;
    _refreshView(immediate: removed);
  }

  // Offscreen progress can wait for activation. Revoked content cannot.
  void _refreshView({bool immediate = false}) {
    if (!immediate && !_active) {
      _deferredBuild = true;
      return;
    }
    setState(() {});
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_active ||
          !_pendingRefreshScroll ||
          _tab?.indexIsChanging == true) {
        return;
      }
      _pendingRefreshScroll = false;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      if (widget.nested) {
        final nested = context.findAncestorStateOfType<NestedScrollViewState>();
        for (final position
            in nested?.innerController.positions.toList() ??
                <ScrollPosition>[]) {
          if (identical(
            position.context.storageContext
                .findAncestorStateOfType<_MixedCreatorBrowserState>(),
            this,
          )) {
            position.jumpTo(position.minScrollExtent);
          }
        }
        if (nested?.outerController.hasClients == true) {
          nested!.outerController.jumpTo(0);
        }
      }
    });
  }

  void _selectionChanged() {
    _lastCoverage = null;
    _filterVersion++;
    _effectiveSettings = null;
    _updateRefreshSchedule();
    // Library, gallery and store changes can hide content immediately.
    _refreshView(immediate: true);
    unawaited(_sync());
  }

  Future<void> _sync({bool force = false}) async {
    final running = _syncSelection(force: force);
    if (!force || !_feed.mergingRefresh) return running;
    // Subsequent results use the new-work prompt. The refresh indicator
    // must not hold the user at the top for hundreds of unrelated authors.
    await Future.any([running, _feed.waitForRefreshHead()]);
  }

  Future<void> _continueSelection() async {
    if (_active) {
      final restore = _feed.restoreCache();
      if (restore != null) await restore;
    }
    if (_deferredFirstPages && _active) {
      _deferredFirstPages = false;
      await _feed.loadRound(firstPagesOnly: true, keepPosition: false);
    }
    _refreshIfDue();
    await _coverFirstPages();
  }

  Future<void> _syncSelection({required bool force}) async {
    if (force || _active && _seenDirty) unawaited(_readSeen(apply: force));
    if (!mounted) return;
    // Route and theme dependencies can fire repeatedly for the same bindings.
    // The library listener invalidates membership and per-author preferences.
    // Recheck source/account versions even when no store notification fired.
    final sources = [
      for (final i in widget.registry.store.metadataInstances)
        (i.id, widget.registry.browseSessionContext(i.id)),
    ];
    if (!force && _signature.isNotEmpty && listEquals(sources, _sourceInputs)) {
      return _continueSelection();
    }
    final settings = _settings;
    final preferences = widget.library.mixedPreferences;
    final selection = preferences.selection(_settingsKey);
    final accounts = <(String, CreatorAccount)>[
      for (final creator in _creators)
        if (selection.includesAuthor(creator.id))
          for (final a in creator.accounts)
            if (selection.includesAccount(a.id))
              if (widget.scheme == null ||
                  widget.scheme!.members.any(
                    (m) =>
                        m.matches(creator.id, a.id, a.instanceId, a.creatorId),
                  ))
                (creator.id, a),
    ];
    final sourceContexts = <String, String>{};
    String contextFor(String id) => sourceContexts.putIfAbsent(
      id,
      () => widget.registry.browseSessionContext(id),
    );
    final librarySettings = widget.library.settings;
    // Share a context once per source, not once per participating account.
    for (final (_, account) in accounts) {
      contextFor(account.instanceId);
    }
    final signature = jsonEncode([
      sourceContexts,
      widget.scheme?.members.map((m) => m.toJson()).toList(),
      if (widget.scheme == null) settings['memberStreams'],
      accounts.map((v) => [v.$1, v.$2.toJson()]).toList(),
      widget.registry.store.instances
          .map(
            (i) => [
              i.id,
              i.enabled,
              widget.registry.packages.isEnabled(i.pluginId),
              i.config,
              preferences.source(i.id),
            ],
          )
          .toList(),
      for (final creator in _creators)
        librarySettings[mixedAuthorScope(creator.id)],
    ]);
    _sourceInputs = sources;
    if (signature == _signature && !force) {
      return _continueSelection();
    }
    _signature = signature;
    _bindingCancellation?.cancel(
      reason: PluginCancellationReason.selectionChanged,
    );
    final cancel = _bindingCancellation = PluginCancellation();
    _setPreparing(true);
    _refreshView();
    // Cancel content immediately when its binding or account changes, including
    // the metadata/auth wait. An older response cannot revive removed content.
    final lookup = {for (final v in accounts) (v.$1, v.$2.id): v.$2};
    final enabled = {
      for (final i in widget.registry.store.metadataInstances)
        if (i.enabled && widget.registry.packages.isEnabled(i.pluginId)) i.id,
    };
    _feed.select(
      _feed.bindings
          .where((b) {
            final a = lookup[(b.creatorId, b.account.id)];
            return a != null &&
                enabled.contains(a.instanceId) &&
                (identical(a, b.account) ||
                    const DeepCollectionEquality().equals(
                      a.toJson(),
                      b.account.toJson(),
                    )) &&
                widget.registry.accountVersion(a.instanceId) == b.epoch &&
                contextFor(a.instanceId) == b.context;
          })
          .map((b) {
            final integration = _specifications[b.account.instanceId];
            final allowed = integration == null
                ? <CreatorWorkStream>[]
                : _entries(b.creatorId, b.account, integration);
            return CreatorFeedBinding(
              b.creatorId,
              b.account,
              b.streams.where((s) => allowed.any((a) => a.id == s.id)).toList(),
              epoch: b.epoch,
              context: b.context,
              cacheOnly: b.cacheOnly,
              notice: b.notice,
              reason: b.reason,
            );
          })
          .toList(),
    );
    if (!_active) {
      _signature = '';
      _setPreparing(false);
      return;
    }
    if (force) _feed.reset(latest: true);
    _feed.sort = '${settings['sort']}';
    final bindings = {for (final b in _feed.bindings) b.key: b};
    final groups = <String, List<(String, CreatorAccount)>>{};
    for (final value in accounts) {
      (groups[value.$2.instanceId] ??= []).add(value);
    }
    final orderedKeys = [
      for (final (creatorId, account) in accounts)
        jsonEncode([creatorId, account.id]),
    ];
    var pending = groups.length;
    var remaining = 20;
    final requests = <Future<void>>[];
    Future<void>? publish({bool load = true}) {
      if (!mounted || cancel.isCancelled) return null;
      _feed.select([
        for (final key in orderedKeys)
          if (bindings[key] case final binding?) binding,
      ]);
      if (!_active) {
        _deferredFirstPages = true;
        return null;
      }
      void loadFirstPages() {
        if (!load || !mounted || cancel.isCancelled || !_active) return;
        final interval = _refreshInterval;
        if (interval != null && !widget.registry.dataSaver()) {
          _feed.refreshDue(interval, DateTime.now());
        }
        final allowance = (remaining - pending.clamp(0, 2)).clamp(0, 20);
        final before = _feed.scheduledAccounts;
        requests.add(
          _feed.loadRound(
            firstPagesOnly: true,
            keepPosition: false,
            maxAccounts: allowance,
          ),
        );
        remaining -= _feed.scheduledAccounts - before;
      }

      final restore = _feed.restoreCache();
      if (restore != null) return restore.then((_) => loadFirstPages());
      loadFirstPages();
      return null;
    }

    await Future.wait(
      groups.entries.map((group) async {
        SourceDescription? description;
        SourceDescription? specification;
        Object? preparationError;
        final usable = group.value.any(
          (v) =>
              v.$2.bound &&
              !['conflict', 'identity_changed'].contains(v.$2.status),
        );
        final source = widget.registry.store.instances
            .where((i) => i.id == group.key)
            .firstOrNull;
        if (usable &&
            source != null &&
            source.enabled &&
            widget.registry.packages.isEnabled(source.pluginId)) {
          try {
            specification = await widget.registry.specification(
              group.key,
              cancellation: cancel,
            );
            if (cancel.isCancelled || !mounted) return;
            _specifications[group.key] = specification;
            widget.onSpecifications?.call(Map.unmodifiable(_specifications));
            final participates = group.value.any(
              (value) =>
                  _entries(value.$1, value.$2, specification!).isNotEmpty,
            );
            // Revoking a session rebuilds this page synchronously. Do not
            // reschedule all of its authors until explicit refresh or login.
            final denied = widget.registry.accountAccessFailure(group.key);
            if (participates && denied != null && !force) throw denied;
            final validated = widget.registry.cachedDescription(group.key);
            if (participates &&
                validated == null &&
                !force &&
                widget.registry.useHostPersistence &&
                _feedPolicy.cacheBytes > 0) {
              final cachedContext = widget.registry.browseSessionContext(
                group.key,
              );
              for (final (creatorId, account) in group.value) {
                if (!account.bound ||
                    ['conflict', 'identity_changed'].contains(account.status)) {
                  continue;
                }
                final entries = _entries(creatorId, account, specification);
                if (entries.isEmpty) continue;
                final binding = CreatorFeedBinding(
                  creatorId,
                  account,
                  entries,
                  epoch: widget.registry.accountVersion(account.instanceId),
                  context: cachedContext,
                  cacheOnly: true,
                );
                bindings.putIfAbsent(binding.key, () => binding);
              }
              final restore = publish(load: false);
              if (restore != null) await restore;
              if (cancel.isCancelled || !mounted) return;
            }
            description = participates
                ? validated ??
                      await _feed.prepareInstance(
                        group.key,
                        () => widget.registry.descriptionFor(
                          group.key,
                          cancellation: cancel,
                        ),
                        cancel,
                      )
                : specification;
          } catch (error) {
            if (cancel.isCancelled || !mounted) return;
            preparationError = error;
          }
        }
        if (cancel.isCancelled || !mounted) return;
        // Read again after preparation, then share only inside this
        // synchronous pass. A later async pass must recheck authorization.
        final instance = widget.registry.store.metadata(group.key);
        final liveContext = widget.registry.browseSessionContext(group.key);
        final rejected = widget.registry.accountAccessFailure(group.key);
        for (final (creatorId, account) in group.value) {
          Object? notice;
          MixedAccountState? reason;
          var entries = <CreatorWorkStream>[];
          var cacheOnly = false;
          if (!account.bound) {
            reason = MixedAccountState.unbound;
            notice = ht('hPublicLinkIsNotLinkedToA221');
          } else if (instance == null ||
              !instance.enabled ||
              !widget.registry.packages.isEnabled(instance.pluginId)) {
            notice = ht('hSourceDisabledOrRemovedLinksRetained311');
            reason = MixedAccountState.unavailable;
          } else if ([
            'conflict',
            'identity_changed',
          ].contains(account.status)) {
            notice = ht('hResolveAccountLinkConflictsFirst389');
            reason = MixedAccountState.unavailable;
          } else {
            if (preparationError != null) {
              notice = preparationError;
              reason = MixedAccountState.failed;
              final previous =
                  bindings[CreatorFeedBinding(
                    creatorId,
                    account,
                    const [],
                  ).key];
              if (previous != null &&
                  previous.context == liveContext &&
                  rejected == null &&
                  !(preparationError is PluginExecutionException &&
                      const {
                        'auth',
                        'auth_changed',
                        'permission',
                        'forbidden',
                      }.contains(preparationError.code))) {
                entries = previous.streams;
                cacheOnly = true;
              }
            } else {
              entries = description == null
                  ? []
                  : _entries(creatorId, account, description);
              if (entries.isEmpty) {
                reason = description?.creatorStreams.isNotEmpty == true
                    ? MixedAccountState.optedOut
                    : MixedAccountState.unsupported;
                notice = description?.creatorStreams.isNotEmpty == true
                    ? ht('hMixedNotParticipating')
                    : ht('hThisSourceHasNotDeclaredAggregatableCreator133');
              }
            }
          }
          final binding = CreatorFeedBinding(
            creatorId,
            account,
            entries,
            epoch: widget.registry.accountVersion(account.instanceId),
            context: liveContext,
            cacheOnly: cacheOnly,
            notice: notice,
            reason: reason,
          );
          bindings[binding.key] = binding;
        }
        pending--;
        final restore = publish();
        if (restore != null) await restore;
      }),
    );
    if (!mounted || cancel.isCancelled) return;
    _setPreparing(false);
    _error = null;
    _refreshView();
    try {
      await Future.wait(requests);
    } finally {
      if (force && mounted && !cancel.isCancelled) _feed.finishRefresh();
    }
    if (!cancel.isCancelled) await _coverFirstPages();
  }

  // Share the author's existing first round. Don't wait for unrelated
  // accounts to finish, and never block an older work absent from the head.
  Future<Map<String, dynamic>?> _recoverAsset(
    AssetRef asset,
    CancelToken token,
  ) async {
    bool current() =>
        mounted &&
        _active &&
        !token.isCancelled &&
        !widget.registry.dataSaver() &&
        _feed.contains(asset.work);
    if (!current()) return null;
    Map<String, dynamic>? live() {
      final data = _feed.publishedAsset(asset);
      return data == null ? null : sourceThumbnailHint(data);
    }

    final present = live();
    if (present != null || !_feed.thumbnailRecoveryPending(asset.work)) {
      return present;
    }
    final ready = Completer<void>();
    void check() {
      if (!ready.isCompleted &&
          (!current() ||
              !_feed.thumbnailRecoveryPending(asset.work) ||
              live() != null)) {
        ready.complete();
      }
    }

    _feed.addListener(check);
    final timer = Timer(const Duration(milliseconds: 1200), () {
      if (!ready.isCompleted) ready.complete();
    });
    try {
      if (_feed.recoverThumbnail(asset.work)) unawaited(_coverFirstPages());
      check();
      await Future.any<void>([
        ready.future,
        token.whenCancel.then<void>((_) {}),
      ]);
      return current() ? live() : null;
    } finally {
      timer.cancel();
      _feed.removeListener(check);
    }
  }

  Future<void> _coverFirstPages() => _feed.coverFirstPages(
    shouldContinue: () => mounted && _active && !widget.registry.dataSaver(),
  );

  List<CreatorWorkStream> _entries(
    String creator,
    CreatorAccount account,
    SourceDescription specification,
  ) {
    final allowed = widget.library.mixedPreferences
        .streams(
          account.instanceId,
          specification.creatorIntegration,
          creatorId: creator,
        )
        .where(specification.creatorStreams.contains)
        .toList();
    final scheme = widget.scheme;
    if (scheme == null) {
      final saved = jsonMaps(_settings['memberStreams'])
          .where(
            (m) =>
                m['creatorId'] == creator &&
                m['accountId'] == account.id &&
                m['instanceId'] == account.instanceId &&
                m['remoteId'] == account.creatorId,
          )
          .firstOrNull;
      return saved == null
          ? allowed
          : allowed
                .where((s) => (saved['streams'] as List? ?? []).contains(s.id))
                .toList();
    }
    final member = scheme.members
        .where(
          (m) => m.matches(
            creator,
            account.id,
            account.instanceId,
            account.creatorId,
          ),
        )
        .firstOrNull;
    return allowed
        .where((s) => member?.streams.contains(s.id) == true)
        .toList();
  }

  Future<void> _load() async {
    if (!_active || _preparing || _feed.busy) return;
    try {
      final atTop = _scroll.hasClients
          ? _scroll.offset < 32
          : _readingOffset < 32;
      await _feed.loadRound(keepPosition: !atTop);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _nearEnd() {
    if (widget.registry.dataSaver() || !_userScrolled || _preparing) return;
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 500 &&
        !_feed.busy &&
        _feed.hasMore) {
      unawaited(_load());
    }
  }

  Future<void> _save(String key, dynamic value) async {
    try {
      if (GalleryPreferences.defaults.containsKey(key)) {
        await widget.registry.gallery.setHostDisplay(_settingsKey, key, value);
      } else {
        await widget.library.setScopedSetting(_settingsKey, key, value);
      }
    } catch (e) {
      if (mounted) {
        showWowToast(context, sourceError(e), tone: WowToastTone.error);
      }
    }
  }

  Future<void> _retry(CreatorFeedStream stream) async {
    if (!mounted || !_foreground || !widget.enabled || stream.busy) return;
    // The status sheet hides the feed route. A retry is explicit user input,
    // so let the current round finish without dismissing the sheet.
    await _feed.retryStream(stream, allowHidden: true);
  }

  Widget _seenOptions(VoidCallback refresh) => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: SwitchListTile(
              title: Text(ht('hOnlyUnseen')),
              value: _settings['onlyUnseen'] == true,
              onChanged: (value) async {
                await _save('onlyUnseen', value);
                await _readSeen(apply: true);
                refresh();
              },
            ),
          ),
          IconButton(
            tooltip: ht('hSettingsHelp'),
            icon: const Icon(Icons.help_outline),
            onPressed: () => showWowFormSheet<void>(
              context: context,
              builder: (context) => WowFormSheet.fields(
                title: ht('hOnlyUnseen'),
                content: Text(ht('hSeenFilterHint')),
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
      ),
    ],
  );

  Widget _options() => GalleryOptionsButton.declarative(
    spec: GalleryOptionsSpec(
      sections: [
        GalleryOptionsSectionSpec(
          id: 'filter',
          label: ht('rFilter404'),
          icon: Icons.filter_alt_outlined,
          builder: (context, refresh) => ListenableBuilder(
            listenable: widget.library,
            builder: (context, _) {
              if (widget.scheme != null) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _seenOptions(refresh),
                    MixedFeedSettings(widget.registry, widget.library),
                    if (widget.onManage != null)
                      ListTile(
                        leading: const Icon(Icons.edit_outlined),
                        title: Text(ht('hMixedSchemeLibrary')),
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onManage!();
                        },
                      ),
                  ],
                );
              }
              final selection = widget.library.mixedPreferences.selection(
                _settingsKey,
              );
              final sourceIds = _creators
                  .expand((c) => c.accounts)
                  .where((a) => a.bound)
                  .map((a) => a.instanceId)
                  .toSet();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _seenOptions(refresh),
                  MixedFeedSettings(widget.registry, widget.library),
                  if (widget.creatorId != null)
                    ExpansionTile(
                      key: PageStorageKey(
                        'mixed-overrides/${widget.creatorId}',
                      ),
                      title: Text(ht('hMixedAuthorSettings')),
                      subtitle: Text(ht('hMixedAuthorOverridesHint')),
                      children: [
                        for (final instance
                            in widget.registry.store.instances.where(
                              (i) => sourceIds.contains(i.id),
                            ))
                          if (_specifications[instance.id]
                                  ?.creatorIntegration
                                  .streams
                                  .isNotEmpty ==
                              true)
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                children: [
                                  Text(instance.name),
                                  MixedCreatorSettings(
                                    widget.library,
                                    instance.id,
                                    _specifications[instance.id]!
                                        .creatorIntegration,
                                    creatorId: widget.creatorId,
                                  ),
                                ],
                              ),
                            ),
                      ],
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: ht('hMediaScopeLoadedResults343'),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          key: const ValueKey('mixed-media-range'),
                          isExpanded: true,
                          value:
                              const {
                                'image',
                                'video',
                                'all',
                              }.contains(_settings['mediaRange'])
                              ? '${_settings['mediaRange']}'
                              : 'image',
                          items: [
                            for (final entry in {
                              'image': ht('hImage500'),
                              'video': ht('hVideo447'),
                              'all': ht('hAll400'),
                            }.entries)
                              DropdownMenuItem(
                                value: entry.key,
                                child: Text(entry.value),
                              ),
                          ],
                          onChanged: (value) async {
                            if (value == null) return;
                            await _save('mediaRange', value);
                            _feed.applyPending();
                            refresh();
                          },
                        ),
                      ),
                    ),
                  ),
                  ListTile(
                    title: Text(ht('hParticipatingCreatorsAndAccounts91')),
                  ),
                  MixedParticipantLoader(
                    widget.registry,
                    key: ValueKey('mixed-participants/$_settingsKey'),
                    builder: (catalog) => MixedParticipantPicker(
                      creators: _creators,
                      catalog: catalog,
                      onIncludeAll: () =>
                          widget.library.includeMixedMembers(_settingsKey, {
                            for (final c in _creators)
                              if (c.accounts.any(
                                (a) => catalog.describe(a).selectable,
                              ))
                                c.id: c.accounts
                                    .where(
                                      (a) => catalog.describe(a).selectable,
                                    )
                                    .toList(),
                          }),
                      isSelected: (c, a) =>
                          selection.includesAuthor(c.id) &&
                          selection.includesAccount(a.id),
                      onChanged: (c, accounts, value, {required bool author}) =>
                          widget.library.setMixedMembers(
                            _settingsKey,
                            c.id,
                            accounts,
                            value,
                            authorSelected: author || value ? value : null,
                            eligibleAccounts: c.accounts
                                .where((a) => catalog.describe(a).selectable)
                                .toList(),
                          ),
                      onLink: (c, a) async {
                        await editCreatorAccount(
                          context,
                          widget.registry.creatorMapping(widget.library),
                          c.id,
                          account: a,
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        if (widget.scheme == null)
          GalleryOptionsSectionSpec(
            id: 'sort',
            label: ht('rSort333'),
            icon: Icons.swap_vert_rounded,
            builder: (context, refresh) => WowOptionSectionCard(
              title: ht('hSortLoadedWorksOnly280'),
              subtitle: ht('hPublicationAndCollectionDatesDifferBySite216'),
              icon: Icons.swap_vert_rounded,
              child: GalleryOptionChoice<String>(
                title: ht('hOrder464'),
                value: _feed.sort,
                options: {
                  'newest': ht('hNewestFirst438'),
                  'oldest': ht('hOldestFirst437'),
                  'arrival': ht('hLoadOrder268'),
                  'balanced': ht('hAuthorBalancedOrder'),
                },
                onChanged: (v) {
                  _feed.applyPending(order: v);
                  unawaited(_save('sort', v));
                  refresh();
                },
              ),
            ),
          ),
        GalleryOptionsSectionSpec(
          id: 'display',
          label: ht('rDisplay566'),
          icon: Icons.palette_outlined,
          builder: (context, refresh) =>
              GalleryBrowseDisplay.host(widget.registry, _settingsKey),
        ),
      ],
    ),
  );
  Future<void> _showStatuses() => showWowFormSheet<void>(
    context: context,
    builder: (context) => SizedBox(
      height: MediaQuery.sizeOf(context).height * .8,
      child: ListenableBuilder(
        listenable: _feed,
        builder: (context, _) => _statuses(context),
      ),
    ),
  );

  MixedFeedCoverage? _lastCoverage;
  int? _coverageVisibility;

  MixedFeedCoverage _coverage() {
    // Rebuilds for routing, theme and layout do not change account status.
    // A source can update visibility without notifying the gallery.
    final revision = widget.registry.sourceVisibilityRevision;
    if (_coverageVisibility == revision && _lastCoverage != null) {
      return _lastCoverage!;
    }
    _coverageVisibility = revision;
    final selection = widget.library.mixedPreferences.selection(_settingsKey);
    return _lastCoverage = _feed.coverage(
      _creators,
      included: (c, a) =>
          selection.includesAuthor(c) &&
          selection.includesAccount(a.id) &&
          (widget.scheme == null ||
              widget.scheme!.members.any(
                (m) => m.matches(c, a.id, a.instanceId, a.creatorId),
              )),
    );
  }

  String _coverageLabel(MixedFeedCoverage coverage) {
    final failed = coverage.count(MixedAccountState.failed);
    return ht(failed == 0 ? 'hMixedCoverageAuthors' : 'hMixedCoverageIssues', [
      coverage.checkedAuthors,
      coverage.participatingAuthors,
      if (failed > 0) failed,
    ]);
  }

  Widget _statuses(BuildContext context) {
    final coverage = _coverage();
    const labels = {
      MixedAccountState.failed: 'hMixedFailed',
      MixedAccountState.excluded: 'hMixedExcluded',
      MixedAccountState.unbound: 'hMixedUnbound',
      MixedAccountState.unsupported: 'hMixedUnsupported',
      MixedAccountState.unavailable: 'hMixedUnavailable',
      MixedAccountState.optedOut: 'hMixedOptedOut',
      MixedAccountState.waiting: 'hMixedWaiting',
      MixedAccountState.loading: 'hMixedLoading',
      MixedAccountState.empty: 'hMixedEmpty',
      MixedAccountState.displayed: 'hMixedDisplayed',
      MixedAccountState.pending: 'hMixedPending',
    };
    String summary(MixedFeedCoverage group) => [
      for (final state in labels.keys)
        if (group.count(state) > 0)
          '${ht(labels[state]!)} ${HostStrings.number(group.count(state))}',
    ].join(' · ');

    // Match by library identity, not a display name or a site-specific user id.
    final accounts = coverage.accounts
        .where((a) => a.account.bound || a.state == MixedAccountState.unbound)
        .groupListsBy((a) => a.creatorId);
    final authors = _creators.where((c) => accounts.containsKey(c.id)).toList();
    final allBindings = _feed.bindings;
    final bindings = allBindings.groupListsBy((b) => b.creatorId);
    // A single denied source can affect many collapsed authors.
    final denied = allBindings
        .where((b) => b.reason == MixedAccountState.failed)
        .map((b) => b.account.instanceId)
        .toSet()
        .where((id) => widget.registry.accountAccessFailure(id) != null);
    final streams = _feed.streams.groupListsBy((s) => s.binding.creatorId);
    final theme = Theme.of(context);
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 16),
      itemCount: authors.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _coverageLabel(coverage),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  ht('hAccountsDestinationsLoaded16', [
                    coverage.participatingAccounts,
                    coverage.loadedEntries,
                    coverage.entries,
                  ]),
                ),
                if (coverage.accounts.isNotEmpty)
                  Text(summary(coverage), style: theme.textTheme.bodySmall),
                for (final source in denied)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: SourceIdentityIcon(source),
                    title: Text(
                      widget.registry.store.metadata(source)?.name ??
                          ht('hMixedFailed'),
                    ),
                    subtitle: Text(ht('hMappingAccess')),
                  ),
              ],
            ),
          );
        }
        final creator = authors[i - 1];
        final id = creator.id;
        final group = MixedFeedCoverage(accounts[id]!);
        final failed = group.count(MixedAccountState.failed) != 0;
        return ExpansionTile(
          key: PageStorageKey('mixed-status-author:$id'),
          shape: const Border(),
          collapsedShape: const Border(),
          expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
              ? AnimationStyle.noAnimation
              : null,
          leading: ExcludeSemantics(
            child: SelectableCreatorAvatar(
              registry: widget.registry,
              creator: SelectableCreator(key: id, name: creator.name),
              size: 40,
            ),
          ),
          title: Text(
            creator.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            summary(group),
            style: theme.textTheme.bodySmall?.copyWith(
              color: failed
                  ? theme.colorScheme.error
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
          childrenPadding: const EdgeInsets.only(left: 16),
          children: [
            Builder(
              builder: (_) => _accountStatuses(
                id,
                group,
                bindings[id] ?? const [],
                streams[id] ?? const [],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _accountStatuses(
    String id,
    MixedFeedCoverage coverage,
    List<CreatorFeedBinding> bindings,
    List<CreatorFeedStream> streams,
  ) {
    final unbound = coverage.count(MixedAccountState.unbound);
    final prepared = {for (final binding in bindings) binding.account.id};
    Widget manage() => TextButton(
      onPressed: () => _openStatusPage(hostCreatorPath(id)),
      child: Text(ht('hManageLinks233')),
    );
    return Column(
      children: [
        if (unbound > 0)
          ListTile(
            title: Text(
              '${ht('hMixedUnbound')} · ${HostStrings.number(unbound)}',
            ),
            trailing: manage(),
          ),
        for (final a in coverage.accounts)
          if (a.state == MixedAccountState.waiting &&
              !prepared.contains(a.account.id))
            ListTile(
              leading: SourceIdentityIcon(a.account.instanceId),
              title: Text(a.account.name),
              subtitle: Text(ht('hMixedWaiting')),
            )
          else if (a.state == MixedAccountState.excluded)
            ListTile(
              leading: SourceIdentityIcon(a.account.instanceId),
              title: Text(a.account.name),
              subtitle: Text(ht('hMixedExcluded')),
              trailing: manage(),
            ),
        for (final binding in bindings)
          if (binding.account.bound && binding.notice != null)
            ListTile(
              leading: SourceIdentityIcon(binding.account.instanceId),
              title: Text(binding.account.name),
              subtitle: Text(
                binding.reason == MixedAccountState.failed &&
                        widget.registry.accountAccessFailure(
                              binding.account.instanceId,
                            ) !=
                            null
                    ? ht('hMappingAccess')
                    : sourceError(binding.notice!),
              ),
              trailing: manage(),
            ),
        for (final stream in streams)
          ListTile(
            leading: SourceIdentityIcon(stream.binding.account.instanceId),
            onTap: () => _openStatusPage(
              browsePath(
                stream.binding.account.instanceId,
                stream.entry.operation,
                {
                  ...stream.entry.parameters,
                  'id': stream.binding.account.creatorId,
                },
              ),
            ),
            title: Text(
              [
                stream.binding.account.name,
                _streamLabel(stream),
                if (stream.entry.timestampKind == 'indexed')
                  ht('hMixedFeedIndexed'),
              ].join(' · '),
            ),
            subtitle: Text(
              stream.busy
                  ? ht('hLoading648')
                  : stream.error != null
                  ? '${stream.refreshPending ? '${ht('hMixedRefreshFailed')}\n' : ''}${sourceError(stream.error!)}'
                  : stream.paused
                  ? ht('hNoNewImagesInThreeConsecutivePages320')
                  : stream.done
                  ? ht('hEndOfLoadedResults581')
                  : stream.pendingHeadOverlap.isNotEmpty
                  ? ht('hMixedFeedHeadGap')
                  : stream.started
                  ? ht('hMoreCanBeLoaded295')
                  : ht('hNotLoadedYet428'),
            ),
            trailing: stream.error != null || stream.paused
                ? TextButton(
                    onPressed: () => _retry(stream),
                    child: Text(
                      stream.paused
                          ? ht('hFindMoreImages263')
                          : ht('hRetry659'),
                    ),
                  )
                : null,
          ),
      ],
    );
  }

  void _openStatusPage(String path) {
    Navigator.of(context).pop();
    unawaited(context.push(path));
  }

  String _streamLabel(CreatorFeedStream stream) =>
      widget.registry
          .cachedDescription(stream.binding.account.instanceId)
          ?.creatorIntegration
          .streams
          .where(
            (v) =>
                v.id == stream.entry.id &&
                v.operation == stream.entry.operation,
          )
          .firstOrNull
          ?.label ??
      hostLabel(stream.entry.label);
  // Keep the grid element and its prepared sequence across progress-only
  // updates. Its own gallery listener still handles live patches.
  Widget _workGrid(List<SourceWork> works) {
    final grid = _grid;
    if (grid != null &&
        identical(grid.mixedWorks, works) &&
        identical(grid.displayOverride, _settings) &&
        grid.chronological == (_feed.sort == 'newest')) {
      return grid;
    }
    return _grid = SourceWorkSliver.mixed(
      widget.registry,
      works,
      previewContextForWork: _feed.previewContextOf,
      sequenceChanges: _feed,
      displayOverride: _settings,
      preserveReadingPosition: true,
      chronological: _feed.sort == 'newest',
      isSeen: (work) => _seenCurrent[mixedWorkKey(work.ref)] == true,
      loadMore: _feed.loadSequence,
      loadedWorks: () => _feed.displayedWorks,
      loadedRefs: () => _feed.displayedWorks.map((work) => work.ref),
      isAllowed: _feed.contains,
      hasMore: () => _feed.hasMore || _feed.busy,
      continuation: () => _feed.continuation,
      resume: _feed.resumeSequence,
      onOpening: _feed.beginReading,
      creatorTap: (w) {
        final owner = _feed.ownerOf(w.ref);
        if (owner != null) {
          context.push(hostCreatorPath(owner));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    super.build(context);
    final pending = _feed.stableTimeline && !_feed.mergingRefresh
        ? _feed.pendingUpdates
        : 0;
    if (_active) _deferredBuild = false;
    final works = _feed.displayedWorks;
    final empty = works.isEmpty;
    final coverage = _feed.stableTimeline ? _coverage() : null;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is ScrollStartNotification &&
            _active &&
            n.depth == 0 &&
            n.dragDetails != null &&
            !empty) {
          _scrolling = true;
          _feed.resumeScrolling();
          _userScrolled = true;
        }
        if (n is ScrollEndNotification && n.depth == 0 && _scrolling) {
          _scrolling = false;
          if (_feed.hasPending) {
            scheduleMicrotask(() {
              if (mounted) _feed.publishAutomatically();
            });
          }
        }
        if (n is ScrollUpdateNotification && n.depth == 0) {
          _readingOffset = n.metrics.pixels;
          if (_userScrolled &&
              !widget.registry.dataSaver() &&
              n.metrics.extentAfter < 400 &&
              !_feed.busy &&
              !_preparing &&
              _feed.hasMore) {
            unawaited(_load());
          }
        }
        return false;
      },
      child: WorkSelectionHost(
        registry: widget.registry,
        scopeKey: 'mixed|${widget.scheme?.id ?? 'default'}',
        scrollController: _scroll,
        allLoadedWorks: () => _feed.works,
        child: TimelinePinchScaleWrapper(
          grid: gridPinchConfig(
            widget.registry.gallery,
            _settingsKey,
            _settings,
            host: true,
          ),
          enabled: _settings['layout'] == 'timeline',
          columns: resolveTimelineColumns(context, _timelineColumns),
          baseColumns: _timelineColumns,
          onColumnsChanged: (next) => setState(() => _timelineColumns = next),
          child: Stack(
            children: [
              RefreshIndicator(
                onRefresh: () => _sync(force: true),
                child: CustomScrollView(
                  controller: widget.nested ? null : _scroll,
                  key: PageStorageKey(_settingsKey),
                  // Keep nearby rows mounted across a short reversal.
                  scrollCacheExtent: widget.registry.dataSaver()
                      ? null
                      : const ScrollCacheExtent.viewport(1),
                  slivers: [
                    if (widget.nested)
                      SliverOverlapInjector(
                        handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                          context,
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const SizedBox(width: 12),
                              Expanded(
                                child: coverage == null
                                    ? InkWell(
                                        key: const ValueKey(
                                          'mixed-feed-details',
                                        ),
                                        onTap: _showStatuses,
                                        borderRadius: BorderRadius.circular(8),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          child: Text(
                                            ht(
                                              _feed.sort == 'newest'
                                                  ? 'hMixedFeedLatest'
                                                  : 'hMixedWorksLoadedResults257',
                                            ),
                                          ),
                                        ),
                                      )
                                    : Text(
                                        ht(
                                          _feed.sort == 'newest'
                                              ? 'hMixedFeedLatest'
                                              : 'hMixedWorksLoadedResults257',
                                        ),
                                      ),
                              ),
                              _options(),
                            ],
                          ),
                          SizedBox(
                            height: 4,
                            // A kept-alive tab must stop ticking even when its
                            // expensive content update is deferred.
                            child: ValueListenableBuilder<bool>(
                              valueListenable: _loading,
                              builder: (_, loading, _) => loading
                                  ? const LinearProgressIndicator()
                                  : const SizedBox.shrink(),
                            ),
                          ),
                          if (coverage != null)
                            InkWell(
                              key: const ValueKey('mixed-feed-details'),
                              onTap: _showStatuses,
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                child: Text(
                                  _coverageLabel(coverage),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            ),
                          if (empty && pending > 0)
                            TextButton(
                              onPressed: _feed.showLatest,
                              child: Text(ht('hMixedFeedAvailable')),
                            ),
                          if (!_feed.stableTimeline &&
                              !empty &&
                              (_preparing ||
                                  _feed.hasUnvisited ||
                                  _feed.bindings.any(
                                    (binding) =>
                                        binding.reason ==
                                        MixedAccountState.failed,
                                  ) ||
                                  _feed.streams.any(
                                    (stream) => stream.error != null,
                                  )))
                            Text(ht('hMixedFeedPartial')),
                          if (_seenFilterPending)
                            TextButton(
                              onPressed: () => _readSeen(apply: true),
                              child: Text(ht('hApplySeenFilter')),
                            ),
                          if (_error != null)
                            SourceFailure(
                              _error!,
                              retry: () => _sync(force: true),
                            ),
                          if (empty &&
                              !_preparing &&
                              !_feed.busy &&
                              _error == null &&
                              pending == 0 &&
                              !_feed.hasMore &&
                              !_feed.streams.any((s) => s.paused))
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                children: [
                                  Text(ht('hMixedEmpty')),
                                  if (_feed.bindings.isEmpty &&
                                      widget.onManage != null)
                                    TextButton(
                                      onPressed: widget.onManage,
                                      child: Text(ht('hMixedSchemeLibrary')),
                                    )
                                  else
                                    TextButton(
                                      onPressed: _showStatuses,
                                      child: Text(
                                        ht(
                                          'hParticipatingCreatorsAndAccounts91',
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    ThumbnailRecoveryScope(
                      lookup: _recoverAsset,
                      pending: (ref) =>
                          _active &&
                          !widget.registry.dataSaver() &&
                          _feed.thumbnailRecoveryPending(ref),
                      request: (ref) {
                        if (_active &&
                            !widget.registry.dataSaver() &&
                            _feed.recoverThumbnail(ref)) {
                          unawaited(_coverFirstPages());
                        }
                      },
                      child: _workGrid(works),
                    ),
                    SliverLayoutBuilder(
                      builder: (context, bounds) => SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.only(
                            bottom: 16 + MediaQuery.paddingOf(context).bottom,
                            top: 8,
                          ),
                          child: Column(
                            children: [
                              if (_feed.busy)
                                Text(ht('hLoading649'))
                              else if (_feed.hasMore &&
                                  (widget.registry.dataSaver() ||
                                      works.isEmpty ||
                                      bounds.precedingScrollExtent <=
                                          bounds.viewportMainAxisExtent))
                                FilledButton.tonal(
                                  onPressed: _load,
                                  child: Text(ht('hLoadMore266')),
                                ),
                              if (!_feed.hasMore &&
                                  !_feed.busy &&
                                  _feed.streams.any((s) => s.paused))
                                TextButton(
                                  onPressed: () async {
                                    for (final s in _feed.streams.where(
                                      (s) => s.paused,
                                    )) {
                                      _feed.retry(s);
                                    }
                                    await _load();
                                  },
                                  child: Text(ht('hFindMoreImages263')),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!empty)
                Positioned.fill(
                  child: Consumer(
                    builder: (context, ref, _) => WowGalleryEdges(
                      tier: effectiveVisualQualityTier(context, ref),
                    ),
                  ),
                ),
              if (pending > 0 && !empty)
                Align(
                  alignment: Alignment.topCenter,
                  child: SafeArea(
                    bottom: false,
                    child: FilledButton.tonalIcon(
                      onPressed: _feed.showLatest,
                      icon: const Icon(Icons.arrow_upward),
                      label: Text(ht('hMixedFeedNewWorks', [pending])),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _tab?.removeListener(_tabChanged);
    WidgetsBinding.instance.removeObserver(this);
    _bindingCancellation?.cancel(reason: PluginCancellationReason.disposed);
    _feed.removeListener(_changed);
    _feed.dispose();
    _loading.dispose();
    _scroll.dispose();
    _refreshTimer?.cancel();
    widget.library.removeListener(_libraryChanged);
    widget.registry.store.removeListener(_selectionChanged);
    widget.registry.gallery.presentation.removeListener(_selectionChanged);
    widget.registry.gallery.seen.removeListener(_seenChanged);
    super.dispose();
  }
}
