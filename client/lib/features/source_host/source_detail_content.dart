part of 'source_detail.dart';

bool _usesImageDetailLayout(SourceWork work) =>
    work.type != 'manga' &&
    (work.assets.isNotEmpty || jsonMap(work.data['animation']).isNotEmpty) &&
    work.assets.every((asset) {
      final kind = SourceMediaItem.fromJson(asset).kind;
      return kind == SourceMediaKind.image ||
          kind == SourceMediaKind.animatedImage ||
          kind == SourceMediaKind.frameAnimation;
    });

class _WorkDetailContent {
  _WorkDetailContent(
    this._workRef, {
    required this.registryProvider,
    required this.routePreview,
    required this.transition,
    required this.initialAssetId,
    required this.videoHandoff,
    required this.routeEpisodeDirectory,
    required this.playSelectedEpisode,
    required this.bindSession,
    required this.responseCurrent,
    required this.active,
    required this.changed,
    required this.reportError,
  });
  final WorkRef Function() _workRef;
  WorkRef get workRef => _workRef();
  final Future<SourceRegistry> Function() registryProvider;
  final Future<int> Function() bindSession;
  final bool Function(int) responseCurrent;
  final bool Function() active;
  final VoidCallback changed;
  final ValueChanged<Object> reportError;
  final videoBackVisible = ValueNotifier(true);
  final videoRatios = <String, double>{};
  double videoRatio(Map<String, dynamic> asset) {
    final media = SourceMediaItem.fromJson(asset);
    final ratio = videoRatios[media.id];
    if (ratio != null) return ratio;
    if (videoOrientation(asset) != VideoOrientation.unknown) {
      return media.width! / media.height!;
    }
    final source = registry;
    final summary = source == null
        ? null
        : routePreview()?.resolve(source, workRef);
    final first = summary?.assets.firstOrNull;
    if (first != null &&
        (first['id'] == media.id ||
            summary?.initialPlaybackAssetId == media.id) &&
        videoOrientation(first) != VideoOrientation.unknown) {
      return (first['width'] as num) / (first['height'] as num);
    }
    return 16 / 9;
  }

  final wallpaperFrames = <String, GalleryPreviewOrigin? Function()>{};
  final GalleryDetailPreview? Function() routePreview;
  final GalleryDetailTransition? Function() transition;
  final String? Function() initialAssetId;
  final GalleryVideoHandoff? Function() videoHandoff;
  final GalleryEpisodeDirectory? routeEpisodeDirectory;
  GalleryEpisodeDirectory? _loadedEpisodeDirectory;
  GalleryEpisodeDirectory? get episodeDirectory =>
      routeEpisodeDirectory ?? _loadedEpisodeDirectory;
  PluginCancellation? _episodeRead;
  Object? episodeDirectoryError;
  bool episodeDirectoryLoading = false;
  String? get _directoryOperation =>
      PlaybackCapabilities(description).operation(VideoFeature.episodes);
  bool get offersEpisodeDirectory =>
      _directoryOperation != null &&
      jsonMap(work?.data['episodeDirectory']).isNotEmpty;
  bool playSelectedEpisode;
  bool _autoPlayOnEntry = true;
  ScrollController? _scroll;
  final imageLayoutKey = GlobalKey();
  final imageMediaKey = GlobalKey();
  double _columnWidth = 0;
  int? _retainedPage;
  double? _retainedOffset;
  final videoHeaderScroll = ScrollController(keepScrollOffset: false);
  final videoHeaderPlaying = ValueNotifier<({String assetId, bool playing})?>(
    null,
  );
  String? _pinnedAsset;

  bool get pinnedVideoPlaying =>
      _pinnedAsset == videoHeaderPlaying.value?.assetId &&
      videoHeaderPlaying.value?.playing == true;

  void reportPinnedVideo(String assetId, bool playing) {
    if (!active() || _pinnedAsset != assetId) return;
    videoHeaderPlaying.value = (assetId: assetId, playing: playing);
  }

