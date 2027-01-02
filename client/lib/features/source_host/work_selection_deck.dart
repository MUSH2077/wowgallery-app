part of 'work_selection_overlay.dart';

enum _StackPreviewExitAction {
  dismiss,
  continueMultiSelect,
  keepSelection,
  invalidated,
}

int _deckCacheWidth(SourceWork work, Size size, double dpr, int page) =>
    (computePreviewCardSize(work, size, page: page).width * dpr).round().clamp(
      180,
      1080,
    );

class _SelectionStackPreviewOverlay extends StatefulWidget {
  const _SelectionStackPreviewOverlay({
    required this.registry,
    required this.prefetcher,
    required this.controller,
    required this.singleQuickMode,
    required this.initialIndex,
    required this.originRect,
    required this.originViewportSize,
    required this.targetCapsuleRect,
    required this.batchActions,
    this.originCover,
    this.onBeginClose,
  });

  final SourceRegistry registry;
  final WorkMultiPagePrefetcher prefetcher;
  final WorkSelectionController controller;
  final bool singleQuickMode;
  final int initialIndex;
  final Rect? originRect;
  final Size originViewportSize;
  final Rect? Function() targetCapsuleRect;
  final List<WorkBatchAction> batchActions;
  final GalleryPreviewOrigin? originCover;
  final VoidCallback? onBeginClose;

  @override
  State<_SelectionStackPreviewOverlay> createState() =>
      _SelectionStackPreviewOverlayState();
}

