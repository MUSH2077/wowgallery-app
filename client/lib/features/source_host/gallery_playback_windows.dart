part of 'gallery_video.dart';

/// Window presentation is owned above navigation. Both modes display an
/// already-authorized foreground player and never resolve a second stream.
class GalleryPlaybackWindows extends StatefulWidget {
  const GalleryPlaybackWindows({required this.child, super.key});
  final Widget child;
  static double bottomInset(BuildContext context) =>
      _GalleryPlaybackWindowScope.of(context)?.showBar == true ? 72 : 0;

  @override
  State<GalleryPlaybackWindows> createState() => _GalleryPlaybackWindowsState();
}

class _GalleryPlaybackWindowScope extends InheritedWidget {
  const _GalleryPlaybackWindowScope({
    required this.windows,
    required this.available,
    required this.showBar,
    required this.presentedPlayer,
    required super.child,
  });
  final _GalleryPlaybackWindowsState windows;
  final bool available, showBar;
  final VideoPlaybackController? presentedPlayer;

  static _GalleryPlaybackWindowScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GalleryPlaybackWindowScope>();

  @override
  bool updateShouldNotify(_GalleryPlaybackWindowScope oldWidget) =>
      showBar != oldWidget.showBar ||
      available != oldWidget.available ||
      !identical(presentedPlayer, oldWidget.presentedPlayer);
}