  Future<void> expandPinnedVideo({bool animate = true}) async {
    if (!videoHeaderScroll.hasClients ||
        videoHeaderScroll.position.pixels <= 0) {
      return;
    }
    if (!animate) {
      // Commit the header position before a tab change can interrupt the
      // nested scroll activity that reveals the timestamp's target.
      videoHeaderScroll.jumpTo(0);
      return;
    }
    await videoHeaderScroll.animateTo(
      0,
      duration: WowDesignTokens.standardMotion,
      curve: WowDesignTokens.outQuintEnter,
    );
  }

  PageController? _pages;
  ({String instanceId, String workId, String assetId})? _videoPosition;
  ({String assetId, GalleryVideoContinuation playback})? _videoContinuation;
  ({String assetId, GalleryVideoHandoff? preview})? _requestedPart;
  int mediaRevision = 0, imageRevision = 0;
  void retryImage() {
    imageRevision++;
    changed();
  }

  bool accessFailure(Object error) {
    final cause = error is SourceImageFailure ? error.cause : error;
    return cause is PluginExecutionException &&
        const [
          'auth',
          'auth_changed',
          'permission',
          'forbidden',
          'disabled',
        ].contains(cause.code);
  }

  void _alignDetail(SourceWork work) {
    final visual = transition();
    final before =
        _transitionPreview ?? visual?.preview.resolve(visual.registry, workRef);
    Object geometry(SourceWork? value) => [
      for (final asset in value?.assets ?? <Map<String, dynamic>>[])
        [asset['id'], asset['width'], asset['height']],
    ];
    visual?.acceptDetail(work);
    final changedGeometry =
        jsonEncode(geometry(before)) != jsonEncode(geometry(work));
    if (before != null &&
        _usesImageDetailLayout(before) &&
        _usesImageDetailLayout(work) &&
        before.assets.isNotEmpty &&
        work.assets.isNotEmpty &&
        visual?.current != false) {
      if (!changedGeometry) return;
      // A late response must follow the page the reader reached, even when
      // the originally tapped attachment is now somewhere else.
      final assets = before.assets;
      int mappedIndex(int index) {
        final id = assets[index]['id'];
        final found = work.assets.indexWhere((a) => a['id'] == id);
        return found < 0 ? index.clamp(0, work.assets.length - 1) : found;
      }

      final pages = _pages;
      if (horizontalMedia(work)) {
        final current =
            pages != null &&
                pages.positions.length == 1 &&
                pages.position.hasContentDimensions
            ? pages.page?.round()
            : null;
        final index = (current ?? _mediaIndex(before)).clamp(
          0,
          assets.length - 1,
        );
        final next = mappedIndex(index);
        if (index == next) return;
        _retainedPage = next;
      } else if (_scroll?.positions.length == 1 &&
          _scroll!.position.hasPixels &&
          _columnWidth > 0) {
        double extent(Map<String, dynamic> asset) {
          final w = (asset['width'] as num?)?.toDouble() ?? 0;
          final h = (asset['height'] as num?)?.toDouble() ?? 0;
          return w > 0 && h > 0 ? _columnWidth * h / w : _columnWidth;
        }

        var remaining = _scroll!.offset;
        var index = 0;
        while (index < assets.length - 1 &&
            remaining >= extent(assets[index])) {
          remaining -= extent(assets[index++]);
        }
        final next = mappedIndex(index);
        final oldHeight = extent(assets[index]);
        final newHeight = extent(work.assets[next]);
        final within = remaining >= oldHeight
            ? newHeight + (remaining - oldHeight)
            : remaining * newHeight / oldHeight;
        _retainedOffset =
            work.assets
                .take(next)
                .fold<double>(0, (height, a) => height + extent(a)) +
            within;
        if ((_retainedOffset! - _scroll!.offset).abs() < .01) return;
      }
    } else if (visual == null || visual.current && !changedGeometry) {
      return;
    }
    final scroll = _scroll, pages = _pages;
    _scroll = null;
    _pages = null;
    mediaRevision++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scroll?.dispose();
      pages?.dispose();
    });
  }

  ScrollController? mediaScroll(SourceWork work, double width) {
    _columnWidth = width;
    final visual = transition();
    if (visual == null &&
        !_usesImageDetailLayout(work) &&
        videoHandoff()?.current != true &&
        _videoPositionIndex(work) < 0) {
      return null;
    }
    final horizontal = horizontalMedia(work);
    return _scroll ??= ScrollController(
      keepScrollOffset: false,
      initialScrollOffset:
          _retainedOffset ??
          work.assets
              .take(
                horizontal ||
                        galleryVideoParts(work).isNotEmpty ||
                        (_videoPositionIndex(work) < 0 &&
                            visual != null &&
                            !visual.current)
                    ? 0
                    : _mediaIndex(work).clamp(0, work.assets.length),
              )
              .fold<double>(0, (height, asset) {
                final w = (asset['width'] as num? ?? 1).toDouble();
                final h = (asset['height'] as num? ?? 1).toDouble();
                return height + (w > 0 && h > 0 ? width * h / w : width);
              }),
    );
  }

  int _mediaIndex(SourceWork work) {
    final returned = _videoPositionIndex(work);
    if (returned >= 0) return returned;
    // A feed cover can have a different ID from the authoritative video part.
    final visualIndex = transition()?.indexIn(work) ?? -1;
    if (visualIndex >= 0) return visualIndex;
    final requested = _requestedPage(work);
    if (requested >= 0) return requested;
    final video = videoHandoff();
    if (video?.current != true) return 0;
    final index = work.assets.indexWhere(
      (asset) => SourceMediaItem.fromJson(asset).id == video!.assetId,
    );
    return index < 0 ? 0 : index;
  }

  int _requestedPage(SourceWork work) {
    final id = initialAssetId();
    final source = registry;
    if (id == null ||
        source == null ||
        routePreview()?.resolve(source, work.ref) == null) {
      return -1;
    }
    return work.assets.indexWhere((asset) => asset['id']?.toString() == id);
  }

  bool horizontalMedia(SourceWork work) =>
      registry?.gallery.usesHorizontalDetail(
        work.instanceId,
        imageOnly: _usesImageDetailLayout(work),
      ) ??
      _usesImageDetailLayout(work);

  PageController? mediaPages(SourceWork work) =>
      transition() == null &&
          videoHandoff()?.current != true &&
          _videoPositionIndex(work) < 0 &&
          _requestedPage(work) < 0 &&
          !_usesImageDetailLayout(work)
      ? null
      : _pages ??= PageController(
          keepPage: false,
          initialPage:
              _retainedPage ??
              _mediaIndex(
                work,
              ).clamp(0, (work.assets.length - 1).clamp(0, 0x7fffffff)),
        );
  int _videoPositionIndex(SourceWork value) {
    final returned = _videoPosition;
    if (returned == null ||
        returned.instanceId != value.instanceId ||
        returned.workId != value.id) {
      return -1;
    }
    return value.assets.indexWhere(
      (asset) => '${asset['id']}' == returned.assetId,
    );
  }

  void videoFullscreenReturned(
    SourceWork expected,
    SourceWork fresh,
    String assetId,
  ) => _selectVideoPart(expected, fresh, assetId);

  bool videoPartActive(SourceWork value, int index) {
    final selected = _videoPositionIndex(value);
    return selected < 0 || selected == index;
  }

  int selectedVideoPart(SourceWork work, List<int> parts) {
    final returned = _videoPositionIndex(work);
    if (parts.contains(returned)) return returned;
    if (transition() != null || videoHandoff()?.current == true) {
      final index = _mediaIndex(work);
      if (parts.contains(index)) return index;
    }
    return parts.first;
  }

  bool claimPartPlayback(SourceWork expected, String assetId) {
    final request = _requestedPart;
    if (!active() ||
        !identical(work, expected) ||
        request == null ||
        request.assetId != assetId) {
      return false;
    }
    _requestedPart = null;
    return request.preview?.playsPreviewOnEntry != false;
  }

  void videoPartSelected(
    SourceWork expected,
    String assetId, {
    bool startPlayback = false,
  }) {
    if (!active() || !identical(work, expected)) {
      return;
    }
    if (videoHandoff()?.assetId != assetId) {
      videoHandoff()?.retireForPartChange();
    }
    _selectVideoPart(expected, expected, assetId, startPlayback: startPlayback);
  }

  GalleryVideoContinuation? videoContinuationFor(
    SourceWork value,
    String assetId,
  ) {
    final pending = _videoContinuation;
    final source = registry;
    return source != null &&
            pending?.assetId == assetId &&
            pending!.playback.matches(source, value, assetId)
        ? pending.playback
        : null;
  }

  void videoCompleted(
    SourceWork expected,
    String assetId,
    GalleryVideoContinuation playback,
  ) {
    if (!active() || !identical(work, expected) || registry == null) {
      return;
    }
    SourcePlaybackSequence? sequence;
    try {
      sequence = expected.playbackSequence;
    } on FormatException {
      return;
    }
    if (sequence?.autoAdvance != true) {
      return;
    }
    final selected = _videoPositionIndex(expected);
    if (selected >= 0 && '${expected.assets[selected]['id']}' != assetId) {
      return;
    }
    final next = playback.next;
    if (next == null ||
        !expected.assets.any((asset) => '${asset['id']}' == next.id) ||
        !playback.matches(registry!, expected, next.id)) {
      return;
    }
    videoHandoff()?.retireForPartChange();
    _selectVideoPart(expected, expected, next.id, continuation: playback);
  }

  void _selectVideoPart(
    SourceWork expected,
    SourceWork fresh,
    String assetId, {
    GalleryVideoContinuation? continuation,
    bool startPlayback = false,
  }) {
    // A reload or access invalidation must not be replaced by an older route.
    if (!active() ||
        !identical(work, expected) ||
        fresh.instanceId != workRef.instanceId ||
        fresh.id != workRef.id ||
        !fresh.assets.any((asset) => '${asset['id']}' == assetId)) {
      return;
    }
    _videoPosition = (
      instanceId: fresh.instanceId,
      workId: fresh.id,
      assetId: assetId,
    );
    videoBackVisible.value = true;
    work = fresh;
    _requestedPart = startPlayback ? (assetId: assetId, preview: null) : null;
    _videoContinuation = continuation == null
        ? null
        : (assetId: assetId, playback: continuation);
    final oldScroll = _scroll, oldPages = _pages;
    _scroll = null;
    _pages = null;
    mediaRevision++;
    changed();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldScroll?.dispose();
      oldPages?.dispose();
    });
  }

  final previewImageKey = GlobalKey();
  bool mediaAtRest(int index) =>
      _pages?.hasClients == true &&
      !_pages!.position.isScrollingNotifier.value &&
      ((_pages!.page ?? -1) - index).abs() < .001;
  SourceWork? preview;
  SourceWork? _transitionPreview;

  SourceWork? get visiblePreview =>
      preview == null ||
          registry == null ||
          transition() != null && !transition()!.current ||
          routePreview()?.currentFor(registry!, workRef) != true
      ? null
      : preview;

  SourceWork? get transitionPreview =>
      _transitionPreview == null ||
          registry == null ||
          routePreview()?.currentFor(registry!, workRef) != true
      ? null
      : _transitionPreview;

  void previewImageResult(Object? result) {
    if (result is! SourceImageFailure) return;
    final cause = result.cause;
    if (cause is! PluginExecutionException ||
        ![
          'auth',
          'auth_changed',
          'permission',
          'forbidden',
          'disabled',
        ].contains(cause.code)) {
      return;
    }
    preview = null;
    transition()?.retire();
    _transitionPreview = null;
    _previewDiscarded = true;
    changed();
  }

  bool _previewDiscarded = false;
  SourceRegistry? registry;
  SourceDescription? description;
  SourceWork? work;
  Object? error;
  int _generation = 0;
  PluginCancellation? _detailRead;
  WorkPreviewTransfer? _transfer;

  void _clearEpisodeDirectory() {
    _episodeRead?.cancel();
    _episodeRead = null;
    _loadedEpisodeDirectory = null;
    episodeDirectoryError = null;
    episodeDirectoryLoading = false;
  }

  Future<void> loadEpisodeDirectory() async {
    final registry = this.registry;
    final work = this.work;
    if (registry == null ||
        work == null ||
        episodeDirectory != null ||
        !offersEpisodeDirectory ||
        registry.hidden(registry.gallery.present(work))) {
      return;
    }
    final operation = _directoryOperation;
    if (operation == null) return;
    final location = jsonMap(work.data['episodeDirectory']);
    final id = location['id'], sectionId = location['sectionId'];
    if (id is! String ||
        id.isEmpty ||
        id.length > 128 ||
        (sectionId != null &&
            (sectionId is! String ||
                sectionId.isEmpty ||
                sectionId.length > 128))) {
      return;
    }
    final cancellation = PluginCancellation();
    _episodeRead?.cancel();
    _episodeRead = cancellation;
    final instance = work.instanceId;
    final session = registry.browseSessionContext(instance);
    final generation = _generation;
    bool current() =>
        active() &&
        identical(_episodeRead, cancellation) &&
        generation == _generation &&
        this.work?.id == work.id &&
        session == registry.browseSessionContext(instance);
    episodeDirectoryError = null;
    episodeDirectoryLoading = true;
    changed();
    try {
      final result = await registry.call(instance, operation, {
        'id': id,
        if (sectionId != null) 'sectionId': sectionId,
      }, cancellation: cancellation);
      if (!current()) return;
      final directory = GalleryEpisodeDirectory(
        instance,
        session,
        jsonMaps(result['records']),
      );
      if (directory.canOpen(registry, work.ref)) {
        _loadedEpisodeDirectory = directory;
      }
    } catch (error) {
      if (current()) episodeDirectoryError = error;
    } finally {
      if (current()) {
        _episodeRead = null;
        episodeDirectoryLoading = false;
        changed();
      }
    }
  }

  void invalidate() {
    videoBackVisible.value = true;
    videoRatios.clear();
    _transfer?.dispose();
    _transfer = null;
    _retainedPage = null;
    _retainedOffset = null;
    _detailRead?.cancel();
    _clearEpisodeDirectory();
    playSelectedEpisode = false;
    _autoPlayOnEntry = false;
    _requestedPart = null;
    _videoContinuation = null;
    transition()?.retire();
    videoHandoff()?.reject();
    ++_generation;
    work = null;
    preview = null;
    _transitionPreview = null;
    _previewDiscarded = true;
    description = null;
    error =
        registry?.accountAccessFailure(workRef.instanceId) ??
        const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    changed();
  }

  Future<void> load({
    bool preserveImage = false,
    SourceRegistry? previewRegistry,
  }) async {
    _detailRead?.cancel();
    final detailRead = _detailRead = PluginCancellation();
    _clearEpisodeDirectory();
    _requestedPart = null;
    _videoContinuation = null;
    final generation = ++_generation;
    final previous =
        preserveImage &&
            work != null &&
            _usesImageDetailLayout(work!) &&
            registry != null &&
            routePreview()?.currentFor(registry!, workRef) == true &&
            transition()?.current != false
        ? work
        : null;
    work = null;
    preview = null;
    description = null;
    error = null;
    final visual = transition();
    final video = videoHandoff();
    if (previous != null) {
      preview = previous;
      _transitionPreview = previous;
    }
    if (!_previewDiscarded && visual?.current == true) {
      registry = visual!.registry;
      preview = visual.preview.resolve(registry!, workRef);
      _transitionPreview = preview;
    }
    if (!_previewDiscarded && video?.current == true) {
      registry = video!.registry;
      preview = routePreview()?.resolve(registry!, workRef);
      _transitionPreview = preview;
    }
    // A card without a captured image can still supply a poster. Validate the
    // snapshot in the warm registry before the first frame. The session and
    // live detail checks below still gate actions and playback.
    if (!_previewDiscarded &&
        visual == null &&
        video == null &&
        previewRegistry != null) {
      final snapshot = routePreview()?.resolve(previewRegistry, workRef);
      if (snapshot != null && !previewRegistry.hidden(snapshot)) {
        registry = previewRegistry;
        preview = snapshot;
        _transitionPreview = snapshot;
      }
    }
    changed();
    try {
      final registry = await registryProvider();
      final sessionVersion = await bindSession();
      if (!responseCurrent(sessionVersion) || generation != _generation) return;
      detailRead.check();
      this.registry?.gallery.presentation.removeListener(changed);
      this.registry = registry;
      // The visit written below updates history, not this detail's content.
      registry.gallery.presentation.addListener(changed);
      final transfer = routePreview()?.transfer;
      if (!_previewDiscarded &&
          transfer != null &&
          transfer.claim(registry, workRef)) {
        _transfer = transfer;
      }
      final route = routePreview();
      final isMangaCandidate =
          (preview?.type == 'manga') ||
          (route?.resolve(registry, workRef)?.type == 'manga');
      if (isMangaCandidate) {
        MangaPerformanceTrace.record(
          'manga_detail_open',
          sourceId: workRef.instanceId,
        );
      }
      // The captured frame already decoded this same restricted snapshot.
      // Recheck its binding after awaiting the session, even on a hit.
      final alreadyPresented =
          preview != null &&
          visual != null &&
          identical(visual.preview, route) &&
          visual.current &&
          route?.currentFor(registry, workRef) == true;
      if (!_previewDiscarded && !alreadyPresented) {
        preview = route?.resolve(registry, workRef);
        _transitionPreview = preview;
        changed();
      }
      final incognito = isGlobalIncognitoEnabled(registry.store.preferences);
      final cacheScope = registry.browseSessionContext(workRef.instanceId);
      // Keep preview geometry in sync with the current layout declaration while
      // the fresh work loads. Comment reads still require the accepted work.
      bool currentRead() =>
          active() &&
          responseCurrent(sessionVersion) &&
          generation == _generation;
      Future<MangaDetailCache?> resolveDetailCache() async {
        try {
          return await registry.mangaDetailCache;
        } catch (_) {
          return null;
        }
      }

      final detailCache = !incognito && isMangaCandidate
          ? await resolveDetailCache()
          : null;
      var usedDetailCache = false;
      if (detailCache != null && currentRead()) {
        try {
          final cachedWork = await detailCache.read(
            workRef.instanceId,
            cacheScope,
            workRef.id,
          );
          if (cachedWork != null &&
              currentRead() &&
              !registry.hidden(cachedWork)) {
            final cachedDesc = await registry.describe(
              registry.store.find(workRef.instanceId),
            );
            if (currentRead() && work == null) {
              usedDetailCache = true;
              description = cachedDesc;
              work = cachedWork;
              MangaPerformanceTrace.record(
                'manga_detail_cache_hit',
                sourceId: workRef.instanceId,
                cacheHit: true,
              );
              changed();
            }
          }
        } catch (_) {
          // Cache read failure must never block authoritative live fetch.
        }
      }
      final startupTrace = VideoPlaybackTrace('detail_load');
      void acceptWork(SourceWork result) {
        // The list still paints behind the translucent route. A stricter
        // detail rating must cover that source even if describe() fails.
        // Only patch presentation state for this live work, never loosen a
        // restriction or copy media, URLs or other private detail fields.
        if (result.instanceId == workRef.instanceId &&
            result.id == workRef.id &&
            isRestrictedPreviewWork(registry, result) &&
            route?.currentFor(registry, workRef) == true) {
          registry.gallery.patch(workRef, {'rating': result.rating});
        }
        visual?.acceptDetail(result);
        video?.acceptDetail(result);
      }

      Future<T> read<T>(String readyPhase, Future<T> Function() request) async {
        try {
          final result = await request();
          startupTrace.mark(readyPhase);
          // A network failure in the other read must not hide a later rating
          // restriction or permission failure from this one.
          if (currentRead()) {
            if (result is SourceWork) {
              acceptWork(result);
            } else if (result is SourceDescription && visiblePreview != null) {
              description = result;
              changed();
            }
          }
          return result;
        } catch (error) {
          if (currentRead() && accessFailure(error)) {
            if (detailCache != null) {
              unawaited(
                detailCache.delete(workRef.instanceId, cacheScope, workRef.id),
              );
            }
            work = null;
            preview = null;
            _transitionPreview = null;
            _previewDiscarded = true;
            visual?.retire();
            video?.reject();
            changed();
          }
          rethrow;
        }
      }

      Future<SourceDescription> readDescription() => read(
        'description_ready',
        () => registry.describe(registry.store.find(workRef.instanceId)),
      );
      final results = await registry.diagnostics.runInteraction(() async {
        final routeWork = preview;
        final routePart = routeWork?.initialPlaybackAssetId;
        final pending = _autoPlayOnEntry
            ? registry.getWorkWithPlaybackDescription(
                workRef,
                cancellation: detailRead,
                initialPlaybackAssetId:
                    routePart != null &&
                        currentRead() &&
                        video == null &&
                        !playSelectedEpisode &&
                        !registry.hidden(registry.gallery.present(routeWork!))
                    ? routePart
                    : null,
              )
            : null;
        final paired = pending == null
            ? null
            : await read('paired_read_ready', () => pending);
        if (paired != null) {
          if (currentRead()) acceptWork(paired.work);
          startupTrace.mark('work_ready');
          final detailDescription = paired.description;
          if (detailDescription != null) startupTrace.mark('description_ready');
          return <Object>[
            detailDescription ?? await readDescription(),
            paired.work,
          ];
        }
        return Future.wait<Object>([
          readDescription(),
          read('work_ready', () async {
            final transfer = _transfer;
            if (transfer == null) return registry.getWork(workRef);
            final borrowed = await transfer.takeDetail();
            detailRead.check();
            if (borrowed != null) return borrowed;
            return registry.getWork(workRef);
          }),
        ], eagerError: true);
      });
      if (!responseCurrent(sessionVersion) || generation != _generation) {
        return;
      }
      // Permission failures have already retired the visual in read(). Wait
      // for an ongoing gesture before applying a harmless geometry change.
      if (preview != null && _usesImageDetailLayout(preview!)) {
        bool inMotion(ScrollController? c) =>
            c != null && c.positions.any((p) => p.isScrollingNotifier.value);
        while (currentRead() && (inMotion(_pages) || inMotion(_scroll))) {
          await WidgetsBinding.instance.endOfFrame;
        }
        if (!currentRead()) return;
      }
      startupTrace.mark('both_ready');
      final resolvedDescription = results[0] as SourceDescription;
      final resolvedWork = results[1] as SourceWork;
      if (resolvedWork.type == 'manga') {
        MangaPerformanceTrace.record(
          'manga_detail_ready',
          sourceId: workRef.instanceId,
          cacheHit: usedDetailCache,
          count: jsonMaps(resolvedWork.extensions['chapters']).length,
        );
        if (!incognito) {
          final targetCache = detailCache ?? await resolveDetailCache();
          if (!currentRead()) return;
          if (targetCache != null) {
            if (registry.hidden(resolvedWork)) {
              unawaited(
                targetCache
                    .delete(workRef.instanceId, cacheScope, workRef.id)
                    .catchError((Object _) {}),
              );
            } else {
              unawaited(
                targetCache
                    .write(workRef.instanceId, cacheScope, resolvedWork)
                    .catchError((Object _) {}),
              );
            }
          }
        }
      }
      description = resolvedDescription;
      preview = null;
      _previewDiscarded = true;
      work = resolvedWork;
      if (_autoPlayOnEntry) {
        _autoPlayOnEntry = false;
        final canStart =
            !playSelectedEpisode ||
            episodeDirectory?.canOpen(registry, workRef) == true;
        playSelectedEpisode = false;
        // A feed loan carries the native playback state. A bounded card
        // preview needs a new foreground play request, even on a cold open.
        if (canStart &&
            (video == null || video.playsPreviewOnEntry) &&
            !registry.hidden(registry.gallery.present(resolvedWork))) {
          final playable = resolvedWork.assets
              .where(
                (asset) =>
                    galleryVideoAvailable(registry, asset) &&
                    !SourceMediaItem.fromJson(asset).loop,
              )
              .map((asset) => SourceMediaItem.fromJson(asset).id);
          final selected = initialAssetId() ?? video?.assetId;
          final target = playable.contains(selected)
              ? selected
              : playable.firstOrNull;
          if (target != null) {
            _requestedPart = (assetId: target, preview: video);
          }
        }
      }
      _alignDetail(resolvedWork);
      changed();
      unawaited(loadEpisodeDirectory());
      // Let the authorized image layout paint before history invalidates
      // library listeners. Never delay access errors or video handoff.
      if (visual?.entering == true && _usesImageDetailLayout(resolvedWork)) {
        await WidgetsBinding.instance.endOfFrame;
        if (!currentRead()) return;
      }
      try {
        await registry.gallery.record(
          resolvedWork.forLibrary(transitionPreview),
          current: currentRead,
        );
      } catch (error) {
        if (active()) {
          reportError(error);
        }
      }
    } catch (error) {
      if (active() && generation == _generation) {
        if (previous != null &&
            !accessFailure(error) &&
            _transitionPreview == previous &&
            transition()?.current != false &&
            routePreview()?.currentFor(registry!, workRef) == true) {
          preview = previous;
        } else if (!accessFailure(error) &&
            (visual?.current == true || video?.current == true)) {
          preview = routePreview()?.resolve(registry!, workRef);
          if (video?.current == true) {
            unawaited(video!.pauseForDetailFailure());
          }
        } else {
          preview = null;
          _transitionPreview = null;
          _previewDiscarded = true;
          visual?.retire();
          video?.reject();
        }
        this.error = error;
        changed();
      }
    }
  }

  void replaceWork(SourceWork value) {
    work = value;
    changed();
  }

  Future<void> refreshInPlace() async {
    final currentRegistry = registry;
    final currentWork = work;
    if (currentRegistry == null || currentWork == null || !active()) return;
    final currentGeneration = _generation;
    final session = currentRegistry.browseSessionContext(workRef.instanceId);
    try {
      final fresh = await currentRegistry.getWork(workRef);
      if (!active() ||
          _generation != currentGeneration ||
          !identical(registry, currentRegistry) ||
          work?.id != currentWork.id ||
          session != currentRegistry.browseSessionContext(workRef.instanceId)) {
        return;
      }
      work = fresh;
      changed();
    } catch (error) {
      if (active() &&
          _generation == currentGeneration &&
          identical(registry, currentRegistry) &&
          accessFailure(error)) {
        invalidate();
      }
    }
  }

  void dispose() {
    _transfer?.dispose();
    _detailRead?.cancel();
    _clearEpisodeDirectory();
    _scroll?.dispose();
    _pages?.dispose();
    videoHeaderScroll.dispose();
    videoHeaderPlaying.dispose();
    videoBackVisible.dispose();
    registry?.gallery.presentation.removeListener(changed);
  }
}
