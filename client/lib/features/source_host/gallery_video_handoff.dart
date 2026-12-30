part of 'gallery_video.dart';

/// Lends the visible player's ownership to detail and one fullscreen route.
/// This handle never resolves media or retains players independently of widgets.
class GalleryVideoHandle {
  GalleryVideoHandle({required this.restore});
  final bool Function() restore;
  _GalleryVideoState? _state;
  VideoPlaybackController? _creatorVisit;

  /// A visible frame or a terminal startup outcome ends the queued handoff.
  bool get handoffStartupSettled =>
      _state?._player?.firstFrameReady == true ||
      _state?._player?.error != null ||
      _state?._initialError != null ||
      _state?._formatDismissed == true;

  // A preview and its detail can share one player. Only the current owner
  // may claim the viewport while Android enters or displays PiP.
  bool get inSystemWindow =>
      _state?._ownsPlayback == true &&
      _state?._windows?.holds(
            _state?._player,
            WidgetsBinding.instance.lifecycleState,
          ) ==
          true;
  ({Duration position, bool Function() current})? _commentSeek;

  /// Queue a detail-only timestamp for this exact inline player. The caller
  /// activates it if the engine has not started yet.
  bool requestCommentSeek(Duration target, {required bool Function() current}) {
    _commentSeek = (position: target, current: current);
    return _state?._applyCommentSeek() ?? false;
  }

  Future<void> pause() async {
    final state = _state;
    if (state != null && state._ownsPlayback) await state._player?.pause();
  }

  /// Only an explicit visit from the playing video carries play intent back.
  /// The player may release its engine while covered, so resume through the
  /// normal viewport selection (inline) or the same controller (video feed).
  Future<void> visitCreator(
    Future<void> Function() navigate, {
    ValueChanged<bool>? reselect,
  }) async {
    final state = _state;
    final player = state?._player;
    if (state == null ||
        player == null ||
        !state._activePreview ||
        inSystemWindow ||
        player.completed) {
      await navigate();
      return;
    }
    final wasPlaying =
        !state._userPaused &&
        player.playbackRequested &&
        player.value?.isPlaying == true;
    if (!wasPlaying && (reselect == null || !player.firstFrameReady)) {
      await navigate();
      return;
    }

    final registry = state.widget.registry;
    final work = state.widget.work.ref;
    final session = registry.browseSessionContext(work.instanceId);
    final proxy = SystemProxyManager.instance.contextKey;
    var interrupted = false;
    final lifecycle = AppLifecycleListener(
      onInactive: () => interrupted = true,
    );
    // An inline detail loses viewport selection when the author covers it.
    // Keep its authorized stream paused instead of resolving a new pair of
    // DASH URLs on return. The pool may still evict it for another player.
    if (reselect != null) _creatorVisit = player;
    try {
      await navigate();
      // Router pop completes before the detail's ticker becomes active.
      await WidgetsBinding.instance.endOfFrame;
      if (interrupted ||
          !state.mounted ||
          state != _state ||
          state._player != player ||
          !state._ownsPlayback ||
          wasPlaying && state._userPaused ||
          player.error != null ||
          state.widget.registry != registry ||
          state.widget.work.instanceId != work.instanceId ||
          state.widget.work.id != work.id ||
          state._accountEpoch != registry.accountVersion(work.instanceId) ||
          session != registry.browseSessionContext(work.instanceId) ||
          proxy != SystemProxyManager.instance.contextKey ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(state.context)?.isCurrent != true) {
        return;
      }
      if (reselect != null) {
        // Reselecting a muted inline video normally allows autoplay.
        // A manual pause must survive the visit as well.
        if (!wasPlaying) state._preserveOnActivation = true;
        reselect(wasPlaying);
      } else if (state._activePreview) {
        await player.start();
      }
    } finally {
      if (_creatorVisit == player) _creatorVisit = null;
      lifecycle.dispose();
    }
  }

  GalleryVideoHandoff? capture({bool forFullscreen = false}) {
    final state = _state;
    final parent = state?._handoff;
    if (state == null ||
        !state._activePreview ||
        (parent != null &&
            (!forFullscreen ||
                !parent._owns(state) ||
                parent._parent != null)) ||
        state._player?.engine == null ||
        state._player!.loading ||
        state._initialError != null) {
      return null;
    }
    final handoff = GalleryVideoHandoff._(state);
    if (!handoff.current) return null;
    state._handoff = handoff;
    handoff._watch();
    return handoff;
  }
}