class _SelectionStackPreviewOverlayState
    extends State<_SelectionStackPreviewOverlay>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _open;
  late final AnimationController _drill;
  late final AnimationController _fan;
  late final AnimationController _spring;
  late final PageController _workPages;
  final _assetPages = PageController(keepPage: false);
  ({(String, int) key, GalleryPreviewOrigin? Function() capture})?
  _activeCapture;

  GalleryPreviewOrigin? _capture((String, int) key) {
    final active = _activeCapture;
    return active?.key == key ? active?.capture() : null;
  }

  final _revealed = <String>{};
  final _deniedMedia = <(String, int)>{};
  final _mediaCancel = CancelToken();
  late final Map<String, WorkPreviewBinding> _bindings;
  ModalRoute<Object?>? _route;
  late int _workIndex;
  late List<SourceWork> _selectedWorks;
  late final Listenable _motion;
  int _pageIndex = 0;
  bool _expanded = false;
  bool _closing = false;
  bool _invalid = false;
  bool _openingDetail = false;
  Future<void>? _videoRelease;
  bool _removing = false;
  bool _horizontalScrolling = false;
  bool _started = false;
  int _pageCount = 0;
  double _dragY = 0;
  double _closingY = 0;
  double _drillY = 0;
  double? _closingWorkPage;
  double? _returningAssetPage;
  GalleryWorkPreviewSession? _video;
  (String, int)? _videoKey;

  List<SourceWork> get _works => _selectedWorks;
  SourceRegistry get _registry => widget.registry;
  bool get _showPages => widget.singleQuickMode || _expanded;
  bool get _busy =>
      _closing ||
      _invalid ||
      _removing ||
      _openingDetail ||
      _open.isAnimating ||
      _drill.isAnimating;
  _StackPreviewExitAction get _dismiss => widget.singleQuickMode
      ? _StackPreviewExitAction.dismiss
      : _StackPreviewExitAction.keepSelection;

  SourceWork? get _selected => _works.elementAtOrNull(_workIndex);
  SourceWork? get _current {
    final work = _selected;
    return work == null ? null : widget.prefetcher.resolved(work);
  }

  bool _obscured(SourceWork work) =>
      !_revealed.contains(workSelectionKey(work.ref)) &&
      isRestrictedPreviewWork(_registry, work);

  int _visiblePages(SourceWork work) =>
      _obscured(work) ? 1 : math.max(1, work.assets.length);

  @override
  void initState() {
    super.initState();
    final works = _selectedWorks = widget.controller.selectedWorks;
    _workIndex = widget.initialIndex.clamp(0, math.max(0, works.length - 1));
    _bindings = {
      for (final work in works)
        work.instanceId: workPreviewBinding(_registry, work.instanceId),
    };
    _workPages = PageController(initialPage: _workIndex);
    _open = AnimationController(vsync: this)..addStatusListener(_settled);
    _drill = AnimationController(vsync: this)..addStatusListener(_settled);
    _fan = AnimationController(vsync: this, value: 1);
    _spring = AnimationController(vsync: this)..addListener(_springTick);
    _pageCount = _current == null ? 1 : _visiblePages(_current!);
    final cover = widget.originCover;
    cover?.isVisible = () =>
        !_invalid && _valid && _current != null && !_obscured(_current!);
    widget.prefetcher.addListener(_dataChanged);
    widget.prefetcher.changes.addListener(_checkBinding);
    widget.controller.addListener(_selectionChanged);
    _motion = Listenable.merge([
      widget.controller,
      _open,
      _drill,
      _fan,
      _workPages,
      _assetPages,
    ]);
    WidgetsBinding.instance.addObserver(this);
  }

  bool get _valid =>
      !widget.prefetcher.disposed &&
      _works.isNotEmpty &&
      _bindings.entries.every(
        (e) => e.value == workPreviewBinding(_registry, e.key),
      );

  void _selectionChanged() {
    _selectedWorks = widget.controller.selectedWorks;
    _checkBinding();
  }

  void _checkBinding() {
    if (_invalid || _valid) return;
    _invalidate();
  }

  void _invalidate() {
    if (_invalid) return;
    _invalid = true;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      setState(() {});
    }
    _stopVideo();
    _mediaCancel.cancel();
    widget.prefetcher.cancelAll();
    widget.originCover?.endFlight();
    final route = _route;
    final navigator = route?.navigator;
    // Store changes can be emitted during build or while an action sheet
    // covers the deck. Retire this route by identity after that frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && route?.isActive == true) {
        navigator?.removeRoute(route!, _StackPreviewExitAction.invalidated);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _invalidate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (_started) return;
    _started = true;
    final reduced = MediaQuery.disableAnimationsOf(context);
    Duration motion(int ms) => Duration(milliseconds: reduced ? 0 : ms);
    _open
      ..duration = motion(widget.singleQuickMode ? 360 : 560)
      ..reverseDuration = motion(widget.singleQuickMode ? 300 : 500);
    _drill
      ..duration = motion(340)
      ..reverseDuration = motion(300);
    _fan.duration = motion(320);
    _spring.duration = motion(260);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _invalid || _closing) return;
      _checkBinding();
      if (_invalid) return;
      if (!reduced) widget.originCover?.beginFlight();
      _prefetchVisible();
      unawaited(_open.forward());
    });
    if (reduced) _open.value = 1;
  }

  void _request(SourceWork work, {int start = 0, bool priority = false}) {
    if (_invalid || !_valid) return;
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    widget.prefetcher.request(
      work,
      context: context,
      cacheWidth: (work, page) => _deckCacheWidth(work, size, dpr, page),
      revealed: _revealed.contains(workSelectionKey(work.ref)),
      start: start,
      priority: priority,
    );
  }

  void _prefetchVisible() {
    final work = _current;
    if (work == null) return;
    if (_showPages) {
      _request(work, start: _pageIndex, priority: true);
    } else {
      final works = _works;
      for (
        var i = _workIndex;
        i < math.min(works.length, _workIndex + 3);
        i++
      ) {
        _request(works[i], priority: i == _workIndex);
      }
    }
  }

  void _dataChanged() {
    if (!mounted || _closing || _invalid) return;
    _checkBinding();
    if (_invalid) return;
    final work = _current;
    if (work == null) return;
    if (_obscured(work)) {
      widget.originCover?.dispose();
      _stopVideo();
    }
    final count = _visiblePages(work);
    if (_showPages && count > _pageCount && _pageCount <= 1) {
      unawaited(_fan.forward(from: 0));
    }
    _pageCount = count;
    setState(() => _pageIndex = _pageIndex.clamp(0, count - 1));
    _syncVideo();
  }

  void _settled(AnimationStatus status) {
    if (!status.isAnimating && !_closing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncVideo();
      });
    }
  }

  void _denyMedia((String, int) key) {
    if (!mounted || _invalid || _deniedMedia.contains(key)) return;
    setState(() => _deniedMedia.add(key));
  }

  void _stopVideo() {
    final session = _video;
    _video = null;
    _videoKey = null;
    if (session != null) {
      final older = _videoRelease;
      final stopped = session.close();
      _videoRelease = Future.wait([
        if (older != null) older,
        stopped,
      ]).whenComplete(() => session.origin?.dispose());
    }
  }

  void _syncVideo() {
    if (_busy || !_open.isCompleted || _horizontalScrolling || _dragY != 0) {
      return;
    }
    final work = _current;
    final page = _showPages ? _pageIndex : 0;
    final asset = work?.assets.elementAtOrNull(page);
    final canPlay =
        work != null &&
        !_obscured(work) &&
        asset != null &&
        SourceMediaItem.fromJson(asset).kind == SourceMediaKind.video &&
        SourceMediaPolicy(
          _registry.cachedDescription(work.instanceId),
        ).forItem(SourceMediaItem.fromJson(asset), SourceMediaUse.preview) &&
        _registry.gallery.display(work.instanceId)['videoPreviewMode'] ==
            'playback';
    if (!canPlay) {
      if (_video != null) setState(_stopVideo);
      return;
    }
    final key = (workSelectionKey(work.ref), page);
    if (_videoKey == key && _video?.current == true) return;
    _stopVideo();
    final origin = _capture(key);
    final session = GalleryWorkPreviewSession(
      _registry,
      work,
      initialPage: page,
      origin: origin,
      revealed: _revealed.contains(key.$1),
      onCoverDenied: () => _denyMedia(key),
    );
    if (!session.current) {
      origin?.dispose();
      return;
    }
    setState(() {
      _video = session;
      _videoKey = key;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.prefetcher.removeListener(_dataChanged);
    widget.prefetcher.changes.removeListener(_checkBinding);
    widget.controller.removeListener(_selectionChanged);
    _stopVideo();
    _mediaCancel.cancel();
    widget.originCover?.dispose();
    _workPages.dispose();
    _assetPages.dispose();
    _open.dispose();
    _drill.dispose();
    _fan.dispose();
    _spring.dispose();
    super.dispose();
  }

  Future<bool> _close(_StackPreviewExitAction action) async {
    if (_closing || _invalid) return false;
    setState(() {
      _closing = true;
      _closingY = _expanded ? 0 : _dragY;
      // A ballistic scroll can still be between slots when back is pressed.
      // Start the return from the positions already on screen.
      _closingWorkPage = _pagePosition(_workPages, _workIndex);
      _returningAssetPage = _pagePosition(_assetPages, _pageIndex);
      _stopVideo();
    });
    if (action == _StackPreviewExitAction.keepSelection) {
      widget.onBeginClose?.call();
      if (_expanded) await _fold(force: true);
      if (!mounted || _invalid) return false;
    }
    try {
      await _open.reverse().orCancel;
    } on TickerCanceled {
      return false;
    }
    await _videoRelease;
    if (!mounted || _invalid) return false;
    widget.originCover?.endFlight();
    _mediaCancel.cancel();
    widget.prefetcher.cancelAll();
    Navigator.of(context).pop(action);
    return true;
  }

  void _back() {
    if (_closing ||
        _invalid ||
        _removing ||
        _drill.isAnimating ||
        _openingDetail) {
      return;
    }
    if (_expanded) {
      unawaited(_fold());
    } else {
      unawaited(_close(_dismiss));
    }
  }

  void _expand(SourceWork work) {
    if (_busy || _obscured(work)) return;
    setState(() {
      _stopVideo();
      _expanded = true;
      _pageIndex = 0;
      _pageCount = _visiblePages(work);
      _horizontalScrolling = false;
      _drillY = 0;
      _fan.value = 1;
    });
    _request(work, priority: true);
    unawaited(_drill.forward(from: 0));
  }

  Future<void> _fold({bool force = false}) async {
    if (!_expanded || (!force && _busy)) return;
    setState(() {
      _stopVideo();
      _drillY = _dragY;
      _dragY = 0;
      _returningAssetPage = _pagePosition(_assetPages, _pageIndex);
    });
    try {
      await _drill.reverse().orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted || _invalid) return;
    if (_assetPages.hasClients) _assetPages.jumpToPage(0);
    setState(() {
      _expanded = false;
      _pageIndex = 0;
      _horizontalScrolling = false;
      _returningAssetPage = null;
    });
    _prefetchVisible();
    _syncVideo();
  }

  double _springStartY = 0;
  double _springTargetY = 0;
  void _springTick() {
    if (_invalid) return;
    final curve = _removing ? Curves.easeInCubic : Curves.easeOutBack;
    setState(
      () => _dragY = lerpDouble(
        _springStartY,
        _springTargetY,
        curve.transform(_spring.value),
      )!,
    );
  }

  Future<void> _springTo(double target) async {
    _springStartY = _dragY;
    _springTargetY = target;
    try {
      await _spring.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted) _syncVideo();
  }

  Future<void> _remove(SourceWork work) async {
    _removing = true;
    _stopVideo();
    WowHaptics.lightImpact();
    await _springTo(-MediaQuery.sizeOf(context).height * .75);
    if (!mounted || _invalid) return;
    setState(() {
      _removing = false;
      _dragY = 0;
      // A surviving selection retains its position when the last slot leaves.
      _workIndex = _workIndex.clamp(0, _works.length - 2);
      widget.controller.remove(work.ref);
    });
    widget.controller.setPreviewIndex(_workIndex);
    if (_workPages.hasClients) _workPages.jumpToPage(_workIndex);
    _prefetchVisible();
    _syncVideo();
  }

  void _endDrag(DragEndDetails details) {
    if (_busy) return;
    final work = _current;
    if (work == null) return;
    final speed = details.velocity.pixelsPerSecond.dy;
    if (_dragY > 95 || speed > 560) {
      unawaited(_close(_dismiss));
    } else if (_dragY < -95 || speed < -560) {
      if (_expanded) {
        unawaited(_fold());
      } else if (!widget.singleQuickMode && _works.length > 1) {
        unawaited(_remove(work));
      } else {
        unawaited(_springTo(0));
      }
    } else {
      unawaited(_springTo(0));
    }
  }

  Future<void> _activate(SourceWork work, {bool details = false}) async {
    if (_busy || !_valid || _horizontalScrolling) return;
    if (_obscured(work)) {
      setState(() => _revealed.add(workSelectionKey(work.ref)));
      _dataChanged();
      _request(work, priority: true);
      return;
    }
    if (!_showPages && workPreviewPageCount(work) > 1 && !details) {
      _expand(work);
      return;
    }
    final card = widget.controller._cards[workSelectionKey(work.ref)];
    final open = card?.onOpenDetail;
    if (card == null || open == null) return;
    final page = _showPages ? _pageIndex : 0;
    final assetId = work.assets.elementAtOrNull(page)?['id']?.toString();
    final origin = _capture((workSelectionKey(work.ref), page));
    final waitForRelease = card.waitForPreviewRelease;
    final loan = assetId == null || waitForRelease
        ? null
        : _video?.takeVideo(assetId);
    setState(() {
      _openingDetail = true;
      _stopVideo();
    });
    // Start the detail transition while the pool serializes native teardown
    // with the next playback. External callbacks require completed cleanup.
    if (waitForRelease) await _videoRelease;
    if (!mounted || _invalid || !_valid) {
      origin?.dispose();
      loan?.close();
      return;
    }
    final route = _route;
    final bridge = !waitForRelease && loan == null && route != null;
    if (!bridge) Navigator.of(context).pop(_dismiss);
    try {
      open(
        origin,
        work: work,
        prefetcher: bridge ? widget.prefetcher : null,
        assetId: assetId,
        pageIndex: page,
        videoHandoff: loan,
      );
    } finally {
      if (bridge) {
        // GoRouter attaches the detail on the next frame. Keep the deck
        // painting underneath until then and remove only this popup route.
        await WidgetsBinding.instance.endOfFrame;
        if (mounted && route.isActive) {
          route.navigator?.removeRoute(route, _dismiss);
        }
      }
      if (mounted) {
        _mediaCancel.cancel();
        widget.prefetcher.cancelAll();
      }
    }
  }

  Rect _centerRect(Size viewport, Size card) => Rect.fromCenter(
    center: Offset(viewport.width / 2, viewport.height * .46),
    width: card.width,
    height: card.height,
  );

  double _pagePosition(PageController controller, int index) =>
      controller.hasClients
      ? controller.page ?? index.toDouble()
      : index.toDouble();

  void _changePage(int index) {
    if (_closing || _invalid || _drill.isAnimating) return;
    WowHaptics.selectionClick();
    setState(() {
      _stopVideo();
      if (_showPages) {
        _pageIndex = index;
      } else {
        _workIndex = index;
        widget.controller.setPreviewIndex(index);
      }
    });
    _prefetchVisible();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: ListenableBuilder(
        listenable: _motion,
        builder: (context, _) {
          final works = _works;
          final work = _current;
          if (work == null || _invalid || !_valid) {
            return const SizedBox.expand();
          }
          final t = _open.value;
          final progress = Curves.easeOutCubic.transform(t);
          final pull = _closing ? _closingY * t : _dragY;
          final drill = wowDeckDealEasing.transform(_drill.value);
          final blocked = _busy || t < .94;
          final sameSize = size == widget.originViewportSize;
          final anchor =
              (sameSize ? widget.originRect : null) ??
              (widget.singleQuickMode ? null : widget.targetCapsuleRect()) ??
              widget.originRect ??
              Rect.fromLTWH(39, size.height - 66 - padding.bottom, 66, 48);
          final count = _showPages ? _visiblePages(work) : works.length;
          final controller = _showPages ? _assetPages : _workPages;
          final activePage = _showPages ? _pageIndex : 0;
          final gestureTop = math.min(padding.top + 64, size.height * .2);
          final gestureBottom = math.min(
            padding.bottom + 118,
            size.height * .24,
          );
          return Material(
            key: const Key('selection-stack-preview'),
            color: Colors.transparent,
            child: Stack(
              key: widget.singleQuickMode ? const Key('card-preview') : null,
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _back,
                  child: ColoredBox(
                    color: const Color(0xff0a0d12).withValues(
                      alpha:
                          .78 *
                          progress *
                          (1 - pull.clamp(0.0, 260.0) / 360).clamp(.3, 1.0),
                    ),
                  ),
                ),
                if (!widget.singleQuickMode)
                  _deck(
                    works,
                    size,
                    anchor,
                    work,
                    pages: false,
                    drill: drill,
                    pull: _expanded ? 0 : pull,
                  ),
                if (_showPages && (widget.singleQuickMode || drill > 0))
                  _deck(
                    works,
                    size,
                    anchor,
                    work,
                    pages: true,
                    drill: drill,
                    pull: pull + _drillY * drill,
                  ),
                Positioned(
                  top: padding.top + WowDesignTokens.space12,
                  left: WowDesignTokens.space16,
                  right: WowDesignTokens.space16,
                  child: Opacity(
                    opacity: progress,
                    child: _header(work, count),
                  ),
                ),
                Positioned(
                  top: gestureTop,
                  bottom: gestureBottom,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    ignoring: blocked,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTapUp: (details) {
                        final rect = _centerRect(
                          size,
                          computePreviewCardSize(work, size, page: activePage),
                        );
                        if (rect.contains(details.globalPosition)) {
                          _activate(work);
                        } else {
                          _back();
                        }
                      },
                      onVerticalDragUpdate: (details) {
                        _spring.stop(canceled: true);
                        setState(() {
                          _stopVideo();
                          _dragY += details.delta.dy;
                        });
                      },
                      onVerticalDragEnd: _endDrag,
                      onVerticalDragCancel: () => unawaited(_springTo(0)),
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (notification) {
                          if (notification is ScrollStartNotification) {
                            _horizontalScrolling = true;
                            if (_video != null) setState(_stopVideo);
                          } else if (notification is ScrollEndNotification) {
                            _horizontalScrolling = false;
                            _syncVideo();
                          }
                          return false;
                        },
                        child: PageView.builder(
                          key: _showPages
                              ? const ValueKey('deck-pages')
                              : const PageStorageKey('deck-works'),
                          controller: controller,
                          physics: count == 1
                              ? const NeverScrollableScrollPhysics()
                              : const BouncingScrollPhysics(),
                          itemCount: count,
                          onPageChanged: _changePage,
                          itemBuilder: (_, index) {
                            final session = _video;
                            if (session == null ||
                                index !=
                                    (_showPages ? _pageIndex : _workIndex)) {
                              return const SizedBox.expand();
                            }
                            final mediaSize = computePreviewCardSize(
                              work,
                              size,
                              page: activePage,
                            );
                            return Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned(
                                  left: (size.width - mediaSize.width) / 2,
                                  top:
                                      size.height * .46 -
                                      mediaSize.height / 2 -
                                      gestureTop,
                                  width: mediaSize.width,
                                  height: mediaSize.height,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(
                                      WowDesignTokens.dialogRadius,
                                    ),
                                    child: GalleryWorkPreview(
                                      session,
                                      key: ObjectKey(session),
                                      fillCard: true,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: WowDesignTokens.space16,
                  right: WowDesignTokens.space16,
                  bottom: padding.bottom + WowDesignTokens.space16,
                  child: IgnorePointer(
                    ignoring: blocked,
                    child: Opacity(
                      opacity: progress,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!widget.singleQuickMode)
                            _DeckHint(
                              key: ValueKey(_expanded),
                              text: ht(
                                _expanded
                                    ? 'hDeckBack'
                                    : workPreviewPageCount(work) > 1
                                    ? 'hDeckExpand'
                                    : 'hDeckLift',
                              ),
                            ),
                          Semantics(
                            hint: _hint(work),
                            child: _actions(work, works),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  String _hint(SourceWork work) {
    if (_expanded) return ht('hSelectionExpandedMultiPageHint');
    final multiPage = workPreviewPageCount(work) > 1;
    if (widget.singleQuickMode) {
      return ht(
        multiPage ? 'hSelectionSingleMultiPageHint' : 'hSelectionSingleHint',
      );
    }
    return ht(
      multiPage ? 'hSelectionMultiPageCardHint' : 'hSelectionFlickUpToRemove',
    );
  }

  Widget _header(SourceWork work, int count) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final counter = _showPages
        ? workPreviewPageCount(work) > 1
              ? '${_pageIndex + 1} / ${workPreviewPageCount(work)} P'
              : null
        : '${_workIndex + 1} / $count';
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : WowDesignTokens.fastMotion,
      child: Row(
        key: ValueKey((counter, work.title, _expanded)),
        children: [
          if (_expanded)
            IconButton(
              tooltip: ht('hSelectionReturnToStack'),
              onPressed: _busy ? null : _back,
              icon: const Icon(Icons.arrow_upward_rounded, color: Colors.white),
            ),
          if (counter != null)
            DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.glassFill,
                borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
                border: Border.all(color: tokens.glassBorder),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(counter, style: theme.textTheme.labelLarge),
              ),
            ),
          if (counter != null) const SizedBox(width: 10),
          Expanded(
            child: Text(
              work.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(color: Colors.white),
            ),
          ),
          if (!_obscured(work) && work.pageUrl != null) ...[
            const SizedBox(width: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.glassFill,
                shape: BoxShape.circle,
                border: Border.all(color: tokens.glassBorder),
              ),
              child: IconButton(
                key: const Key('card-preview-share'),
                tooltip: ht('hShareWork205'),
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                onPressed: () {
                  if (_busy || !_valid) return;
                  unawaited(
                    SharePlus.instance.share(
                      ShareParams(text: _registry.gallery.shareText(work)),
                    ),
                  );
                },
                icon: const Icon(
                  Icons.share_outlined,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _deck(
    List<SourceWork> works,
    Size size,
    Rect anchor,
    SourceWork active, {
    required bool pages,
    required double drill,
    required double pull,
  }) {
    final controller = pages ? _assetPages : _workPages;
    final index = pages ? _pageIndex : _workIndex;
    final page =
        (pages ? _returningAssetPage : _closingWorkPage) ??
        _pagePosition(controller, index);
    final total = pages ? _visiblePages(active) : works.length;
    final base = page.floor().clamp(0, total - 1);
    final start = math.max(0, base - 1);
    final end = math.min(total - 1, base + 3);
    final coverRect = _centerRect(size, computePreviewCardSize(active, size));
    final cards =
        <
          ({
            SourceWork work,
            int page,
            Size size,
            DeckDealPose pose,
            double alpha,
            double backing,
            double qualityOpacity,
            bool front,
            bool owningLayer,
          })
        >[];
    for (var i = start; i <= end; i++) {
      final delta = i - page;
      if (delta < -1.15 || delta > 3.15) continue;
      final work = pages ? active : widget.prefetcher.resolved(works[i]);
      final mediaPage = pages ? i : 0;
      final itemSize = computePreviewCardSize(work, size, page: mediaPage);
      final leading = delta < 0;
      final settled = _centerRect(size, itemSize).shift(
        Offset(
          leading ? delta * size.width * .96 : 0,
          leading
              ? (i == index ? pull : 0) + delta.abs() * 14
              : (delta < .5 ? pull * (1 - delta * 2) : 0) + delta * 12,
        ),
      );
      final depth = i - index;
      final fan = pages && mediaPage > 0 && _fan.value < 1 && index == 0;
      final pose = computeDeckDealPose(
        masterT: _open.value,
        closing: _closing,
        singleQuickMode: pages,
        depth: depth,
        pageDelta: delta,
        visibleCapsuleCount: math.min(3, total - index),
        capsuleAnchorRect: anchor,
        settledPreviewRect: !pages && _expanded && i != _workIndex
            ? settled.shift(Offset(0, 24 * drill))
            : settled,
        settledScale: leading ? 1.0 : (1 - delta * .065).clamp(.8, 1.0),
        settledAngle: leading
            ? (delta * .16).clamp(-.24, 0.0)
            : (i.isOdd ? -.065 : .065) * delta.clamp(0.0, 1.0),
        settledOpacity: leading
            ? (1 - math.max(0.0, (delta.abs() - .65) / .35))
                  .clamp(0.0, 1.0)
                  .toDouble()
            : (1 - delta * .18).clamp(0.0, 1.0),
      );
      final drilled = pages && _expanded;
      final openingPages = drilled && mediaPage > 0;
      final animated = openingPages || fan
          ? computeMultiPageDrillPose(
              progress: openingPages ? drill * _fan.value : _fan.value,
              depth: mediaPage,
              coverRect: coverRect,
              settled: pose,
              fromPaperEdge: openingPages,
            )
          : pose;
      final alpha = pages
          ? drilled && mediaPage == 0
                ? (drill / .35).clamp(0.0, 1.0)
                : 1.0
          : _expanded
          ? (1 - drill * (i == _workIndex ? 2.2 : 1.4)).clamp(0.0, 1.0)
          : 1.0;
      // The farthest slot joins the visible window at delta 3. Let it arrive
      // at zero opacity so crossing an integer page cannot expose a new edge.
      final trailingFade = ((3 - delta) / .35).clamp(0.0, 1.0);
      cards.add((
        work: work,
        page: mediaPage,
        size: itemSize,
        pose: animated,
        alpha: alpha * trailingFade,
        backing: pages ? 0.0 : pose.curvedProgress * (1 - drill),
        qualityOpacity: 1.0 - delta.abs().clamp(0.0, 1.0),
        front: i == index,
        owningLayer: pages == _showPages,
      ));
    }
    cards.sort((a, b) => a.pose.zOrder.compareTo(b.pose.zOrder));
    return Visibility(
      key: ValueKey(pages ? 'asset-deck' : 'work-deck'),
      visible: pages || drill < 1,
      maintainState: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final card in cards)
            _card(
              work: card.work,
              page: card.page,
              size: card.size,
              pose: card.pose,
              alpha: card.alpha,
              backing: card.backing,
              qualityOpacity: card.qualityOpacity,
              front: card.front,
              owningLayer: card.owningLayer,
              viewport: size,
            ),
        ],
      ),
    );
  }

  Widget _card({
    required SourceWork work,
    required int page,
    required Size size,
    required DeckDealPose pose,
    required double alpha,
    required double backing,
    required double qualityOpacity,
    required bool front,
    required bool owningLayer,
    required Size viewport,
  }) {
    final key = (workSelectionKey(work.ref), page);
    final asset = work.assets.elementAtOrNull(page);
    final scheme = Theme.of(context).colorScheme;
    final gpuScale = math
        .max(pose.rect.width / size.width, pose.rect.height / size.height)
        .clamp(.01, 4.0);
    final clipW = (pose.rect.width / gpuScale).clamp(1.0, size.width);
    final clipH = (pose.rect.height / gpuScale).clamp(1.0, size.height);
    final radius = pose.borderRadius / gpuScale;
    final veil = ((1 - pose.opacity) * .58).clamp(0.0, .55);
    final obscured = _obscured(work);
    final video =
        asset != null &&
        SourceMediaItem.fromJson(asset).kind == SourceMediaKind.video;
    final playing =
        owningLayer && !obscured && _videoKey == key && _video != null;
    final cover = widget.singleQuickMode && (page == 0 || (_closing && front))
        ? widget.originCover
        : null;
    final safePixels = cover?.canPaint == true ? cover : null;
    final pageCount = workPreviewPageCount(work);
    final itemKey = '${key.$1}_$page';
    Widget media = _deniedMedia.contains(key)
        ? const SizedBox.expand()
        : obscured
        ? ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.visibility_off_outlined),
                  Text(
                    ht('hTapToReveal6', [work.rating ?? '']),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          )
        : _DeckAssetImage(
            registry: _registry,
            work: work,
            asset: asset,
            cancellation: _mediaCancel,
            cacheWidth: _deckCacheWidth(
              work,
              viewport,
              MediaQuery.devicePixelRatioOf(context),
              page,
            ),
            cover: safePixels,
            coverAsFallback: page == 0,
            aperture: Size(clipW, clipH),
            flightProgress: pose.curvedProgress,
            qualityOpacity: qualityOpacity,
            onImageResult: (error) {
              if (galleryPreviewAccessDenied(error)) _denyMedia(key);
            },
            warmedFile: asset == null
                ? null
                : widget.prefetcher.warmedFile(
                    work,
                    SourceMediaItem.fromJson(asset).id,
                  ),
            quality:
                front &&
                    owningLayer &&
                    !_busy &&
                    !_horizontalScrolling &&
                    _open.isCompleted &&
                    _dragY == 0
                ? _registry.gallery
                      .display(work.instanceId)['previewQuality']
                      ?.toString()
                : null,
          );

    if (!obscured) {
      media = GalleryPreviewAnchor(
        key: ValueKey('deck_anchor_$itemKey'),
        media: media,
        builder: (image, capture) {
          if (owningLayer && front) {
            _activeCapture = (key: key, capture: capture);
          }
          return image;
        },
      );
    }

    final badge = owningLayer && front && backing > .35 && pageCount > 1;
    Widget card = CustomPaint(
      painter: _DeckCardShadowPainter(
        width: clipW,
        height: clipH,
        radius: radius,
        alpha: pose.shadowAlpha,
        elevation: pose.shadowOffsetY / gpuScale,
      ),
      foregroundPainter: WowDeckCardBorderPainter(
        width: clipW,
        height: clipH,
        radius: radius,
        strokeWidth: pose.borderWidth / gpuScale,
        alpha: pose.borderAlpha,
      ),
      child: ClipRRect(
        clipper: WowDeckCardMorphClipper(
          width: clipW,
          height: clipH,
          radius: radius,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: ColoredBox(
                color: scheme.surfaceContainerHigh,
                child: media,
              ),
            ),
            // Keep the media element keyed by its card, even when it changes
            // from the background to the front during a horizontal swipe.
            if (front &&
                owningLayer &&
                !playing &&
                !obscured &&
                !_deniedMedia.contains(key))
              const Positioned.fill(
                child: SizedBox(key: Key('card-preview-media')),
              ),
            if (!playing && video && !obscured && !badge)
              const Positioned(
                top: 10,
                right: 10,
                child: _DeckBadge(icon: Icons.play_arrow_rounded),
              ),
            if (badge)
              Positioned(
                top: 10,
                right: 10,
                child: Opacity(
                  opacity: ((backing - .35) / .65).clamp(0.0, 1.0),
                  child: _DeckBadge(
                    icon: Icons.collections_outlined,
                    label: '$pageCount P',
                  ),
                ),
              ),
            if (veil > .01)
              ColoredBox(color: Colors.black.withValues(alpha: veil)),
          ],
        ),
      ),
    );
    card = _MultiPageDeckCardVisual(
      progress: pageCount > 1 ? backing : 0,
      width: clipW,
      height: clipH,
      radius: radius,
      child: card,
    );

    final opacity = (alpha * (pose.opacity / .22).clamp(0.0, 1.0)).clamp(
      0.0,
      1.0,
    );
    final passiveCard = IgnorePointer(child: card);
    final focusable =
        front && owningLayer && !_busy && pose.curvedProgress >= .95;
    final surface = Semantics(
      label: !focusable
          ? null
          : obscured
          ? ht('hTapToReveal6', [work.rating ?? ''])
          : badge
          ? ht('hSelectionMultiPageBadge', [pageCount])
          : ht('hCardPreviewOpen'),
      button: focusable,
      excludeSemantics: true,
      onTap: focusable ? () => unawaited(_activate(work)) : null,
      child: passiveCard,
    );
    return Positioned(
      key: ValueKey('deck_card_$itemKey'),
      width: size.width,
      height: size.height,
      top: 0,
      left: 0,
      child: Visibility(
        visible: opacity > 0,
        maintainState: true,
        child: Transform.translate(
          offset: pose.rect.center - Offset(size.width / 2, size.height / 2),
          child: Transform.rotate(
            angle: pose.angle,
            child: Transform.scale(
              scale: gpuScale * pose.scale,
              child: Opacity(opacity: opacity, child: surface),
            ),
          ),
        ),
      ),
    );
  }

  Widget _actions(SourceWork work, List<SourceWork> works) {
    final peek = widget.controller.peekActionsFor(work.ref);
    final more = widget.controller.openMoreMenuCallback(work.ref);
    final tokens = WowDesignTokens.of(context);
    final blocked = _obscured(work);
    final usePeek = peek != null && !blocked;
    final showOpenFallback =
        !usePeek &&
        !blocked &&
        widget.controller.openDetailCallback(work.ref) != null;
    final showBatchActions = !widget.singleQuickMode && !_expanded && !blocked;
    final hasLeft = usePeek || showOpenFallback;
    final hasRight =
        widget.singleQuickMode ||
        (showBatchActions && widget.batchActions.isNotEmpty) ||
        _expanded ||
        (!usePeek && !blocked && works.length == 1 && more != null);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.glassFill.withValues(alpha: .94),
        borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
        border: Border.all(color: tokens.glassBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (usePeek)
                GalleryWorkPeekActionBar(
                  key: ValueKey(workSelectionKey(work.ref)),
                  registry: _registry,
                  entity: peek.entity(),
                  liveItems: peek.liveItems,
                  onOpen: () => _activate(work, details: true),
                  onSelected: (value) =>
                      unawaited(_runPeekAction(work, peek, value)),
                  onExternalAction: (choice) async {
                    if (_busy || !_valid || !peek.isCurrent()) return;
                    if (await _close(_dismiss) && peek.isCurrent()) {
                      await peek.onExternalAction(choice);
                    }
                  },
                ),
              if (showOpenFallback)
                IconButton(
                  key: const Key('card-preview-open'),
                  tooltip: ht('hCardPreviewOpen'),
                  onPressed: () => _activate(work, details: true),
                  icon: const Icon(Icons.open_in_new),
                ),
              if (hasLeft && hasRight)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: SizedBox(
                    width: 1,
                    height: 22,
                    child: ColoredBox(
                      color: tokens.glassBorder.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              if (showBatchActions)
                for (final action in widget.batchActions)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () async {
                      if (_busy || !_valid) return;
                      final open = action.openFromPreview;
                      if (open != null) {
                        setState(_stopVideo);
                        await open(
                          work,
                          _capture((workSelectionKey(work.ref), 0)),
                        );
                      } else {
                        Navigator.of(context).pop(_dismiss);
                        await action.onPressed(works);
                      }
                    },
                    icon: Icon(action.icon, size: 18),
                    label: Text(action.label),
                  ),
              if (widget.singleQuickMode)
                FilledButton.tonalIcon(
                  key: const Key('selection_preview_continue_multi'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () =>
                      _close(_StackPreviewExitAction.continueMultiSelect),
                  icon: const Icon(Icons.library_add_check_outlined, size: 18),
                  label: Text(ht('hSelectionContinueMultiSelect')),
                ),
              if (_expanded)
                TextButton.icon(
                  onPressed: _back,
                  icon: const Icon(Icons.arrow_upward_rounded),
                  label: Text(ht('hSelectionReturnToStack')),
                ),
              if (!usePeek && !blocked && works.length == 1 && more != null)
                IconButton(
                  tooltip: ht('hSelectionMore'),
                  onPressed: () async {
                    if (_busy || !_valid) return;
                    if (await _close(_dismiss)) more();
                  },
                  icon: const Icon(Icons.more_horiz_rounded),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _runPeekAction(
    SourceWork work,
    WorkPeekActionsConfig peek,
    String value,
  ) async {
    if (_busy || !_valid || !peek.isCurrent()) return;
    final assetId = work.assets.firstOrNull?['id']?.toString();
    var origin = value == 'edit' && _pageIndex == 0
        ? _capture((workSelectionKey(work.ref), 0))
        : null;
    try {
      if (await _close(_dismiss) && peek.isCurrent()) {
        await peek.onAction(
          value,
          captureEditorSource: (id) {
            if (id != assetId) return null;
            final transfer = origin;
            origin = null;
            return transfer;
          },
        );
      }
    } finally {
      origin?.dispose();
    }
  }
}

class _DeckAssetImage extends StatefulWidget {
  const _DeckAssetImage({
    required this.registry,
    required this.work,
    required this.asset,
    required this.cancellation,
    required this.cacheWidth,
    required this.cover,
    required this.coverAsFallback,
    required this.quality,
    required this.qualityOpacity,
    required this.warmedFile,
    required this.aperture,
    required this.flightProgress,
    required this.onImageResult,
  });

  final SourceRegistry registry;
  final SourceWork work;
  final Map<String, dynamic>? asset;
  final CancelToken cancellation;
  final int cacheWidth;
  final GalleryPreviewOrigin? cover;
  final bool coverAsFallback;
  final String? quality;
  final double qualityOpacity;
  final File? warmedFile;
  final Size aperture;
  final double flightProgress;
  final ValueChanged<Object?> onImageResult;

  @override
  State<_DeckAssetImage> createState() => _DeckAssetImageState();
}

class _DeckAssetImageState extends State<_DeckAssetImage> {
  // A warm file can appear while an existing thumbnail is painting. Use it
  // on mount so replacing the base image never reintroduces a decode gap.
  late File? _warmedFile = widget.warmedFile;
  late String? _quality = widget.quality;
  bool _thumbnailReady = false;
  bool _qualityReady = false;

  void _markFrameReady({String? quality}) {
    if (quality == null ? _thumbnailReady : _qualityReady) return;
    final assetId = widget.asset?['id'];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.asset?['id'] != assetId ||
          widget.cancellation.isCancelled ||
          (quality != null && quality != _quality)) {
        return;
      }
      setState(() {
        if (quality == null) {
          _thumbnailReady = true;
        } else {
          _qualityReady = true;
        }
      });
    });
  }

  @override
  void didUpdateWidget(_DeckAssetImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedAsset = oldWidget.asset?['id'] != widget.asset?['id'];
    if (changedAsset) {
      _warmedFile = widget.warmedFile;
      _thumbnailReady = false;
    }
    // Begin an upgrade only after settling. During motion keep its pixels
    // until the card has blended onto its thumbnail or left the visible deck.
    final keepQuality =
        !changedAsset && (widget.qualityOpacity > 0 || !_thumbnailReady);
    final quality = widget.quality ?? (keepQuality ? _quality : null);
    if (changedAsset || quality != _quality) {
      _quality = quality;
      _qualityReady = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.cover;
    final placeholder = preview == null
        ? const SizedBox.expand()
        : _DeckHeldCover(preview, widget.aperture, widget.flightProgress);
    final coverOpacity = switch (preview) {
      null => 0.0,
      _ when widget.coverAsFallback && !_thumbnailReady && !_qualityReady =>
        1.0,
      _ =>
        1 -
            const Interval(
              .18,
              .88,
              curve: Curves.easeInOutCubic,
            ).transform(widget.flightProgress),
    };
    final asset = widget.asset;
    final quality = _quality;
    if (asset == null) return placeholder;
    final media = SourceMediaItem.fromJson(asset);
    if (!SourceMediaPolicy(
      widget.registry.cachedDescription(widget.work.instanceId),
    ).forItem(media, SourceMediaUse.preview)) {
      return placeholder;
    }
    final hint = sourceThumbnailHint(asset);
    if (hint == null && !media.imageSupported) return placeholder;
    const empty = SizedBox.expand();
    final thumbnail = SourceImage(
      registry: widget.registry,
      ref: AssetRef(widget.work.ref, media.id, quality: 'thumbnail'),
      fallbackThumbnailHint: hint,
      fit: BoxFit.cover,
      cancellation: widget.cancellation,
      cacheWidth: widget.cacheWidth,
      firstFrameOnly: true,
      loadingPlaceholder: empty,
      onImageResult: (error) {
        if (error == null) _markFrameReady();
        widget.onImageResult(error);
      },
      failure: empty,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_warmedFile case final file?)
          CancellableSourceFileImage(
            file: file,
            cancellation: widget.cancellation,
            cacheWidth: widget.cacheWidth,
            firstFrameOnly: true,
            fit: BoxFit.cover,
            loading: empty,
            onReady: _markFrameReady,
            failureBuilder: (_, _) => thumbnail,
          )
        else
          thumbnail,
        if (media.imageSupported &&
            quality != null &&
            (quality != 'thumbnail' ||
                media.kind == SourceMediaKind.animatedImage))
          Opacity(
            opacity: _thumbnailReady ? widget.qualityOpacity : 1,
            child: SourceImage(
              registry: widget.registry,
              ref: AssetRef(
                widget.work.ref,
                media.id,
                quality: media.kind == SourceMediaKind.animatedImage
                    ? 'original'
                    : quality,
              ),
              asset: asset,
              acceptedWork: widget.work,
              fit: BoxFit.cover,
              cancellation: widget.cancellation,
              cacheWidth: widget.cacheWidth,
              onImageResult: (error) {
                if (error == null) _markFrameReady(quality: quality);
                widget.onImageResult(error);
              },
              loadingPlaceholder: const SizedBox.shrink(),
              failure: const SizedBox.shrink(),
            ),
          ),
        if (coverOpacity > 0)
          Opacity(opacity: coverOpacity, child: placeholder),
      ],
    );
  }
}

/// Recreates the crop from the visible part of the grid image on lift-off.
class _DeckHeldCover extends StatelessWidget {
  const _DeckHeldCover(this.origin, this.aperture, this.progress);

  final GalleryPreviewOrigin origin;
  final Size aperture;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final image = origin.image;
    if (image == null) return const SizedBox.expand();
    final pixels = Size(image.width.toDouble(), image.height.toDouble());
    final nativeCrop = Alignment.center.inscribe(
      applyBoxFit(BoxFit.cover, pixels, aperture).source,
      Offset.zero & pixels,
    );
    final source = Rect.lerp(origin.crop ?? nativeCrop, nativeCrop, progress)!;
    if (source.isEmpty) return const SizedBox.expand();
    final sx = aperture.width / source.width;
    final sy = aperture.height / source.height;
    return LayoutBuilder(
      builder: (context, bounds) => Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: (bounds.maxWidth - aperture.width) / 2 - source.left * sx,
            top: (bounds.maxHeight - aperture.height) / 2 - source.top * sy,
            width: pixels.width * sx,
            height: pixels.height * sy,
            child: RawImage(
              key: const Key('card-preview-cover'),
              image: image,
              fit: BoxFit.fill,
              filterQuality: origin.filterQuality,
            ),
          ),
        ],
      ),
    );
  }
}

class _MultiPageDeckCardVisual extends StatelessWidget {
  const _MultiPageDeckCardVisual({
    required this.progress,
    required this.width,
    required this.height,
    required this.radius,
    required this.child,
  });

  final double progress, width, height, radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        if (progress > .02)
          for (final layer in [2, 1])
            Center(
              child: Transform.translate(
                offset: Offset(5, -5) * (layer * progress),
                child: Transform.rotate(
                  angle: layer * .026 * progress,
                  child: Transform.scale(
                    scale: 1 - .035 * layer * progress,
                    child: SizedBox(
                      width: width,
                      height: height,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: layer == 2
                              ? scheme.surfaceContainerHighest
                              : scheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(radius),
                          border: Border.all(
                            color: Colors.white.withValues(
                              alpha: .24 * progress,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        child,
      ],
    );
  }
}

class _DeckBadge extends StatelessWidget {
  const _DeckBadge({required this.icon, this.label});
  final IconData icon;
  final String? label;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xb8141418),
      borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
      border: Border.all(color: Colors.white24),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          if (label case final value?) ...[
            const SizedBox(width: 4),
            Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class _DeckCardShadowPainter extends CustomPainter {
  const _DeckCardShadowPainter({
    required this.width,
    required this.height,
    required this.radius,
    required this.alpha,
    required this.elevation,
  });

  final double width;
  final double height;
  final double radius;
  final double alpha;
  final double elevation;

  @override
  void paint(Canvas canvas, Size size) {
    if (alpha <= 0.01) return;
    final clampedAlpha = alpha.clamp(0.0, 1.0);
    final clampedElev = elevation.clamp(2.0, 26.0);
    final baseRect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: width,
      height: height,
    );
    // Zero-tessellation dual-layer soft contact shadow (no drawShadow / blur
    // kernel reallocation while card dimensions animate at 120Hz).
    final outerRect = baseRect
        .shift(Offset(0, clampedElev * 0.55))
        .inflate(clampedElev * 0.28);
    final innerRect = baseRect
        .shift(Offset(0, clampedElev * 0.28))
        .inflate(clampedElev * 0.08);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        outerRect,
        Radius.circular(radius + clampedElev * 0.25),
      ),
      Paint()..color = Colors.black.withValues(alpha: clampedAlpha * 0.28),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        innerRect,
        Radius.circular(radius + clampedElev * 0.08),
      ),
      Paint()..color = Colors.black.withValues(alpha: clampedAlpha * 0.42),
    );
  }

  @override
  bool shouldRepaint(_DeckCardShadowPainter oldDelegate) =>
      oldDelegate.width != width ||
      oldDelegate.height != height ||
      oldDelegate.radius != radius ||
      oldDelegate.alpha != alpha ||
      oldDelegate.elevation != elevation;
}

class _DeckHint extends StatefulWidget {
  const _DeckHint({required this.text, super.key});
  final String text;
  @override
  State<_DeckHint> createState() => _DeckHintState();
}

class _DeckHintState extends State<_DeckHint> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer(
      const Duration(seconds: 2),
      () => setState(() => _timer = null),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _timer == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            widget.text,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: Colors.white70),
          ),
        );
}
