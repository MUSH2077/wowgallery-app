part of 'gallery_video.dart';

typedef _EntryKey = (String, String, String?);
typedef _Entry = ({_EntryKey key, String title, String session});

/// Owns intent and session-only state above routes. The active widget or a
/// parked loan retains the engine. Neither the queue nor Android stores URLs.
class _Listening extends ChangeNotifier {
  _Listening(this.windows);
  final _GalleryPlaybackWindowsState windows;
  SleepCountdown sleep = SleepCountdown();
  final orderer = PlaybackOrder<_EntryKey>();
  final temporary = <_Entry>[];
  String order = 'forward', end = 'next';
  bool enabled = false, advancing = false;
  int generation = 0, attempt = 0;
  static int _serial = DateTime.now().microsecondsSinceEpoch;
  String? _session, _proxy;
  bool _mask = false;
  Object? _published;
  Timer? _clock;
  VideoPlaybackController? player;
  SourceRegistry? registry;
  SourceWork? work;
  _GalleryVideoState? source;
  GalleryEpisodeDirectory? directory;
  PluginCancellation? _read;
  VideoPlaybackController? _preparing;
  bool _wasComplete = false;
  bool _waitingForControls = false;
  bool _disposed = false;
  _EntryKey? get key => player == null
      ? null
      : (
          player!.reference.work.instanceId,
          player!.reference.work.id,
          player!.reference.id,
        );
  bool get current =>
      player != null &&
      registry != null &&
      work != null &&
      _session == registry!.browseSessionContext(work!.instanceId) &&
      _proxy == SystemProxyManager.instance.contextKey &&
      registry!.store.metadata(work!.instanceId)?.enabled == true &&
      (registry!.gallery.display(work!.instanceId)['restrictedMask'] == true) ==
          _mask &&
      !registry!.accountNeedsLogin(work!.instanceId) &&
      !registry!.hidden(work!);
  // An idle or paused engine need not emit another frame after revocation.
  void revalidate() {
    final p = player;
    if (p == null || current) return;
    clear();
    unawaited(p.stop(reason: VideoStopReason.accountChanged));
  }

  bool retains(VideoPlaybackController? value) =>
      enabled && value != null && player == value && current;
  Map<String, dynamic> preferences(SourceRegistry r, String id) =>
      VideoState(r.store.preferences).preferences(id);
  String? get sleepLabel {
    if (sleep.remaining case final left?) return '定时停播 · ${videoTime(left)}';
    if (sleep.episodes case final n?) {
      return sleep.currentOnly ? '本集结束暂停' : '再播 $n 集（含当前集）';
    }
    return null;
  }

  void observe(_GalleryVideoState owner) {
    final p = owner._player;
    if (p == null ||
        !owner.mounted ||
        !owner._ownsPlayback ||
        p.loop ||
        advancing) {
      return;
    }
    final w = owner.widget.work, r = owner.widget.registry;
    if (p != player) {
      if (p.value?.isPlaying != true && player != null) return;
      if (pendingPart) {
        pendingPart = false;
        _pendingDeadline?.cancel();
      }
      temporary.removeWhere(
        (item) => item.session != r.browseSessionContext(item.key.$1),
      );
      final prefs = preferences(r, w.instanceId);
      final carry =
          key?.$1 == w.instanceId &&
          _session == r.browseSessionContext(w.instanceId) &&
          (key?.$2 == w.id ||
              temporary.any(
                (e) => e.key == (w.instanceId, w.id, p.reference.id),
              ) ||
              directory?.canOpen(r, w.ref) == true);
      if (!carry) {
        clear(keepEntries: true);
        order = prefs['playOrder'] as String;
        end = prefs['endAction'] as String;
      } else {
        if (sleep.currentOnly) sleep.cancel();
        if (enabled) owner._manual = true;
        player?.pool.retained = null;
      }
      _bind(r, w, p);
    }
    if (!current) {
      clear();
      unawaited(p.stop(reason: VideoStopReason.accountChanged));
      return;
    }
    source = owner;
    directory = owner.widget.episodeDirectory ?? directory;
    final policy = preferences(r, w.instanceId)['backgroundAudio'];
    final allowed =
        owner._eligible &&
        policy != 'off' &&
        (owner._allowListening ?? (policy == 'audible' && owner._manual));
    if (!allowed || p.muted || p.volume <= 0 || p.error != null) {
      _disable();
    } else if (p.value?.isPlaying == true &&
        !enabled &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      enabled = true;
      _VideoPlatform.listening = this;
      p.pool.retained = p;
    }
    if (enabled) _sync();
  }