/// A route-scoped loan of an existing stream, never a reusable access receipt.
/// Fresh detail reads still run; only an accepted matching asset can claim it.
class GalleryVideoHandoff extends ChangeNotifier with WidgetsBindingObserver {
  GalleryVideoHandoff._(_GalleryVideoState source)
    : _source = source,
      _parent = source._handoff,
      player = source._player!,
      _formats = source._formats,
      _previewSelection = null,
      fromPreview = false,
      registry = source.widget.registry,
      workRef = source.widget.work.ref,
      assetId = SourceMediaItem.fromJson(source.widget.asset).id,
      _loop = SourceMediaItem.fromJson(source.widget.asset).loop,
      _context = source.widget.registry.browseSessionContext(
        source.widget.work.instanceId,
      ),
      _proxy = SystemProxyManager.instance.contextKey,
      _mask =
          source.widget.registry.gallery.display(
            source.widget.work.instanceId,
          )['restrictedMask'] ==
          true,
      userPaused = source._userPaused;

  GalleryVideoHandoff._preview(
    this.registry,
    SourceWork work,
    SourceMediaItem media,
    this.player,
    this._previewSelection,
  ) : _parent = null,
      _formats = null,
      fromPreview = true,
      workRef = work.ref,
      assetId = media.id,
      _loop = media.loop,
      _context = registry.browseSessionContext(work.instanceId),
      _proxy = SystemProxyManager.instance.contextKey,
      _mask =
          registry.gallery.display(work.instanceId)['restrictedMask'] == true,
      userPaused = true;

  GalleryVideoHandoff._queued(
    this.registry,
    SourceWork work,
    SourceMediaItem media,
    this.player,
    this._formats,
  ) : _parent = null,
      _previewSelection = null,
      fromPreview = false,
      workRef = work.ref,
      assetId = media.id,
      _loop = false,
      _context = registry.browseSessionContext(work.instanceId),
      _proxy = SystemProxyManager.instance.contextKey,
      _mask =
          registry.gallery.display(work.instanceId)['restrictedMask'] == true,
      userPaused = false;

  /// The caller owns the loan until it is offered to a detail route.
  static GalleryVideoHandoff? fromPreparedPreview(
    SourceRegistry registry,
    SourceWork work,
    SourceMediaItem media,
    VideoPlaybackController player,
    SourceMediaSelection? selection,
  ) {
    if (!player.canLendPreparedPreview ||
        player.reference.work.instanceId != work.instanceId ||
        player.reference.work.id != work.id ||
        player.reference.id != media.id ||
        selection?.catalog.sourcePreview == true ||
        (registry.gallery.display(work.instanceId)['restrictedMask'] == true &&
            work.rating != null &&
            !{
              'safe',
              'general',
              'g',
              's',
              'all',
            }.contains(work.rating!.toLowerCase()))) {
      return null;
    }
    final loan = GalleryVideoHandoff._preview(
      registry,
      work,
      media,
      player,
      selection,
    );
    return loan.current && player.offerPreparedPreview() ? loan : null;
  }

  final bool fromPreview;
  final SourceRegistry registry;
  // The feed remains the resource owner while detail lends to fullscreen.
  final GalleryVideoHandoff? _parent;
  final WorkRef workRef;
  final String assetId, _context, _proxy;
  final bool _loop, _mask;
  final VideoPlaybackController player;
  final _GalleryVideoFormats? _formats;
  final SourceMediaSelection? _previewSelection;
  SourceMediaSelection? get _selection =>
      _previewSelection ?? _formats?.selection(player.variantId);
  VideoPlaybackController? _promotedPreview;
  bool _watching = false;
  _GalleryVideoState? _source, _destination;
  Timer? _timer;
  ModalRoute<dynamic>? _route;
  Listenable? _changes;
  Future<void> Function()? _reload;
  bool _mounted = false, _accepted = false, _closed = false, _rejected = false;
  bool _parkedInMini = false;
  bool _previewForeground = true;
  bool userPaused;

  /// Opening detail is a foreground play request only for bounded previews.
  bool get playsPreviewOnEntry => fromPreview && _previewForeground;

  bool get returning => current && _route?.isActive == false;