class _GalleryPlaybackWindowsState extends State<GalleryPlaybackWindows>
    with WidgetsBindingObserver {
  static const _pipChannel = MethodChannel(
    'io.wowgallery.wowgallery/picture_in_picture',
  );
  static const _autoPreference = VideoState.autoPipKey;
  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool pipAvailable = false;
  bool _pipVisible = false, _pipEntering = false, _autoArmed = false;
  _GalleryVideoState? _pipSource;
  VideoPlaybackController? _pipPlayer;
  ({bool armed, bool playing, Size size, Rect? bounds})? _lastPipConfig;
  Timer? _pipEntryDeadline, _pipExit;
  late final listening = _Listening(this);
  bool _bar = true;
  GalleryVideoHandoff? _mini;
  GoRouter? _miniRouter;
  ModalRoute<dynamic>? _miniDeparture;
  ModalRoute<dynamic>? _queuedFrom;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    workSelectionBarDepth.addListener(_selectionChanged);
    if (!_android) return;
    _pipChannel.setMethodCallHandler(_nativePipEvent);
    unawaited(
      _pipChannel.invokeMethod<bool>('available').then((available) {
        if (mounted && available == true) setState(() => pipAvailable = true);
      }, onError: (Object _) {}),
    );
  }

  void _selectionChanged() {
    if (mounted && _mini != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  bool autoEnabled(_GalleryVideoState source) =>
      source.widget.registry.store.preferences.getBool(_autoPreference) == true;

  Future<void> toggleAuto(_GalleryVideoState source) async {
    await source.widget.registry.store.preferences.setBool(
      _autoPreference,
      !autoEnabled(source),
    );
    if (!mounted || !source.mounted) return;
    source._changed();
    syncCandidate(source);
  }

  bool holds(VideoPlaybackController? player, AppLifecycleState? state) =>
      player != null &&
      (listening.retains(player) ||
          identical(player, _pipPlayer) &&
              (_pipVisible ||
                  _pipEntering ||
                  _autoArmed && state == AppLifecycleState.inactive));

  bool _canEnter(_GalleryVideoState source) =>
      source.mounted &&
      source.widget.detailControls &&
      source._activePreview &&
      source._player?.windowCompatible == true &&
      !source.widget.registry.hidden(source.widget.work);

  void syncCandidate(_GalleryVideoState source) {
    if (!mounted || !pipAvailable) return;
    if (_pipVisible || _pipEntering) {
      if (identical(_pipSource, source)) {
        unawaited(_sendPipConfig(source, armed: false));
      }
      return;
    }
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed &&
        holds(source._player, WidgetsBinding.instance.lifecycleState)) {
      return;
    }
    if (!_canEnter(source) || source._player?.allowPictureInPicture != true) {
      removeCandidate(source);
      return;
    }
    _pipSource = source;
    _pipPlayer = source._player;
    _autoArmed = autoEnabled(source) && _pipPlayer?.value?.isPlaying == true;
    unawaited(_sendPipConfig(source, armed: _autoArmed));
  }

  Future<void> _sendPipConfig(
    _GalleryVideoState source, {
    required bool armed,
  }) async {
    final value = source._player?.value;
    if (value == null || value.size.isEmpty) return;
    final context = source._windowVideoKey.currentContext;
    final box = context?.findRenderObject();
    Rect? bounds;
    if (context != null && box is RenderBox && box.attached && box.hasSize) {
      final pixels = MediaQuery.devicePixelRatioOf(context);
      final topLeft = box.localToGlobal(Offset.zero) * pixels;
      final bottomRight =
          box.localToGlobal(box.size.bottomRight(Offset.zero)) * pixels;
      if (topLeft.isFinite && bottomRight.isFinite) {
        bounds = Rect.fromPoints(topLeft, bottomRight);
      }
    }
    final next = (
      armed: armed,
      playing: value.isPlaying,
      size: value.size,
      bounds: bounds,
    );
    if (next == _lastPipConfig) return;
    _lastPipConfig = next;
    try {
      await _pipChannel.invokeMethod<void>('configure', {
        'auto': armed,
        'playing': value.isPlaying,
        'width': value.size.width.round(),
        'height': value.size.height.round(),
        if (bounds != null)
          'rect': [
            bounds.left.round(),
            bounds.top.round(),
            bounds.right.round(),
            bounds.bottom.round(),
          ],
      });
    } on PlatformException {
      if (_lastPipConfig == next) _lastPipConfig = null;
    }
  }

  Future<void> enterPictureInPicture(_GalleryVideoState source) async {
    if (!pipAvailable ||
        !_canEnter(source) ||
        source._player?.allowPictureInPicture != true ||
        _pipEntering ||
        _pipVisible) {
      return;
    }
    _pipSource = source;
    _pipPlayer = source._player;
    _pipEntering = true;
    // Android accepts the request before delivering the actual mode callback.
    // Hold the active engine through an intervening Flutter lifecycle event.
    _pipEntryDeadline = Timer(const Duration(seconds: 2), _cancelPipEntry);
    var accepted = false;
    try {
      await _sendPipConfig(source, armed: false);
      if (!mounted || !_pipEntering || !identical(_pipSource, source)) return;
      accepted = await _pipChannel.invokeMethod<bool>('enter') == true;
    } on PlatformException {
      // Android can decline PiP when the device or current policy blocks it.
    } finally {
      if (!accepted && identical(_pipSource, source)) _cancelPipEntry();
    }
  }

  void _finishPipEntry() {
    _pipEntering = false;
    _pipEntryDeadline?.cancel();
    _pipEntryDeadline = null;
  }

  void _cancelPipEntry() {
    if (!_pipEntering) return;
    _finishPipEntry();
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      unawaited(_pipPlayer?.stop(reason: VideoStopReason.background));
    } else if (_pipSource case final source?) {
      syncCandidate(source);
    }
  }

  void removeCandidate(_GalleryVideoState source) {
    if (!identical(_pipSource, source)) return;
    _finishPipEntry();
    _autoArmed = false;
    _pipSource = null;
    _pipPlayer = null;
    _lastPipConfig = null;
    if (pipAvailable) {
      unawaited(_pipChannel.invokeMethod<void>('disable').onError((_, _) {}));
    }
  }

  Future<void> _nativePipEvent(MethodCall call) async {
    if (!mounted) return;
    final player = _pipPlayer;
    if (call.method == 'toggle' && _pipVisible && player != null) {
      if (player.value?.isPlaying == true) {
        await player.pause();
      } else {
        await player.start();
      }
      return;
    }
    if (call.method != 'mode') return;
    _finishPipEntry();
    final active = call.arguments == true;
    _pipExit?.cancel();
    if (active) {
      _autoArmed = false;
      setState(() => _pipVisible = true);
    } else if (_pipVisible) {
      setState(() => _pipVisible = false);
      _pipExit = Timer(const Duration(milliseconds: 350), () {
        if (!_pipVisible &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed &&
            identical(player, _pipPlayer)) {
          unawaited(player?.stop(reason: VideoStopReason.background));
        }
      });
    }
  }

  // Observe a committed pop only. A cancelled predictive-back gesture leaves
  // the route, the video's surface and the audio owner untouched.
  void onDeparture(_GalleryVideoState source) {
    if (!listening.retains(source._player) ||
        !source._ownsPlayback ||
        _mini != null ||
        source._fullscreen ||
        _pipVisible ||
        source._handoff?._parent != null) {
      return;
    }
    final router = GoRouter.maybeOf(source.context);
    if (router == null) return;
    final loan = source._handoff ?? GalleryVideoHandoff._(source);
    if (!loan.current) return;
    source._handoff = loan;
    loan._watch();
    loan.acceptDetail(source.widget.work);
    if (!loan.current) return;
    loan._destination = null;
    loan.userPaused = source._userPaused;
    removeCandidate(source);
    park(loan, router, ModalRoute.of(source.context), bar: true);
  }

  void park(
    GalleryVideoHandoff loan,
    GoRouter router,
    ModalRoute<dynamic>? route, {
    required bool bar,
  }) {
    loan._parkedInMini = true;
    loan.bindRoute(null);
    loan.mount(reload: () async => closeMini());
    loan.addListener(_miniChanged);
    loan.player.addListener(_miniChanged);
    setState(() {
      _mini = loan;
      _bar = bar;
      _miniRouter = router;
      _miniDeparture = route;
    });
    _miniChanged();
  }

  Widget _audioAction(String label, IconData icon, VoidCallback pressed) =>
      Semantics(
        label: label,
        button: true,
        child: IconButton(
          key: ValueKey('mini:$label'),
          onPressed: pressed,
          icon: Icon(icon),
        ),
      );

  bool _panel = false;
  void showPanel(bool value) {
    if (mounted && value != _panel) setState(() => _panel = value);
  }

  void togglePresentation() => setState(() => _bar = !_bar);

  Future<void> openMini(BuildContext context, _GalleryVideoState source) async {
    if (!_canEnter(source) || _pipVisible || _mini != null) return;
    final route = ModalRoute.of(context);
    if (route?.canPop != true) return;
    final navigator = Navigator.of(context);
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    final loan = source._handoff ?? source.widget.handle?.capture();
    if (loan == null ||
        !loan.current ||
        loan._parent != null ||
        loan._destination != null && !loan._owns(source)) {
      return;
    }
    loan.acceptDetail(source.widget.work);
    if (!loan.current) return;
    loan._destination = null;
    loan.userPaused = source._userPaused;
    listening.observe(source);
    removeCandidate(source);
    park(loan, router, route, bar: false);
    if (!await navigator.maybePop() && mounted && identical(_mini, loan)) {
      closeMini();
    }
  }

  void _miniChanged() {
    final loan = _mini;
    if (loan != null && loan.current && loan.player.engine != null) {
      listening.miniChanged(loan);
    }
    if (listening.advancing) return;
    if (!mounted ||
        loan == null ||
        (loan.current && loan.player.engine != null)) {
      return;
    }
    // The player pool may notify while replacing its engine. Close on the
    // next frame so the old owner cannot start another nested disposal.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_mini, loan)) closeMini();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  GalleryVideoHandoff? _takeMini() {
    final loan = _mini;
    if (loan != null) {
      loan.removeListener(_miniChanged);
      loan.player.removeListener(_miniChanged);
    }
    _mini = null;
    _miniRouter = null;
    _miniDeparture = null;
    _queuedFrom = null;
    return loan;
  }

  void closeMini() {
    final loan = _mini;
    if (loan == null) return;
    setState(_takeMini);
    if (listening.player == loan.player) listening.clear();
    loan.userPaused = true;
    loan.closeWindow();
  }

  Future<void> _restoreMini({bool replace = false}) async {
    final loan = _mini, router = _miniRouter;
    await _miniDeparture?.completed;
    if (!mounted ||
        loan == null ||
        router == null ||
        !identical(_mini, loan) ||
        !loan.current) {
      return;
    }
    setState(_takeMini);
    loan._parkedInMini = false;
    final data = GalleryDetailRouteData(
      videoHandoff: loan,
      initialAssetId: loan.assetId,
      episodeDirectory: listening.directory,
    );
    if (replace) {
      await router.pushReplacement<void>(workPath(loan.workRef), extra: data);
    } else {
      await router.push<void>(workPath(loan.workRef), extra: data);
    }
    loan.close();
  }

  int? _openWhenResumed;

  void _openSession(int id) {
    if (!listening.retains(_mini?.player) || listening.generation != id) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      _openWhenResumed = id;
      return;
    }
    unawaited(_restoreMini(replace: _queuedFrom?.isCurrent == true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        !listening.retains(_mini?.player)) {
      unawaited(_mini?.player.pause());
    }
    if (state == AppLifecycleState.resumed) {
      listening.tick();
      unawaited(listening.checkTime());
      final open = _openWhenResumed;
      _openWhenResumed = null;
      if (open != null) _openSession(open);
      if (_queuedFrom != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _queuedFrom?.isCurrent == true) {
            unawaited(_restoreMini(replace: true));
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget miniAction(String label, IconData icon, VoidCallback onPressed) =>
        Semantics(
          label: ht(label),
          child: IconButton(
            key: ValueKey(label),
            onPressed: onPressed,
            icon: Icon(icon),
          ),
        );
    Widget video(VideoPlaybackController player) {
      final engine = player.engine;
      if (engine == null) return const SizedBox.shrink();
      return Center(
        child: AspectRatio(
          aspectRatio: engine.value.aspectRatio,
          child: engine.view,
        ),
      );
    }

    final loan = _mini;
    final pip = _pipVisible ? _pipPlayer : null;
    final unobstructed =
        !_pipVisible &&
        !_panel &&
        workSelectionBarDepth.value == 0 &&
        MediaQuery.viewInsetsOf(context).bottom == 0;
    return _GalleryPlaybackWindowScope(
      windows: this,
      available: pipAvailable,
      showBar: loan != null && unobstructed && _bar,
      presentedPlayer: _pipVisible ? pip : loan?.player,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(offstage: _pipVisible, child: widget.child),
          if (_pipVisible)
            ColoredBox(
              key: const ValueKey('video-picture-in-picture'),
              color: Colors.black,
              child: pip == null || !pip.windowCompatible
                  ? const SizedBox.expand()
                  : ListenableBuilder(
                      listenable: pip,
                      builder: (_, _) => video(pip),
                    ),
            ),
          if (loan != null && unobstructed && _bar)
            Positioned(
              left: 8,
              right: 8,
              bottom: MediaQuery.paddingOf(context).bottom + 78,
              child: ListenableBuilder(
                listenable: Listenable.merge([loan, loan.player, listening]),
                builder: (context, _) {
                  if (!loan.current || loan.player.engine == null) {
                    return const SizedBox.shrink();
                  }
                  final playing = loan.player.value?.isPlaying == true;
                  return Material(
                    color: Colors.transparent,
                    child: WowGlassSurface(
                      child: SizedBox(
                        height: 64,
                        child: Row(
                          children: [
                            const SizedBox(width: 12),
                            Expanded(
                              child: InkWell(
                                onTap: _restoreMini,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      listening.work?.title ?? '播放中',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (MediaQuery.textScalerOf(
                                          context,
                                        ).scale(12) <=
                                        18)
                                      Text(
                                        listening.sleepLabel ??
                                            videoTime(
                                              loan.player.value?.position ??
                                                  Duration.zero,
                                            ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            _audioAction(
                              playing ? '暂停' : '播放',
                              playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              () => listening.playPause(!playing),
                            ),
                            _audioAction('播放队列', Icons.queue_music_rounded, () {
                              final overlay = _miniRouter
                                  ?.routerDelegate
                                  .navigatorKey
                                  .currentState
                                  ?.overlay;
                              if (overlay != null) {
                                unawaited(
                                  listening.showQueue(overlay.context, null),
                                );
                              }
                            }),
                            _audioAction('结束播放并清空临时队列', Icons.close, closeMini),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          if (loan != null && unobstructed && !_bar)
            Positioned(
              right: 12,
              bottom: MediaQuery.paddingOf(context).bottom + 86,
              child: ListenableBuilder(
                listenable: Listenable.merge([loan, loan.player]),
                builder: (context, _) {
                  if (!loan.current || loan.player.engine == null) {
                    return const SizedBox.shrink();
                  }
                  final playing = loan.player.value?.isPlaying == true;
                  return Material(
                    clipBehavior: Clip.antiAlias,
                    borderRadius: BorderRadius.circular(12),
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    elevation: 6,
                    child: SizedBox(
                      width: 200,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            height: 96,
                            child: GestureDetector(
                              onTap: _restoreMini,
                              child: ColoredBox(
                                color: Colors.black,
                                child: video(loan.player),
                              ),
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              miniAction(
                                playing ? 'hPause618' : 'hPlay75',
                                playing ? Icons.pause : Icons.play_arrow,
                                () async {
                                  if (loan.current && identical(loan, _mini)) {
                                    loan.userPaused = playing;
                                    if (playing) {
                                      await loan.player.pause();
                                    } else {
                                      await loan.player.start();
                                    }
                                  }
                                },
                              ),
                              _audioAction(
                                '收成播放栏',
                                Icons.view_agenda_outlined,
                                togglePresentation,
                              ),
                              miniAction(
                                'hPlayerExpandVideo',
                                Icons.open_in_full,
                                _restoreMini,
                              ),
                              miniAction(
                                'hCloseViewer223',
                                Icons.close,
                                closeMini,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    workSelectionBarDepth.removeListener(_selectionChanged);
    listening.dispose();
    final loan = _takeMini();
    if (loan != null) loan.closeWindow();
    _finishPipEntry();
    _pipExit?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (_android) _pipChannel.setMethodCallHandler(null);
    super.dispose();
  }
}