  void _bind(SourceRegistry r, SourceWork w, VideoPlaybackController p) {
    registry = r;
    work = w;
    player = p;
    _session = r.browseSessionContext(w.instanceId);
    _proxy = SystemProxyManager.instance.contextKey;
    _mask = r.gallery.display(w.instanceId)['restrictedMask'] == true;
    generation = ++_serial;
    _published = null;
    _wasComplete = false;
    _waitingForControls = false;
    if (enabled) p.pool.retained = p;
  }

  void toggle(_GalleryVideoState owner) {
    if (!owner.mounted || owner._player == null) return;
    owner._allowListening = !retains(owner._player);
    observe(owner);
    if (owner._allowListening == true && !enabled) {
      showWowToast(owner.context, '有声播放时开始后台续听');
    }
    owner._changed();
  }

  void detach(_GalleryVideoState owner) {
    if (source != owner) return;
    source = null;
    if (windows._mini?.player == player ||
        owner._handoff?.current == true ||
        advancing) {
      return;
    }
    final slot = owner.widget.flow?.timer;
    if (slot != null && current && sleep.active && !pendingPart) {
      slot.pending = sleep;
      sleep = SleepCountdown();
      clear(keepEntries: true);
      return;
    }
    final id = generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (id == generation &&
          source == null &&
          !advancing &&
          windows._mini == null &&
          !pendingPart) {
        clear(keepEntries: true);
      }
    });
  }

  void interrupt([VideoPlaybackController? target]) {
    if (target != null && target != player) return;
    attempt++;
    _waitingForControls = false;
    pendingPart = false;
    _pendingDeadline?.cancel();
    _read?.cancel();
    _read = null;
    unawaited(_preparing?.pause());
  }

  void _disable() {
    if (!enabled) return;
    enabled = false;
    _published = null;
    if (player?.pool.retained == player) player?.pool.retained = null;
    if (_VideoPlatform.listening == this) {
      _VideoPlatform.listening = null;
      unawaited(
        _VideoPlatform.channel
            .invokeMethod<bool>('session')
            .catchError((Object _) => false),
      );
    }
  }

  void clear({bool keepEntries = false}) {
    _disable();
    interrupt();
    generation = ++_serial;
    sleep.cancel();
    _clock?.cancel();
    orderer.reset();
    if (!keepEntries) temporary.clear();
    player = null;
    registry = null;
    source = null;
    work = null;
    directory = null;
  }

  @override
  void dispose() {
    _disposed = true;
    clear();
    super.dispose();
  }

  void _sync() {
    final p = player;
    if (!enabled || p == null || !current) return;
    final value = p.value;
    if (value == null || !windows._android) return;
    final signature = (
      generation,
      value.isPlaying,
      value.position.inSeconds,
      p.rate,
      p.seekRevision,
      value.duration,
      sleep.bootDeadlineMs,
      entries.length > 1,
    );
    if (_published == signature) return;
    _published = signature;
    final id = generation;
    unawaited(() async {
      try {
        final ok = await _VideoPlatform.channel.invokeMethod<bool>('session', {
          'id': id,
          'deadline': sleep.bootDeadlineMs,
          'playing': value.isPlaying,
          'rate': p.rate,
          'position': value.position.inMilliseconds,
          'duration': value.duration.inMilliseconds,
          'seekable': p.seekable,
          'queue': entries.length > 1,
        });
        if (ok != true) throw StateError('无法启动媒体服务');
      } catch (_) {
        if (id != generation || !enabled) return;
        source?._allowListening = false;
        _disable();
        if (WidgetsBinding.instance.lifecycleState !=
            AppLifecycleState.resumed) {
          await p.pause();
        }
        if (source?.mounted == true) {
          showWowToast(source!.context, '系统未允许后台播放，已保留前台播放');
        }
      }
    }());
  }

  Future<void> playPause(bool play) async {
    final p = player;
    if (p == null || !current) return;
    if (play && (!await checkTime() || player != p || !current)) return;
    windows._mini?.userPaused = !play;
    source?._userPaused = !play;
    if (play) {
      await p.start();
    } else {
      interrupt();
      await p.pause();
    }
  }

  Future<void> transport(Map data) async {
    if (!enabled || data['id'] != generation || !current) return;
    final p = player!;
    switch (data['action']) {
      case 'open':
        windows._openSession(generation);
      case 'expired':
        if (data['deadline'] == sleep.bootDeadlineMs) await checkTime();
      case 'play':
        await playPause(true);
      case 'pause':
        await playPause(false);
      case 'interrupted':
        _disable();
        await playPause(false);
      case 'seek':
        final ms = data['position'];
        if (ms is int &&
            ms >= 0 &&
            p.seekable &&
            ms <= (p.value?.duration.inMilliseconds ?? 0)) {
          await p.seek(Duration(milliseconds: ms));
        }
      case 'next':
      case 'previous':
        move(delta: data['action'] == 'next' ? 1 : -1);
      case 'stop':
        if (windows._mini != null) {
          windows.closeMini();
        } else {
          source?._allowListening = false;
          source?._userPaused = true;
          clear();
          await p.stop();
        }
    }
  }

  void resetTimer() {
    _clock?.cancel();
    if (sleep.active) {
      _clock = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    }
    _sync();
    if (sleep.remaining != null) unawaited(checkTime());
    notifyListeners();
  }

  Future<bool> checkTime() async {
    if (sleep.remaining == null) return true;
    final start = attempt;
    if (windows._android) {
      try {
        final ms = await _VideoPlatform.channel.invokeMethod<int>('elapsed');
        if (ms != null) sleep.sampleBootTime(Duration(milliseconds: ms));
      } on MissingPluginException {
        // A test engine without Android bindings still has a monotonic clock.
      } on PlatformException {
        // Keep the existing deadline when a platform clock read fails.
      }
    }
    if (_disposed || start != attempt) return false;
    if (sleep.remaining == Duration.zero) {
      tick();
      return false;
    }
    _sync();
    return true;
  }

  void tick() {
    if (sleep.expire()) {
      interrupt();
      source?._userPaused = true;
      windows._mini?.userPaused = true;
      _sync();
      unawaited(player?.pause());
    }
    if (!sleep.active) _clock?.cancel();
    notifyListeners();
  }

  bool get inTemporary => temporary.any((e) => e.key == key);
  List<SourceWork> get episodes => registry == null || work == null
      ? const []
      : directory?.visibleFor(registry!, work!.ref) ?? const [];
  bool get inCollection => !inTemporary && episodes.length > 1;
  List<_Entry> get parts {
    final w = work;
    if (w == null || key == null) return [];
    final ids = galleryVideoParts(w);
    if (ids.isEmpty) return [(key: key!, title: w.title, session: _session!)];
    return [
      for (final (i, index) in ids.indexed)
        (
          key: (w.instanceId, w.id, '${w.assets[index]['id']}'),
          title: 'P${i + 1} · ${w.assets[index]['title'] ?? w.title}',
          session: _session!,
        ),
    ];
  }

  List<_Entry> get entries {
    if (inTemporary) return temporary;
    final list = episodes;
    if (list.length > 1) {
      return [
        for (final item in list)
          (
            key: (item.instanceId, item.id, null),
            title: item.title,
            session: _session!,
          ),
      ];
    }
    return parts;
  }

  _EntryKey? get unit => inCollection ? (key!.$1, key!.$2, null) : key;
  Timer? _pendingDeadline;
  bool pendingPart = false;

  bool finish(_GalleryVideoState owner) {
    if (player != owner._player || !owner._ownsPlayback || !current) {
      return false;
    }
    return _completed(owner);
  }

  void miniChanged(GalleryVideoHandoff loan) {
    if (loan.player != player || !current || advancing) return;
    if (enabled) _sync();
    if (!loan.player.completed) {
      _wasComplete = false;
      return;
    }
    if (_wasComplete) return;
    _wasComplete = true;
    _completed(null);
  }

  void resumeCompletion(_GalleryVideoState owner) {
    if (!_waitingForControls || owner._controlsPopup || owner._fullscreen) {
      return;
    }
    _waitingForControls = false;
    if (owner == source &&
        owner.mounted &&
        player?.completed == true &&
        !owner._userPaused) {
      finish(owner);
    }
  }

  bool _completed(_GalleryVideoState? owner) {
    if (advancing || player!.error != null) return true;
    _waitingForControls = false;
    final collection = inCollection;
    final p = parts;
    final i = p.indexWhere((e) => e.key == key);
    final moreParts = collection && i >= 0 && i + 1 < p.length;
    if (!moreParts && sleep.finish(generation)) {
      resetTimer();
      unawaited(player!.pause());
      return true;
    }
    if (owner?.widget.flow != null && !inTemporary) return true;
    if (owner != null && !owner._activePreview && !enabled) return true;
    if (owner != null &&
        (owner._controlsPopup || owner._fullscreen) &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _waitingForControls = true;
      return true;
    }
    if (sleep.episodes == null && end == 'pause') return true;
    if (sleep.episodes == null && end == 'loop' && !collection) {
      unawaited(playPause(true));
      return true;
    }
    if (!inTemporary &&
        p.length > 1 &&
        work?.playbackSequence?.autoAdvance != true) {
      return true;
    }
    if (moreParts) {
      playEntry(p[i + 1], automatic: true);
    } else if (collection && end == 'loop' && sleep.episodes == null) {
      playEntry(entries.firstWhere((e) => e.key == unit), automatic: true);
    } else {
      move(automatic: true);
    }
    return true;
  }

  void move({int delta = 1, bool automatic = false}) {
    if (!current || unit == null || advancing) return;
    final list = entries;
    final target = orderer.move(
      list.map((e) => e.key).toList(),
      unit!,
      order: order,
      wrap: end == 'repeatAll',
      delta: delta,
    );
    if (target == null) {
      if (automatic && sleep.episodes != null) {
        sleep.cancel();
        resetTimer();
      }
      return;
    }
    if (target == key && !inCollection) {
      unawaited(playPause(true));
      return;
    }
    playEntry(list.firstWhere((e) => e.key == target), automatic: automatic);
  }

  void playEntry(_Entry entry, {bool automatic = false}) {
    if (!current || advancing) return;
    final owner = source;
    final target = entry.key;
    if (!automatic && sleep.currentOnly) {
      sleep.cancel();
      resetTimer();
    }
    if (entry.session != registry!.browseSessionContext(target.$1)) return;
    if (automatic &&
        owner != null &&
        !inTemporary &&
        target.$1 == key!.$1 &&
        target.$2 == key!.$2 &&
        target.$3 != null &&
        owner._activePreview &&
        owner.widget.onCompleted != null) {
      final p = player!;
      final continuation = GalleryVideoContinuation._(
        registry!,
        work!,
        p.reference.id,
        p.muted,
        p.volume,
        p.rate,
        selection: owner._selection,
        target: target.$3,
      );
      final id = attempt;
      pendingPart = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (current &&
            id == attempt &&
            owner.mounted &&
            owner._activePreview &&
            p.completed &&
            player == p) {
          owner.widget.onCompleted?.call(continuation);
        }
        if (id == attempt && pendingPart) {
          // A new part may need a fresh format catalog before it can attach.
          _pendingDeadline?.cancel();
          _pendingDeadline = Timer(const Duration(seconds: 30), () {
            if (id != attempt || !pendingPart) return;
            pendingPart = false;
            if (source == null && windows._mini == null) {
              clear(keepEntries: true);
            }
          });
        }
      });
      return;
    }
    if (owner != null && !owner._activePreview && !enabled) return;
    unawaited(_switch(entry));
  }

  /// Resolve through the same registry and metered-network policy as detail.
  /// Never attempt to present a format picker on a locked screen.
  Future<void> _switch(_Entry entry) async {
    final r = registry!, old = player!, owner = source;
    final router =
        windows._miniRouter ??
        (owner != null && owner.mounted
            ? GoRouter.maybeOf(owner.context)
            : null);
    if (router == null || advancing) return;
    final target = WorkRef(entry.key.$1, entry.key.$2);
    final epoch = ++attempt;
    advancing = true;
    final read = _read = PluginCancellation();
    VideoPlaybackController? candidate;
    _GalleryVideoFormats? formats;
    bool committed = false;
    void check() {
      if (epoch != attempt ||
          !windows.mounted ||
          !current ||
          player != old ||
          r.browseSessionContext(target.instanceId) != entry.session ||
          r.accountNeedsLogin(target.instanceId) ||
          sleep.remaining == Duration.zero ||
          (!enabled &&
              WidgetsBinding.instance.lifecycleState !=
                  AppLifecycleState.resumed)) {
        throw const PluginExecutionException('队列播放已取消', code: 'cancelled');
      }
      read.check();
    }

    try {
      check();
      final next = await r.getWork(target, cancellation: read);
      check();
      final description = await r.descriptionFor(
        target.instanceId,
        cancellation: read,
      );
      check();
      final masked =
          r.gallery.display(next.instanceId)['restrictedMask'] == true &&
          next.rating != null &&
          !const {
            'safe',
            'general',
            'g',
            's',
            'all',
          }.contains(next.rating!.toLowerCase());
      if (!description.playback.supported ||
          next.instanceId != target.instanceId ||
          next.id != target.id ||
          masked ||
          r.hidden(next) ||
          next.assets.isEmpty ||
          entry.key.$3 == null && directory?.canOpen(r, target) != true) {
        throw const FormatException('队列条目不可用');
      }
      final assetId =
          entry.key.$3 ??
          next.playbackSequence?.assetIds.firstOrNull ??
          next.initialPlaybackAssetId ??
          '${next.assets.first['id']}';
      final asset = next.assets
          .where((a) => '${a['id']}' == assetId)
          .singleOrNull;
      if (asset == null || !galleryVideoAvailable(r, asset)) {
        throw const FormatException('视频已不可用');
      }
      final media = SourceMediaItem.fromJson(asset);
      if (media.loop || enabled && media.hasAudio == false) {
        throw const FormatException('无法续听此素材');
      }
      final ref = AssetRef(target, media.id);
      final prefs = preferences(r, target.instanceId);
      String? variant;
      if (media.hasFormatCatalog) {
        final catalog = await r.mediaCatalog(ref, cancellation: read);
        check();
        var limit = prefs['formatHeight'] as int;
        final cellular = prefs['formatHeightCellular'] as int;
        if (cellular > 0 &&
            cellular < limit &&
            await _isMeteredVideoNetwork()) {
          limit = cellular;
        }
        check();
        final choices = await chooseGalleryPlaybackDefaults(
          catalog,
          limit: limit,
          preferAac: prefs['formatAudio'] == 'aac',
          preferredCodec: '${prefs['videoCodec']}',
          preferHdr: prefs['preferHdr'] == true,
          read: read,
          check: () {
            check();
            r.checkMediaCatalogCurrent(catalog);
          },
        );
        check();
        final selection = choices.preferred;
        if (selection == null ||
            selection.catalog.sourcePreview == true ||
            enabled && selection.catalog.hasAudio == false) {
          throw const FormatException('请返回详情选择清晰度');
        }
        formats = _GalleryVideoFormats(r, ref);
        variant = formats.remember(selection, read);
      } else {
        final variants = media.playableVariants
          ..sort(
            (a, b) => (a.data['bitRate'] as num? ?? 0).compareTo(
              b.data['bitRate'] as num? ?? 0,
            ),
          );
        variant =
            (prefs['version'] == 'lowest' ? variants.first : variants.last).id;
      }
      String? account;
      for (final field in {
        '${description.auth.data['identityCredential'] ?? 'userId'}',
        'username',
      }) {
        account = await r.knownInteractionAccount(target.instanceId, field);
        check();
        if (account != null) break;
      }
      final settings = VideoState(r.store.preferences);
      final history =
          r.gallery.local(target.instanceId)['recordHistory'] != false;
      late final VideoPlaybackController p;
      candidate = _preparing = p =
          VideoPlaybackController(
              reference: ref,
              pool: old.pool,
              muted: old.muted,
              rate: old.rate,
              allowPictureInPicture: true,
              resume: history
                  ? settings.progress(
                          next.instanceId,
                          account,
                          next.id,
                          media.id,
                        ) ??
                        Duration.zero
                  : Duration.zero,
              onPosition: (time) => settings.saveProgress(
                next.instanceId,
                account,
                next.id,
                media.id,
                time,
                loop: false,
                recordHistory:
                    history &&
                    entry.session == r.browseSessionContext(next.instanceId) &&
                    r.gallery.local(next.instanceId)['recordHistory'] != false,
              ),
              open: (requested, cancel) {
                if (entry.session != r.browseSessionContext(next.instanceId)) {
                  throw const FormatException('账号已变化');
                }
                return formats?.open(requested, cancel) ??
                    r.openPlayback(requested, cancellation: cancel);
              },
              focus: () => _VideoPlatform.focus(p),
              onPlaying: (v) => _VideoPlatform.playing(p, v),
            )
            ..variantId = variant
            ..volume = old.volume
            ..manualPlayback = true;
      check();
      await p.prepare();
      if (!await checkTime()) return;
      check();
      if (p.error != null || p.engine == null) {
        throw const FormatException('无法准备下一项');
      }
      final loan = GalleryVideoHandoff._queued(r, next, media, p, formats);
      loan.acceptDetail(next);
      if (!loan.current) throw const FormatException('队列授权已过期');
      final oldLoan = windows._takeMini();
      oldLoan?.closeWindow();
      source = null;
      _bind(r, next, p);
      committed = true;
      loan._watch();
      final previousRoute = owner != null && owner.mounted
          ? ModalRoute.of(owner.context)
          : null;
      final restore = oldLoan == null && previousRoute?.isCurrent == true;
      if (restore &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        loan.mount(reload: () async => loan.closeWindow());
        unawaited(
          router.pushReplacement<void>(
            workPath(next.ref),
            extra: GalleryDetailRouteData(
              videoHandoff: loan,
              initialAssetId: media.id,
              episodeDirectory: directory,
            ),
          ),
        );
      } else {
        if (restore) windows._queuedFrom = previousRoute;
        windows.park(loan, router, null, bar: windows._bar);
      }
      await p.start();
      if (enabled && p == player) _sync();
    } catch (error) {
      if (epoch == attempt && windows.mounted) {
        final context = router.routerDelegate.navigatorKey.currentContext;
        if (context != null && context.mounted) {
          showWowToast(context, sourceError(error), tone: WowToastTone.error);
        }
      }
    } finally {
      if (!committed) {
        candidate?.dispose();
        formats?.dispose();
        read.cancel();
      }
      if (_read == read) _read = null;
      _preparing = null;
      advancing = false;
      if (windows.mounted) windows._miniChanged();
    }
  }
}