  void bindRoute(ModalRoute<dynamic>? route) => _route = route;

  bool get current =>
      !_closed &&
      !_rejected &&
      (_parent?.current ?? true) &&
      registry.browseSessionContext(workRef.instanceId) == _context &&
      SystemProxyManager.instance.contextKey == _proxy &&
      !registry.accountNeedsLogin(workRef.instanceId) &&
      registry.store.metadata(workRef.instanceId)?.enabled == true &&
      registry.packages.isEnabled(
        registry.store.metadata(workRef.instanceId)!.pluginId,
      ) &&
      (registry.gallery.display(workRef.instanceId)['restrictedMask'] ==
              true) ==
          _mask &&
      _formatCurrent;

  bool get _formatCurrent {
    final selection = _selection;
    if (selection == null) return _formats == null;
    try {
      registry.checkMediaCatalogCurrent(selection.catalog);
      return true;
    } on PluginExecutionException {
      return false;
    }
  }

  void _watch() {
    if (_watching || _closed) return;
    _watching = true;
    _changes = Listenable.merge([
      registry.store,
      registry.gallery,
      registry.browsingPolicy,
    ])..addListener(_check);
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _check());
    // A caller which never mounts the detail route must not strand a loan.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_mounted) close();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void offerPreview() {
    if (fromPreview) _watch();
  }

  Future<bool> adoptPreview(
    VideoPlaybackController destination, {
    required SourceWork work,
    required Map<String, dynamic> asset,
    required SourceMediaSelection? selection,
    required bool Function() currentDestination,
  }) async {
    bool eligible() =>
        fromPreview &&
        _promotedPreview == null &&
        currentDestination() &&
        matches(registry, work, asset);
    final before = _previewSelection;
    if (!eligible() ||
        (before == null
            ? selection != null || player.variantId != destination.variantId
            : selection == null ||
                  _GalleryVideoFormats.identity(before) !=
                      _GalleryVideoFormats.identity(selection))) {
      return false;
    }
    final adopted = await destination.adoptPreparedPreview(
      player,
      current: eligible,
    );
    if (adopted) _promotedPreview = destination;
    return adopted;
  }

  void mount({required Future<void> Function() reload}) {
    if (_closed) return;
    _reload = reload;
    _mounted = true;
    _check();
  }

  bool _owns(_GalleryVideoState state) =>
      !_closed && !_rejected && identical(_destination, state);

  bool matches(
    SourceRegistry candidate,
    SourceWork work,
    Map<String, dynamic> asset,
  ) =>
      current &&
      _accepted &&
      identical(candidate, registry) &&
      work.instanceId == workRef.instanceId &&
      work.id == workRef.id &&
      SourceMediaItem.fromJson(asset).id == assetId;

  void acceptDetail(SourceWork work) {
    if (!current) return;
    final selection = _selection;
    final asset = work.instanceId == workRef.instanceId && work.id == workRef.id
        ? work.assets
              .where((a) => SourceMediaItem.fromJson(a).id == assetId)
              .firstOrNull
        : null;
    final media = asset == null ? null : SourceMediaItem.fromJson(asset);
    final rating = work.rating?.toLowerCase();
    final masked =
        _mask &&
        rating != null &&
        !{'safe', 'general', 'g', 's', 'all'}.contains(rating);
    if (media == null ||
        media.kind != SourceMediaKind.video ||
        media.loop != _loop ||
        !(selection == null
            ? media.playableVariants.any((v) => v.id == player.variantId)
            : media.hasFormatCatalog &&
                  selection.catalog.ref.work.instanceId == work.instanceId &&
                  selection.catalog.ref.work.id == work.id &&
                  selection.catalog.ref.id == media.id) ||
        masked) {
      reject();
      return;
    }
    _accepted = true;
  }

  Widget? placeholder(SourceWork work, Map<String, dynamic> asset) {
    if (!current ||
        work.instanceId != workRef.instanceId ||
        work.id != workRef.id ||
        SourceMediaItem.fromJson(asset).id != assetId) {
      return null;
    }
    final engine = player.engine;
    if (engine == null || !player.firstFrameReady) return null;
    return AspectRatio(
      aspectRatio: engine.value.aspectRatio,
      child: engine.view,
    );
  }

  bool _claim(_GalleryVideoState destination) {
    if (!matches(
          destination.widget.registry,
          destination.widget.work,
          destination.widget.asset,
        ) ||
        _destination != null) {
      return false;
    }
    _destination = destination;
    destination._handoff = this;
    return true;
  }

  void _detach(_GalleryVideoState state) {
    if (identical(_source, state)) _source = null;
    if (identical(_destination, state)) {
      userPaused = state._userPaused;
      _destination = null;
    }
  }

  void _check() {
    if (!_closed && !current) reject();
  }

  /// A part change ends this asset's loan without returning its old player.
  void retireForPartChange() {
    if (_closed) return;
    _parent?.retireForPartChange();
    _closed = true;
    _timer?.cancel();
    _changes?.removeListener(_check);
    WidgetsBinding.instance.removeObserver(this);
    final source = _source;
    for (final state in [_source, _destination]) {
      state?._player?.removeListener(state._changed);
    }
    if (source != null) {
      source._handoff = null;
      source._player = null;
      source._formats = null;
      source._userPaused = true;
      source._activated = true;
      source._formatDismissed = true;
      source._preserveOnActivation = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (source.mounted) source._changed();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    _source = _destination = null;
    _reload = null;
    if (_parent == null) {
      _formats?.dispose();
      player.dispose();
    }
    super.dispose();
  }

  void reject() {
    if (_closed || _rejected) return;
    _rejected = true;
    _timer?.cancel();
    unawaited(player.stop());
    unawaited(_promotedPreview?.stop());
    for (final state in [_source, _destination]) {
      if (state?.mounted != true) continue;
      state!._initialError = PluginExecutionException(
        ht('hAccountChangedPreparePlaybackAgain641'),
        code: 'auth_changed',
      );
      state._changed();
    }
    notifyListeners();
  }

  Future<void> pauseForDetailFailure() async {
    if (!current) return;
    userPaused = true;
    await player.pause();
  }

  Future<void> retryDetail() async {
    if (_closed || !_mounted || _route?.isCurrent != true) return;
    // A rejected loan cannot be reclaimed. Reload through SourceRegistry and
    // leave any subsequent playback to the newly accepted detail widgets.
    reject();
    await _reload?.call();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        !_closed &&
        player.pool.retained != player &&
        (_destination ?? _source)?._windows?.holds(player, state) != true) {
      _previewForeground = false;
      unawaited(player.pause());
    }
  }

  /// Called when the detail route is actually disposed, after its exit frames.
  void close() {
    if (!_parkedInMini) dispose();
  }

  void closeWindow() {
    _parkedInMini = false;
    // Closing the window is terminal. A former preview must not reacquire
    // the stopped decoder while the source card becomes visible.
    retireForPartChange();
  }

  @override
  void dispose() {
    if (_closed) return;
    final valid = current;
    _closed = true;
    _timer?.cancel();
    _changes?.removeListener(_check);
    WidgetsBinding.instance.removeObserver(this);
    userPaused = _destination?._userPaused ?? userPaused;
    final source = _source;
    // Route disposal finalizes a locked widget tree. Return ownership after
    // that frame, when the revealed card can measure its actual viewport.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (source?.mounted == true) {
        source!._handoff = _parent;
        source._userPaused = userPaused;
        source._activated = true;
        final visible = source.widget.handle?.restore() == true;
        source._preserveOnActivation =
            valid && visible && !source.widget.active;
        if (!valid || !visible) unawaited(player.stop());
        source._changed();
      } else if (_parent case final parent?) {
        // A removed detail widget cannot reclaim the child loan. Its parent
        // still owns the stream and will return/dispose it with the detail route.
        if (identical(parent._destination, source)) parent._destination = null;
        parent.userPaused = true;
        unawaited(player.pause());
      } else {
        _formats?.dispose();
        player.dispose();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    _source = _destination = null;
    _reload = null;
    super.dispose();
  }
}

class GalleryVideoHandoffScope extends InheritedWidget {
  const GalleryVideoHandoffScope({
    required this.handoff,
    required super.child,
    super.key,
  });
  final GalleryVideoHandoff? handoff;
  static GalleryVideoHandoff? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<GalleryVideoHandoffScope>()
      ?.handoff;
  @override
  bool updateShouldNotify(GalleryVideoHandoffScope oldWidget) =>
      oldWidget.handoff != handoff;
}
