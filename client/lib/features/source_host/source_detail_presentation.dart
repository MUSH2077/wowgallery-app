part of 'source_detail.dart';

enum _DetailLinkAction {
  share(Icons.share_outlined, 'hShareWork205'),
  copy(Icons.copy, 'hCopyLink209'),
  open(Icons.open_in_new, 'hOpenOriginalWebpage144');

  const _DetailLinkAction(this.icon, this.label);
  final IconData icon;
  final String label;
}

class _WorkDetailPresentation {
  _WorkDetailPresentation(
    this.context,
    this.ref,
    this._content,
    this._actions,
    this.sequence, {
    this.flow,
    this.returnToPlayer = false,
  });
  final VideoFlowChrome? flow;
  final bool returnToPlayer;
  final BuildContext context;
  final WidgetRef ref;
  final _WorkDetailContent _content;
  final _WorkDetailActions _actions;
  final GalleryWorkSequence? sequence;

  bool _stackedImageDetail(SourceWork work) =>
      _usesImageDetailLayout(work) &&
      MediaQuery.sizeOf(context).width < GalleryDetailLayout.wideBreakpoint;

  Widget build() {
    final registry = _content.registry;
    final work = _content.work == null
        ? null
        : registry!.gallery.present(_content.work!);
    final preview = _content.visiblePreview;
    final ref = _content.workRef;
    final description =
        _content.description ??
        (preview == null ? null : registry?.cachedDescription(ref.instanceId));
    if (flow != null && work == null) {
      final error = _content.error;
      final asset = preview?.assets.firstOrNull;
      return ColoredBox(
        key: const ValueKey('video-flow-loading'),
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (preview != null &&
                registry != null &&
                asset != null &&
                !registry.hidden(preview))
              GalleryRestrictedPreview(
                registry,
                preview,
                child: Center(
                  child:
                      _content.videoHandoff()?.placeholder(preview, asset) ??
                      GalleryVideoPoster(
                        registry,
                        preview,
                        asset,
                        key: flow!.coverKey,
                        loadingPlaceholder: _content.transition()?.placeholder(
                          preview,
                          asset,
                        ),
                        onPlay: () {},
                        showPlayControl: false,
                        cinema: true,
                      ),
                ),
              ),
            if (error == null)
              const VideoFlowProgress()
            else
              Theme(
                data: ThemeData.dark(),
                child: Center(
                  child: SourceFailure(error, retry: _content.load),
                ),
              ),
          ],
        ),
      );
    }
    if (flow != null &&
        work != null &&
        registry != null &&
        description != null &&
        !registry.hidden(work)) {
      final parts = galleryVideoParts(work);
      final index = parts.isEmpty
          ? _content._mediaIndex(work)
          : _content.selectedVideoPart(work, parts);
      final asset = work.assets.elementAtOrNull(index);
      if (asset != null &&
          galleryVideoAvailable(registry, asset) &&
          !SourceMediaItem.fromJson(asset).loop) {
        return _FlowWork(
          registry,
          description,
          work,
          asset,
          flow!,
          _content,
          sequence,
        );
      }
    }
    if ((work != null || preview != null) &&
        registry != null &&
        description != null &&
        SourceComments(description, ref.id).read != null) {
      return DefaultTabController(
        key: ValueKey((ref.instanceId, ref.id)),
        length: 2,
        child: Builder(
          builder: (context) {
            final tabs = DefaultTabController.of(context);
            return ListenableBuilder(
              listenable: tabs,
              builder: (context, _) => _scaffold(registry, work, tabs: tabs),
            );
          },
        ),
      );
    }
    return _scaffold(registry, work);
  }

  Widget _scaffold(
    SourceRegistry? registry,
    SourceWork? work, {
    TabController? tabs,
  }) {
    final visible = work ?? _content.visiblePreview;
    final imageDetail = visible != null && _usesImageDetailLayout(visible);
    return SourceScaffold(
      instanceId: _content.workRef.instanceId,
      description: _content.description,
      resolveDescription: false,
      destination:
          registry?.store
                  .selectSettings(
                    _content.workRef.instanceId,
                    configKeys: const {},
                    navigationKeys: const {'destination'},
                  )
                  ?.navigation['destination']
              as String?,
      title:
          work?.title ??
          _content.visiblePreview?.title ??
          ht('hWorkDetails692'),
      immersive: true,
      immersiveHeaderInFlow: tabs != null && !imageDetail,
      immersiveTrailing: registry == null || work == null
          ? null
          : _headerActions(registry, work),
      immersiveBottomLeft:
          (imageDetail || work?.type == 'video') &&
              tabs?.index != 1 &&
              registry != null &&
              work != null &&
              galleryLink(work.pageUrl ?? '') != null
          ? _linkDock(registry, work)
          : null,
      floatingActionButton: imageDetail || tabs?.index == 1
          ? null
          : _workControls(registry, work),
      body: _content.error != null && _content.visiblePreview == null
          ? SourceFailure(_content.error!, retry: _content.load)
          : work == null || registry == null
          ? _content.visiblePreview != null && registry != null
                ? _previewBody(registry, _content.visiblePreview!, tabs)
                : const GalleryProgress()
          : WorkSelectionHost(
              registry: registry,
              scopeKey: 'detail|${work.instanceId}|${work.id}',
              child: _loadedBody(registry, work, tabs),
            ),
    );
  }

  Widget? _headerActions(SourceRegistry registry, SourceWork work) {
    final selection = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? WallpaperLocalMedia.deviceSelection(registry, work).toList()
        : const <WallpaperLocalMedia>[];
    final actions = [
      if (selection.isNotEmpty)
        WowGlassSurface(
          borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
          child: IconButton(
            tooltip: ht('hWallpaperQueue'),
            onPressed: () {
              final media = selection.first;
              final origin = _content.wallpaperFrames[media.ref.id]?.call();
              final accepted = _content.work;
              origin?.isVisible = () =>
                  context.mounted && identical(_content.work, accepted);
              WallpaperQueueScreen.open(context, selection, origin: origin);
            },
            icon: const Icon(Icons.video_library_outlined),
          ),
        ),
    ];
    return actions.isEmpty
        ? null
        : Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: actions);
  }

  Widget? _workControls(
    SourceRegistry? registry,
    SourceWork? work, {
    bool inline = false,
  }) {
    if (registry == null || work == null) return null;
    final description = _content.description!;
    if (description.interactions.any(
      (action) =>
          action.scope == 'work' &&
          action.placement == 'floating' &&
          action.appliesTo(work.data),
    )) {
      return GalleryFloatingInteractions(registry, work, description);
    }
    if (!description.capabilities.supports('favorite') ||
        galleryTargetInteractions(description, 'favorite').isNotEmpty) {
      return null;
    }
    final source = registry.store.metadata(work.instanceId)?.name ?? '';
    final favorite = ht(work.isFavorite ? 'rExtraFavorited27' : 'hFavorite449');
    final hasSettings = galleryLongPressAction(description, 'favorite') != null;
    final tooltip =
        '$source $favorite${hasSettings ? ht('rExtraHoldForSettings2') : ''}';
    final scheme = Theme.of(context).colorScheme;
    final icon = WowActivationBurst(
      active: work.isFavorite,
      color: scheme.primary,
      particles: true,
      child: Icon(work.isFavorite ? Icons.favorite : Icons.favorite_border),
    );
    final onPressed = _actions.busy
        ? null
        : () => _actions.run(_actions.favorite);
    return GestureDetector(
      onLongPress: _actions.busy || !hasSettings ? null : _actions.editFavorite,
      child: TooltipTheme(
        data: const TooltipThemeData(triggerMode: TooltipTriggerMode.manual),
        child: WowPressScale(
          enabled: onPressed != null,
          child: inline
              ? Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 2),
                  child: IconButton(
                    tooltip: tooltip,
                    onPressed: onPressed,
                    style: IconButton.styleFrom(
                      backgroundColor: work.isFavorite
                          ? scheme.primary
                          : scheme.primaryContainer,
                      foregroundColor: work.isFavorite
                          ? scheme.onPrimary
                          : scheme.onPrimaryContainer,
                      side: work.isFavorite
                          ? BorderSide.none
                          : BorderSide(
                              color: scheme.primary.withValues(alpha: 0.28),
                              width: 1,
                            ),
                      minimumSize: const Size(48, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: icon,
                  ),
                )
              : FloatingActionButton(
                  tooltip: tooltip,
                  onPressed: onPressed,
                  child: icon,
                ),
        ),
      ),
    );
  }

  Widget _linkDock(SourceRegistry registry, SourceWork work) => RepaintBoundary(
    key: const ValueKey('detail-link-dock'),
    child: WowGlassSurface(
      borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: _linkButtons(
            registry,
            work,
            IconButton.styleFrom(
              minimumSize: const Size.square(56),
              iconSize: 26,
              foregroundColor: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _linkButtons(
    SourceRegistry registry,
    SourceWork work,
    ButtonStyle style,
  ) => [
    for (final action in _DetailLinkAction.values)
      if (action == _DetailLinkAction.copy)
        WowCopyActionButton(
          tooltip: ht(action.label),
          icon: Icons.copy_rounded,
          iconSize: null,
          style: style,
          onPressed: () => _runLinkAction(registry, work, action),
        )
      else
        WowPressScale(
          child: IconButton(
            tooltip: ht(action.label),
            style: style,
            icon: Icon(action.icon),
            onPressed: () => _runLinkAction(registry, work, action),
          ),
        ),
  ];

  void _runLinkAction(
    SourceRegistry registry,
    SourceWork work,
    _DetailLinkAction action,
  ) {
    final current = _content.work;
    final url = work.pageUrl;
    if (url == null ||
        current == null ||
        current.instanceId != work.instanceId ||
        current.id != work.id ||
        current.pageUrl != url) {
      return;
    }
    switch (action) {
      case _DetailLinkAction.share:
        final parts = galleryVideoParts(work);
        final selected = parts.isEmpty
            ? null
            : _content.selectedVideoPart(work, parts);
        final mediaPage = selected == null
            ? null
            : galleryLink('${work.assets[selected]['pageUrl'] ?? ''}');
        final shared = mediaPage == null
            ? work
            : SourceWork.fromJson(work.instanceId, {
                ...work.data,
                'pageUrl': mediaPage.toString(),
              });
        SharePlus.instance.share(
          ShareParams(text: registry.gallery.shareText(shared)),
        );
      case _DetailLinkAction.copy:
        Clipboard.setData(ClipboardData(text: url));
      case _DetailLinkAction.open:
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    }
  }

  TabBar _detailTabs(TabController tabs) => TabBar(
    controller: tabs,
    tabs: [
      Tab(text: ht('hWork686')),
      Tab(text: hostLabel('评论')),
    ],
  );

  Widget _swipeableDetailTabs(TabController tabs) {
    var displacement = 0.0;
    final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => displacement = 0,
      onHorizontalDragUpdate: (details) => displacement += details.delta.dx,
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        final travel = displacement.abs() >= 32 ? displacement : velocity;
        if (displacement.abs() < 32 && velocity.abs() < 240) return;
        tabs.animateTo(travel * direction < 0 ? 1 : 0);
      },
      child: _detailTabs(tabs),
    );
  }

  Widget _previewBody(
    SourceRegistry registry,
    SourceWork preview,
    TabController? tabs,
  ) {
    final index = _content._mediaIndex(preview);
    final asset = preview.assets.elementAtOrNull(index);
    final video =
        preview.type == 'video' &&
        asset != null &&
        SourceMediaItem.fromJson(asset).kind == SourceMediaKind.video;
    final description =
        _content.description ?? registry.cachedDescription(preview.instanceId);
    final header =
        video &&
            description?.playback.videoDetailPresentation == true &&
            !registry.hidden(preview) &&
            _portraitVideoHeader
        ? _videoHeader(
            registry,
            preview,
            asset,
            '${asset['id']}',
            readonly: true,
          )
        : null;
    final media = GalleryRestrictedPreview(
      registry,
      preview,
      child: video
          ? _asset(registry, preview, index, readonly: true)
          : _content.transition() != null ||
                _content.videoHandoff()?.current == true ||
                _usesImageDetailLayout(preview)
          ? _media(registry, preview, readonly: true)
          : preview.assets.isEmpty
          ? const SizedBox.shrink()
          : SourceArtwork(
              registry,
              preview,
              quality: 'thumbnail',
              imageKey: _content.previewImageKey,
              onImageResult: _content.previewImageResult,
              showBadges: false,
            ),
    );
    final information = [
      ..._readonlyInfo(preview),
      if (_content.error != null)
        SourceFailure(_content.error!, retry: _content.load),
    ];
    final sharedMedia =
        (tabs != null || header != null) && preview.assets.isNotEmpty;
    final page = sharedMedia
        ? _informationPane(
            preview,
            information,
            nested: header != null || _stackedImageDetail(preview),
          )
        : _detailLayout(preview, media, information);
    final panel = tabs == null
        ? page
        : GalleryDetailPanel(
            header: IgnorePointer(
              child: ExcludeFocus(child: _detailTabs(tabs)),
            ),
            body: page,
          );
    return KeyedSubtree(
      key: const ValueKey('detail-readonly-preview'),
      child: sharedMedia
          ? _detailLayout(
              preview,
              media,
              const [],
              panel: panel,
              videoHeader: header,
            )
          : panel,
    );
  }

  Widget _loadedBody(
    SourceRegistry registry,
    SourceWork work,
    TabController? tabs,
  ) {
    final description = _content.description!;
    final parts = galleryVideoParts(work);
    final assetIndex = parts.isEmpty
        ? _content._mediaIndex(work)
        : _content.selectedVideoPart(work, parts);
    final asset = work.assets.elementAtOrNull(assetIndex);
    final videoDetail =
        description.playback.videoDetailPresentation &&
        work.type == 'video' &&
        !registry.hidden(work) &&
        asset != null &&
        galleryVideoAvailable(registry, asset);
    final pinned = videoDetail && _portraitVideoHeader;
    final pinnedAssetId = pinned ? SourceMediaItem.fromJson(asset).id : null;
    _content._pinnedAsset = pinnedAssetId;
    final videoHeader = pinnedAssetId == null
        ? null
        : _videoHeader(registry, work, asset!, pinnedAssetId);
    final sharedMedia =
        tabs != null &&
        (work.assets.isNotEmpty || jsonMap(work.data['animation']).isNotEmpty);
    final media = GalleryRestrictedPreview(
      registry,
      work,
      child: GalleryRegion(
        registry,
        description,
        work.ref,
        name: 'work.media',
        entity: work.data,
        defaults: {
          'media': videoDetail
              ? _asset(
                  registry,
                  work,
                  assetIndex,
                  videoDetail: true,
                  pinnedDetail: pinned,
                )
              : _mediaWithEpisodes(
                  registry,
                  work,
                  deferLoopThumbnails: sharedMedia && work.assets.length > 1,
                ),
        },
      ),
    );
    if (!videoDetail &&
        tabs == null &&
        description.presentation.workDetailPreset == 'photo_inspector') {
      return PhotoInspectorDetailView(
        work: work,
        media: media,
        information: _info(registry, work),
      );
    }
    final information = _info(
      registry,
      work,
      unavailableComments:
          tabs == null && workMatchesCommentsAction(description, work.ref)
          ? bodyCommentsAction(description)
          : null,
    );
    final choices = videoDetail
        ? [
            if (parts.isNotEmpty) _partPicker(work, parts, assetIndex),
            ..._episodeControls(registry, work),
          ]
        : const <Widget>[];
    if (tabs == null) {
      return !videoDetail
          ? _detailLayout(work, media, information)
          : _detailLayout(
              work,
              media,
              const [],
              panel: _informationPane(work, [
                ...choices,
                ...information,
              ], nested: true),
              videoHeader: videoHeader,
            );
    }

    final page = sharedMedia
        ? _informationPane(
            work,
            information,
            nested: pinned || _stackedImageDetail(work),
          )
        : _detailLayout(work, media, information);
    final readOnlyComments =
        bodyCommentsAction(description)?['readOnly'] == true;
    SourceMediaItem? commentAsset;
    if (description.playback.commentTimeLinks) {
      final index = assetIndex;
      final assets = work.assets;
      if (index >= 0 && index < assets.length) {
        final media = SourceMediaItem.fromJson(assets[index]);
        if (media.kind == SourceMediaKind.video) commentAsset = media;
      }
    }
    final commentAssetId = commentAsset?.id;
    final commentDuration = commentAsset?.durationMs;
    final controls = pinned ? _content.danmakuControls : null;
    final strip = _swipeableDetailTabs(tabs);
    final header = controls?.beside(strip) ?? strip;
    final pages = GalleryDetailPanel(
      header: choices.isEmpty ? header : Column(children: [...choices, header]),
      body: TabBarView(
        controller: tabs,
        children: [
          _RetainedWorkDetailPane(child: page),
          _RetainedWorkDetailPane(
            active: tabs.index == 1,
            child: ExcludeFocus(
              excluding: tabs.index != 1,
              child: GalleryComments(
                registry,
                work.ref,
                embedded: true,
                shareScroll: pinned || _stackedImageDetail(work),
                readOnly: readOnlyComments,
                creatorId: '${work.creator['id'] ?? ''}',
                videoDuration:
                    commentDuration != null &&
                        commentDuration.isFinite &&
                        commentDuration > 0
                    ? Duration(milliseconds: commentDuration.toInt())
                    : null,
                onVideoTimestamp: commentAssetId == null
                    ? null
                    : (position) {
                        if (pinned) {
                          unawaited(_content.expandPinnedVideo(animate: false));
                        }
                        GalleryInlineVideo.seekComment(
                          registry,
                          work.ref,
                          commentAssetId,
                          position,
                        );
                      },
                key: ValueKey((
                  work.ref.instanceId,
                  work.ref.id,
                  readOnlyComments,
                )),
              ),
            ),
          ),
        ],
      ),
    );
    return DetailDanmakuScope(
      controller: controls,
      child: GalleryCommentTabScope(
        work: work.ref,
        showComments: () => tabs.animateTo(1),
        child: sharedMedia
            ? _detailLayout(
                work,
                media,
                const [],
                panel: pages,
                videoHeader: videoHeader,
              )
            : pages,
      ),
    );
  }

  Widget _detailLayout(
    SourceWork work,
    Widget media,
    List<Widget> information, {
    Widget? panel,
    GalleryVideoDetailHeader? videoHeader,
  }) => LayoutBuilder(
    builder: (context, size) => GalleryDetailLayout(
      work: work,
      key: _usesImageDetailLayout(work) ? _content.imageLayoutKey : null,
      media: media,
      mediaScrollController: videoHeader == null
          ? _mediaScroll(work, size.maxWidth)
          : _content.videoHeaderScroll,
      videoHeader: videoHeader,
      edgeToEdgeMedia: _stackedImageDetail(work),
      information: information,
      panel: panel,
    ),
  );

  Widget _informationPane(
    SourceWork work,
    List<Widget> information, {
    required bool nested,
  }) => ListView(
    primary: nested ? true : null,
    key: PageStorageKey(('detail-information', work.instanceId, work.id)),
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
    children: information,
  );

  bool get _portraitVideoHeader =>
      MediaQuery.sizeOf(context).width < GalleryDetailLayout.wideBreakpoint &&
      MediaQuery.orientationOf(context) == Orientation.portrait;

  GalleryVideoDetailHeader _videoHeader(
    SourceRegistry registry,
    SourceWork work,
    Map<String, dynamic> asset,
    String assetId, {
    bool readonly = false,
  }) {
    return (
      title: work.title,
      aspectRatio: _content.videoRatio(asset),
      playback: _content.videoHeaderPlaying,
      isPlaying: () => !readonly && _content.pinnedVideoPlaying,
      thumbnail: GalleryVideoPoster(
        registry,
        work,
        asset,
        onPlay: () {},
        showPlayControl: false,
      ),
      expand: () => unawaited(_content.expandPinnedVideo()),
      play: readonly
          ? null
          : () async {
              await _content.expandPinnedVideo();
              if (context.mounted && _content._pinnedAsset == assetId) {
                GalleryInlineVideo.playDetail(registry, work.ref, assetId);
              }
            },
    );
  }

  ScrollController? _mediaScroll(SourceWork work, double width) =>
      _content.mediaScroll(
        work,
        _stackedImageDetail(work)
            ? width
            : width >= GalleryDetailLayout.wideBreakpoint
            ? width * .6
            : width - 24,
      );

  Widget _mediaWithEpisodes(
    SourceRegistry registry,
    SourceWork work, {
    required bool deferLoopThumbnails,
  }) {
    final media = _media(
      registry,
      work,
      deferLoopThumbnails: deferLoopThumbnails,
    );
    final controls = _episodeControls(registry, work);
    return controls.isEmpty ? media : Column(children: [media, ...controls]);
  }

  List<Widget> _episodeControls(SourceRegistry registry, SourceWork work) {
    final directory = _content.episodeDirectory;
    if (directory == null && !_content.offersEpisodeDirectory) return const [];
    final episodes = directory?.visibleFor(registry, work.ref) ?? [];
    return [
      if (_content.episodeDirectoryLoading) const LinearProgressIndicator(),
      if (_content.episodeDirectoryError case final error?)
        SourceFailure(error, retry: _content.loadEpisodeDirectory),
      if (directory != null && episodes.length >= 2)
        GalleryEpisodePicker(
          directory: directory,
          registry: registry,
          episodes: episodes,
          current: work.ref,
          onSelect: (episode) {
            if (ModalRoute.of(context)?.isCurrent == true &&
                directory.canOpen(registry, episode)) {
              context.replace(
                workPath(episode),
                extra: GalleryDetailRouteData(
                  episodeDirectory: directory,
                  playSelectedEpisode: true,
                ),
              );
            }
          },
        ),
    ];
  }

  Widget _partPicker(SourceWork work, List<int> parts, int selected) =>
      VideoPartsPicker(
        work: work,
        parts: parts,
        selected: selected,
        offlineAssetIds:
            _content.registry?.loadedDatabase?.readOfflineAssetIds(work.ref) ??
            const <String>{},
        onSelect: (id) {
          final accepted = _content.work;
          if (accepted == null) return;
          unawaited(_content.expandPinnedVideo());
          _content.videoPartSelected(accepted, id, startPlayback: true);
        },
      );

  Widget _media(
    SourceRegistry registry,
    SourceWork work, {
    bool readonly = false,
    bool deferLoopThumbnails = false,
  }) {
    final child = _mediaBody(
      registry,
      work,
      readonly: readonly,
      deferLoopThumbnails: deferLoopThumbnails,
    );
    // Preview and accepted regions have different wrappers. Graft the live
    // pager into the new region rather than opening the initial page again.
    return _usesImageDetailLayout(work)
        ? KeyedSubtree(key: _content.imageMediaKey, child: child)
        : child;
  }

  Widget _mediaBody(
    SourceRegistry registry,
    SourceWork work, {
    required bool readonly,
    required bool deferLoopThumbnails,
  }) {
    if (!readonly && jsonMap(work.data['animation']).isNotEmpty) {
      final first = work.assets.firstOrNull;
      if (first != null &&
          !SourceMediaPolicy(_content.description).forItem(
            SourceMediaItem.fromJson(first),
            SourceMediaUse.preview,
            frames: true,
          )) {
        return GalleryUnsupportedMedia(registry, work, first);
      }
      final w = (first?['width'] as num?)?.toDouble() ?? 0;
      final h = (first?['height'] as num?)?.toDouble() ?? 0;
      final ratio = w > 0 && h > 0 ? (w / h).clamp(0.35, 3.0) : 1.0;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () =>
            openGalleryViewer(context, registry, work, 0, sequence: sequence),
        onLongPress: () => showGallerySaveMenu(context, ref, registry, work, 0),
        child: AspectRatio(
          aspectRatio: ratio,
          child: SourceAnimation(registry, work),
        ),
      );
    }
    if (_content.videoHandoff() case final handoff?
        when readonly && handoff.current) {
      final index = work.assets.indexWhere(
        (asset) => '${asset['id']}' == handoff.assetId,
      );
      if (index >= 0) return _asset(registry, work, index, readonly: true);
    }
    final parts = galleryVideoParts(work);
    if (parts.isNotEmpty) {
      final selected = _content.selectedVideoPart(work, parts);
      return Column(
        children: [
          _asset(registry, work, selected, readonly: readonly),
          if (!readonly) _partPicker(work, parts, selected),
          for (var index = 0; index < work.assets.length; index++)
            if (!parts.contains(index))
              _asset(
                registry,
                work,
                index,
                readonly: readonly,
                deferLoopThumbnail: deferLoopThumbnails,
              ),
        ],
      );
    }
    if (_usesImageDetailLayout(work) && _content.horizontalMedia(work)) {
      final assets = work.assets;
      if (assets.length == 1) {
        return _asset(registry, work, 0, readonly: readonly);
      }
      final visual = _content.transition();
      return _DetailImagePager(
        key: ValueKey((work.instanceId, work.id, _content.mediaRevision)),
        controller: _content.mediaPages(work)!,
        assets: assets,
        inheritedRatio: visual == null
            ? null
            : (index) {
                final asset = assets[index];
                return visual.isAsset(work, asset)
                    ? visual.aspectRatio(asset)
                    : null;
              },
        buildImage: (index, onSize) => _asset(
          registry,
          work,
          index,
          readonly: readonly,
          onNaturalSize: onSize,
        ),
      );
    }
    if (_content.horizontalMedia(work)) {
      return Column(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * .6,
            child: PageView.builder(
              key: ValueKey(_content.mediaRevision),
              controller: _content.mediaPages(work),
              itemCount: work.assets.length,
              itemBuilder: (context, index) => Column(
                children: [
                  Expanded(
                    child: _asset(registry, work, index, readonly: readonly),
                  ),
                  Text(
                    '${HostStrings.number(index + 1)}/${HostStrings.number(work.assets.length)}',
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    // SourceWork.assets copies all maps. Take one snapshot per column, not
    // another full copy per child. Keep the handoff target ready before paint.
    final assets = work.assets;
    final longStack = assets.length > 4 && _usesImageDetailLayout(work);
    final target = longStack ? _content._mediaIndex(work) : 0;
    Widget page(int index) => _asset(
      registry,
      work,
      index,
      columnAsset: assets[index],
      readonly: readonly,
      deferLoopThumbnail: deferLoopThumbnails,
    );
    return Column(
      children: [
        for (var i = 0; i < assets.length; i++)
          if (!longStack || (i - target).abs() <= 1)
            page(i)
          else
            _DeferredDetailImage(
              key: ValueKey((work.instanceId, work.id, assets[i]['id'], i)),
              asset: assets[i],
              buildImage: () => page(i),
            ),
      ],
    );
  }

  Widget _asset(
    SourceRegistry registry,
    SourceWork work,
    int index, {
    Map<String, dynamic>? columnAsset,
    bool readonly = false,
    bool deferLoopThumbnail = false,
    bool videoDetail = false,
    bool pinnedDetail = false,
    ValueChanged<Size>? onNaturalSize,
  }) {
    final asset = columnAsset ?? work.assets[index];
    final media = SourceMediaItem.fromJson(asset);
    if (!SourceMediaPolicy(
      _content.description,
    ).forItem(media, SourceMediaUse.preview)) {
      return GalleryUnsupportedMedia(registry, work, asset);
    }
    final visual = _content.transition();
    final held = visual?.placeholder(work, asset);
    if (_content.videoHandoff() case final video? when readonly) {
      final held = video.placeholder(work, asset);
      if (held != null) return _videoFrame(work, asset, held);
    }
    if (readonly && media.kind == SourceMediaKind.video) {
      // A list card can carry only a poster. Wait for fresh playback metadata
      // before deciding whether this video is supported.
      return _videoFrame(
        work,
        asset,
        GalleryVideoPoster(
          registry,
          work,
          asset,
          onPlay: () {},
          showPlayControl: false,
          showThumbnail: held == null,
          loadingPlaceholder: held,
          onImageResult: _content.previewImageResult,
        ),
      );
    }
    if (!readonly && galleryVideoAvailable(registry, asset)) {
      final accepted = _content.work;
      return _wallpaperFrame(
        registry,
        work,
        asset,
        _videoFrame(
          work,
          asset,
          GalleryInlineVideo(
            registry,
            work,
            asset,
            loadedDetail: accepted,
            posterPlaceholder: held,
            onPosterImageResult: visual == null || held == null
                ? null
                : (result) {
                    if (result != null && _content.accessFailure(result)) {
                      visual.retire();
                    } else {
                      visual.imageResult(result);
                    }
                  },
            compact: true,
            onAspectRatio: !videoDetail || readonly
                ? null
                : (ratio) {
                    if (_content.active() &&
                        identical(accepted, _content.work) &&
                        _content.videoRatios[media.id] != ratio) {
                      _content.videoRatios[media.id] = ratio;
                      _content.changed();
                    }
                  },
            onOpenFeed: !videoDetail || readonly || media.loop
                ? null
                : () {
                    if (returnToPlayer && Navigator.canPop(context)) {
                      Navigator.of(context).maybePop();
                      return;
                    }
                    final loan = GalleryInlineVideo.capture(
                      registry,
                      work,
                      media.id,
                    );
                    context.push(
                      workPath(work.ref),
                      extra: GalleryDetailRouteData(
                        openFeed: true,
                        fromDetail: true,
                        initialAssetId: media.id,
                        videoHandoff: loan,
                        portraitOnly: _content.videoRatio(asset) < 1,
                        sequence: sequence,
                      ),
                    );
                  },
            videoDetail: videoDetail,
            pinnedDetail: pinnedDetail,
            onPlayingChanged: videoDetail
                ? (playing) =>
                      _content.reportPinnedVideo('${asset['id']}', playing)
                : null,
            commentSeekEnabled:
                _content.description?.playback.commentTimeLinks == true,
            detailSaveTargets:
                sourceVideoSavingOffered(_content.description) &&
                    !registry.hidden(work)
                ? sourceVideoSaveParts(work).toList()
                : const [],
            deferThumbnailUntilVisible:
                deferLoopThumbnail && SourceMediaItem.fromJson(asset).loop,
            key: ValueKey((
              'detail-video',
              work.instanceId,
              work.id,
              asset['id'],
            )),
            active: _content.videoPartActive(work, index),
            onSelected: accepted == null
                ? null
                : () => _content.videoPartSelected(accepted, '${asset['id']}'),
            claimStart: accepted == null
                ? null
                : () => _content.claimPartPlayback(accepted, '${asset['id']}'),
            continuation: _content.videoContinuationFor(work, '${asset['id']}'),
            onCompleted: accepted == null
                ? null
                : (playback) => _content.videoCompleted(
                    accepted,
                    '${asset['id']}',
                    playback,
                  ),
            episodeDirectory: accepted == null
                ? null
                : _content.episodeDirectory,
            onFullscreenEpisodeReturned: (fresh, id) {
              final directory = _content.episodeDirectory;
              if (!context.mounted ||
                  ModalRoute.of(context)?.isCurrent != true ||
                  !identical(_content.work, accepted) ||
                  directory == null ||
                  !directory.canOpen(registry, fresh.ref) ||
                  registry.hidden(registry.gallery.present(fresh))) {
                return;
              }
              context.replace(
                workPath(fresh.ref),
                extra: GalleryDetailRouteData(
                  episodeDirectory: directory,
                  initialAssetId: id,
                  playSelectedEpisode: true,
                ),
              );
            },
            onFullscreenPartReturned: accepted == null
                ? null
                : (fresh, id) =>
                      _content.videoFullscreenReturned(accepted, fresh, id),
          ),
        ),
      );
    }
    if (!media.imageSupported) {
      return GalleryUnsupportedMedia(registry, work, asset);
    }
    final selected = visual?.isAsset(work, asset) == true;
    final image = readonly && selected && held != null
        ? AspectRatio(aspectRatio: visual!.aspectRatio(asset), child: held)
        : GalleryViewerLink(
            registry: registry,
            work: work,
            index: index,
            sequence: sequence,
            builder: (media, open) => InkWell(
              enableFeedback: false,
              onLongPress: readonly
                  ? null
                  : () => showGallerySaveMenu(
                      context,
                      ref,
                      registry,
                      work,
                      index,
                    ),
              onTap: readonly ? null : open,
              child: media,
            ),
            media: SourceImage(
              // The first preview image moves into the HD loading placeholder
              // so its decoded frame and media lease survive confirmation.
              key: selected
                  ? ValueKey((asset['id'], _content.imageRevision))
                  : readonly && index == 0 && visual == null
                  ? _content.previewImageKey
                  : null,
              naturalSize: true,
              onNaturalSize: onNaturalSize,
              fallbackAspectRatio: selected ? visual?.aspectRatio(asset) : null,
              registry: registry,
              ref: AssetRef(
                work.ref,
                '${asset['id']}',
                quality: readonly
                    ? 'thumbnail'
                    : '${registry.gallery.display(work.instanceId)[work.type == 'manga' ? 'mangaQuality' : 'detailQuality']}',
              ),
              asset: asset,
              acceptedWork: readonly ? null : _content.work,
              loadingPlaceholder: readonly
                  ? null
                  : visual?.placeholder(work, asset) ??
                        _previewPlaceholder(registry, work, asset, index),
              onImageResult: (result) {
                _content.previewImageResult(result);
                if (selected) visual?.imageResult(result);
              },
              failureBuilder: !selected
                  ? null
                  : (error) {
                      if (_content.accessFailure(error)) {
                        visual?.retire(notify: false);
                      }
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          if (visual?.placeholder(work, asset)
                              case final placeholder?)
                            placeholder,
                          Center(
                            child: IconButton(
                              key: const Key('detail-held-retry'),
                              tooltip: ht('hRetryImage663'),
                              icon: const Icon(Icons.broken_image_outlined),
                              onPressed: _content.retryImage,
                            ),
                          ),
                        ],
                      );
                    },
            ),
          );
    if (!selected) return _wallpaperFrame(registry, work, asset, image);
    final animation = ModalRoute.of(context)?.animation;
    final frame = GalleryPreviewFrame(
      target: visual!.target,
      child: GalleryPreviewAnchor(
        key: ValueKey((work.instanceId, work.id, asset['id'])),
        media: animation == null
            ? image
            : AnimatedBuilder(
                animation: animation,
                child: image,
                builder: (_, child) =>
                    Opacity(opacity: visual.entering ? 0 : 1, child: child),
              ),
        builder: (media, capture) {
          visual.captureDetail = () {
            if (work.assets.length > 1 &&
                _content.horizontalMedia(work) &&
                !_content.mediaAtRest(index)) {
              return null;
            }
            return capture();
          };
          return media;
        },
      ),
    );
    return _wallpaperFrame(registry, work, asset, frame);
  }

  Widget _wallpaperFrame(
    SourceRegistry registry,
    SourceWork work,
    Map<String, dynamic> asset,
    Widget media,
  ) {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        !WallpaperLocalMedia(
          registry,
          work,
          asset,
          video: SourceMediaItem.fromJson(asset).kind == SourceMediaKind.video,
        ).hasDeviceIdentity) {
      return media;
    }
    return GalleryPreviewAnchor(
      key: ValueKey(('wallpaper-frame', work.ref, asset['id'])),
      media: media,
      builder: (media, capture) {
        _content.wallpaperFrames['${asset['id']}'] = capture;
        return media;
      },
    );
  }

  Widget _videoFrame(
    SourceWork work,
    Map<String, dynamic> asset,
    Widget video,
  ) {
    final visual = _content.transition();
    if (visual == null || !visual.videoPoster || !visual.isAsset(work, asset)) {
      return _fitVideoInMediaViewport(video);
    }
    visual.captureVideoDetail = (poster) => context.mounted
        ? visual.target.capturePoster(poster, MediaQuery.sizeOf(context))
        : null;
    final animation = ModalRoute.of(context)?.animation;
    return _fitVideoInMediaViewport(
      GalleryPreviewFrame(
        target: visual.target,
        child: animation == null
            ? video
            : AnimatedBuilder(
                animation: Listenable.merge([animation, visual]),
                child: video,
                builder: (_, child) => Opacity(
                  opacity: visual.entering || visual.returningVideo ? 0 : 1,
                  child: child,
                ),
              ),
      ),
    );
  }

  Widget? _previewPlaceholder(
    SourceRegistry registry,
    SourceWork work,
    Map<String, dynamic> asset,
    int index,
  ) {
    final thumbnail = _content._transfer?.thumbnail('${asset['id']}');
    if (thumbnail != null && !isRestrictedPreviewWork(registry, work)) {
      return GalleryRestrictedPreview(
        registry,
        work,
        child: Image(
          image: thumbnail,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      );
    }
    if (_content.transition() != null) return null;
    final preview = _content.transitionPreview;
    if (preview == null ||
        preview.id != work.id ||
        preview.instanceId != work.instanceId) {
      return null;
    }
    final previous = preview.assets
        .where((a) => a['id'] == asset['id'])
        .firstOrNull;
    if (previous == null ||
        !SourceMediaItem.fromJson(previous).imageSupported) {
      return null;
    }
    return GalleryRestrictedPreview(
      registry,
      preview,
      child: SourceImage(
        key: index == 0 && preview.assets.first['id'] == asset['id']
            ? _content.previewImageKey
            : null,
        registry: registry,
        ref: AssetRef(work.ref, '${asset['id']}', quality: 'thumbnail'),
        asset: previous,
        naturalSize: _usesImageDetailLayout(preview),
        onImageResult: _content.previewImageResult,
      ),
    );
  }

  List<Widget> _readonlyInfo(SourceWork work) {
    final tags = Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final tag in work.tags)
            GalleryDetailTag(
              tag,
              category: sourceTagCategory(
                _content.registry,
                work.instanceId,
                work.tagDetails.where((v) => v['name'] == tag).firstOrNull,
              ),
              translation:
                  work.tagDetails
                          .where((v) => v['name'] == tag)
                          .firstOrNull?['translatedName']
                      as String?,
              onTap: null,
              onLongPress: null,
            ),
        ],
      ),
    );
    return [
      if (!work.titleIsDescription && work.title.trim().isNotEmpty)
        Text(work.title, style: Theme.of(context).textTheme.titleLarge),
      GalleryWorkInformation(work),
      if (_hasCreatorLabel(work)) _creator(null, work),
      if (work.descriptionHtml ?? work.description case final String body)
        GalleryWorkBody(
          body,
          interactive: false,
          linkColor: work.descriptionHtml == null ? null : Colors.blue,
        ),
      tags,
    ];
  }

  bool _hasCreatorLabel(SourceWork work) =>
      galleryCreatorDisplayName(work.creator).isNotEmpty;

  Widget _creator(SourceRegistry? registry, SourceWork work) {
    final creatorId =
        '${work.creator['lookupKey'] ?? work.creator['id'] ?? ''}';
    final VoidCallback? openCreator = registry == null || creatorId.isEmpty
        ? null
        : () => GalleryInlineVideo.visitCreator(
            registry,
            work.ref,
            () => context.push<void>(creatorPath(work.instanceId, creatorId)),
          );
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: SizedBox.square(
        dimension: 48,
        child: InkWell(
          onTap: openCreator,
          child: registry == null || work.creator['avatarUrl'] == null
              ? const Icon(Icons.person_outline)
              : ClipOval(
                  child: SourceImage(
                    registry: registry,
                    ref: AssetRef(work.ref, 'avatar', quality: 'thumbnail'),
                    asset: {
                      'thumbnailUrl': work.creator['avatarUrl'],
                      'thumbnailResource': work.creator['avatarResource'],
                    },
                    fit: BoxFit.cover,
                  ),
                ),
        ),
      ),
      title: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: openCreator,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    galleryCreatorDisplayName(work.creator),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (galleryCreatorHandle(work.creator)
                      case final handle?) ...[
                    const SizedBox(height: 2),
                    Text(
                      handle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Reserve the same two touch targets before either read is accepted.
          // No actionable widgets or creator identifiers enter the snapshot.
          SizedBox(
            width: 140,
            height: 48,
            child: registry == null || creatorId.isEmpty
                ? null
                : _reveal(_creatorActions(registry, work)),
          ),
        ],
      ),
    );
  }

  Widget _creatorActions(SourceRegistry registry, SourceWork work) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      SizedBox(
        width: 84,
        height: 48,
        child: AuthorLibraryButton(
          registry,
          CreatorRef(
            work.instanceId,
            '${work.creator['lookupKey'] ?? work.creator['id']}',
          ),
          work.creator,
          compact: true,
        ),
      ),
      if (_content.description!.canFollowCreator(work.creator)) ...[
        const SizedBox(width: 8),
        SizedBox.square(
          dimension: 48,
          child: GalleryFollowButton(
            registry,
            work.instanceId,
            work.creator,
            compact: true,
            settings: galleryLongPressAction(_content.description, 'follow'),
          ),
        ),
      ],
    ],
  );

  Widget _reveal(Widget child) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : WowDesignTokens.fastMotion,
    builder: (context, opacity, child) =>
        Opacity(opacity: opacity, child: child),
    child: child,
  );

  Widget _fitVideoInMediaViewport(Widget video) => Builder(
    builder: (context) {
      final height = GalleryDetailLayout.mediaViewportHeightOf(context);
      if (height == null) return video;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height),
        child: video,
      );
    },
  );

  List<Widget> _info(
    SourceRegistry registry,
    SourceWork work, {
    Map<String, dynamic>? unavailableComments,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final pluginFormActions = _content.description!.actions
        .where(
          (a) =>
              jsonMaps(a['fields']).isNotEmpty &&
              a['trigger'] != 'longPress' &&
              (a['scope'] ?? 'work') == 'work' &&
              sourceActionAvailable(
                _content.description!,
                a,
                scope: 'work',
                workId: work.id,
                entity: work.data,
              ),
        )
        .toList();
    final pageActions = _content.description!.actions
        .where(
          (a) =>
              a['page'] == true &&
              !{
                'comments',
                'related',
              }.contains(SourceActionBinding(a).operation) &&
              !{'comments', 'related'}.contains(a['intent'] ?? a['id']) &&
              sourceActionAvailable(
                _content.description!,
                a,
                scope: 'work',
                workId: work.id,
                entity: work.data,
              ),
        )
        .toList();
    final hasSeries =
        work.series.isNotEmpty &&
        _content.description!.capabilities.supports('series');
    final subtlePillStyle = TextButton.styleFrom(
      backgroundColor: scheme.surfaceContainerHighest,
      foregroundColor: scheme.onSurface,
      side: BorderSide(color: scheme.outlineVariant, width: 1),
      minimumSize: const Size(44, 42),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    final linkIconStyle = IconButton.styleFrom(
      iconSize: 20,
      backgroundColor: scheme.surfaceContainerHigh,
      foregroundColor: scheme.onSurfaceVariant,
      side: BorderSide(
        color: scheme.outlineVariant.withValues(alpha: 0.7),
        width: 1,
      ),
      minimumSize: const Size(48, 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );

    return [
      GalleryRegion(
        registry,
        _content.description!,
        work.ref,
        name: 'work.information',
        actionsAfterContent: true,
        actionsBeforeTags: true,
        entity: work.data,
        defaults: {
          if (!work.titleIsDescription && work.title.trim().isNotEmpty)
            'title': Text(
              work.title,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          'statistics': GalleryWorkInformation(work),
          if (_hasCreatorLabel(work)) 'creator': _creator(registry, work),
          if (work.descriptionHtml ?? work.description case final String body)
            'body': GalleryWorkBody(
              body,
              registry: registry,
              reference: work.ref,
              baseUrl: work.pageUrl,
              linkColor: work.descriptionHtml == null ? null : Colors.blue,
            ),
          'tags': Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tag in work.tags)
                  GalleryDetailTag(
                    tag,
                    category: sourceTagCategory(
                      registry,
                      work.instanceId,
                      work.tagDetails
                          .where((v) => v['name'] == tag)
                          .firstOrNull,
                    ),
                    translation:
                        work.tagDetails
                                .where((v) => v['name'] == tag)
                                .firstOrNull?['translatedName']
                            as String?,
                    onTap: _actions.tagTap(tag),
                    onLongPress: () => _actions.tagActions(work, tag),
                  ),
              ],
            ),
          ),
          if (_actions.busy) 'activity': const LinearProgressIndicator(),
          if (jsonMap(work.data['origin']).isNotEmpty)
            'origin': Builder(
              builder: (context) {
                final origin = jsonMap(work.data['origin']);
                final originRef = WorkRef(
                  '${origin['instanceId']}',
                  '${origin['id']}',
                );
                final inLibrary =
                    registry.loadedDatabase?.readLibraryItem(originRef) != null;
                final sourceName = registry.store
                    .metadata(originRef.instanceId)
                    ?.name;
                final subtitle = [
                  if (sourceName != null && sourceName.isNotEmpty) sourceName,
                  if (origin['assetId'] is String &&
                      (origin['assetId'] as String).isNotEmpty)
                    '${origin['assetId']}',
                ].join(' · ');
                return ListTile(
                  key: const ValueKey('detail-origin-link'),
                  leading: Icon(
                    inLibrary ? Icons.inventory_2_rounded : Icons.link,
                    color: inLibrary
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  title: Text(
                    inLibrary
                        ? ht('hIngestionOpenLocalWork')
                        : ht('hViewDownloadSource114'),
                  ),
                  subtitle: subtitle.isEmpty ? null : Text(subtitle),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(workPath(originRef)),
                );
              },
            ),
          if (_content.description!.interactions.any(
            (v) =>
                v.scope == 'work' &&
                v.placement == 'inline' &&
                v.appliesTo(work.data),
          ))
            'interactions': GalleryInteractionRow(
              registry,
              work,
              _content.description!,
            ),
          if ((_usesImageDetailLayout(work)
                  ? _workControls(registry, work, inline: true)
                  : null)
              case final controls?)
            'workControls': controls,
          'library': _reveal(
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: WorkLibraryActions(
                registry,
                work,
                showTray: true,
                showStar: false,
                trailing: [
                  SeenWorkActionButton(registry, work.ref),
                  if (registry.loadedDatabase != null)
                    StreamBuilder<int>(
                      stream: registry.loadedDatabase!.localMediaChanges,
                      initialData:
                          registry.loadedDatabase!.localMediaGeneration,
                      builder: (context, _) {
                        final offlineItems = registry.loadedDatabase!
                            .readWorkLocalMedia(work.ref)
                            .where((b) => b.isAvailable)
                            .toList();
                        if (offlineItems.isEmpty) {
                          return const SizedBox.shrink();
                        }
                        final first = offlineItems.first;
                        final isZh = HostStrings.locale.languageCode == 'zh';
                        final tokens = WowDesignTokens.of(context);
                        return ActionChip(
                          key: const ValueKey('detail-local-offline-chip'),
                          avatar: Icon(
                            Icons.offline_pin_rounded,
                            size: 16,
                            color: tokens.success,
                          ),
                          label: Text(
                            isZh
                                ? '本机已离线 ${offlineItems.length} 项'
                                : '${offlineItems.length} saved offline',
                          ),
                          onPressed: () {
                            Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => LocalSavedMediaViewer(
                                  localUri: first.localUri,
                                  title: first.displayName,
                                  mimeType: first.mimeType,
                                  workRef: work.ref,
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
          if (pluginFormActions.isNotEmpty)
            'actions': Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final action in pluginFormActions)
                    WowPressScale(
                      enabled: !_actions.busy,
                      child: TextButton(
                        style: subtlePillStyle,
                        onPressed: _actions.busy
                            ? null
                            : () => _actions.run(() async {
                                if (await showGalleryAction(
                                  context,
                                  registry,
                                  work.ref,
                                  action,
                                  entity: work.data,
                                )) {
                                  await _content.load(preserveImage: true);
                                }
                              }),
                        child: Text('${action['label']}'),
                      ),
                    ),
                ],
              ),
            ),
          if (!_usesImageDetailLayout(work) &&
              work.type != 'video' &&
              work.pageUrl != null)
            'hostActions': Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: _linkButtons(registry, work, linkIconStyle),
              ),
            ),
          if (unavailableComments?['disabledReason'] case final String reason
              when reason.isNotEmpty)
            'comments': Center(
              child: Tooltip(
                message: reason,
                child: TextButton(
                  onPressed: null,
                  child: Text(
                    '${unavailableComments?['label'] ?? ht('hViewComments110')}',
                  ),
                ),
              ),
            ),
          if (pageActions.isNotEmpty || hasSeries)
            'series': Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final action in pageActions)
                    WowPressScale(
                      child: TextButton(
                        style: subtlePillStyle,
                        onPressed: () => _actions.page(
                          SourceActionBinding(action).operation!,
                          parameters: jsonMap(action['parameters']),
                          label: action['label'] as String?,
                        ),
                        child: Text('${action['label']}'),
                      ),
                    ),
                  if (hasSeries)
                    WowPressScale(
                      child: TextButton(
                        style: subtlePillStyle,
                        onPressed: () =>
                            _actions.page('series', id: '${work.series['id']}'),
                        child: Text(
                          '${work.series['title'] ?? ht('hSeries522')}',
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (_content.description!.capabilities.supports('related'))
            'related': RelatedWorks(
              registry,
              work.ref,
              videos: work.type == 'video',
            ),
        },
      ),
    ];
  }
}

class _DetailImagePager extends StatefulWidget {
  const _DetailImagePager({
    required this.controller,
    required this.assets,
    required this.inheritedRatio,
    required this.buildImage,
    super.key,
  });

  final PageController controller;
  final List<Map<String, dynamic>> assets;
  final double? Function(int index)? inheritedRatio;
  final Widget Function(int index, ValueChanged<Size> onSize) buildImage;

  @override
  State<_DetailImagePager> createState() => _DetailImagePagerState();
}

class _DetailImagePagerState extends State<_DetailImagePager> {
  final _decodedRatios = <String, double>{};
  Timer? _hideIndicator;
  bool _showIndicator = false;
  late int _index = widget.controller.initialPage;

  @override
  void dispose() {
    _hideIndicator?.cancel();
    super.dispose();
  }

  double _ratio(int index) {
    final asset = SourceMediaItem.fromJson(widget.assets[index]);
    final decoded = _decodedRatios[asset.id];
    if (decoded != null) return decoded;
    final inherited = widget.inheritedRatio?.call(index);
    if (inherited != null) return inherited;
    final width = asset.width, height = asset.height;
    if (width == null || height == null || width <= 0 || height <= 0) return 1;
    final ratio = width / height;
    return ratio.isFinite && ratio > 0 ? ratio : 1;
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      _hideIndicator?.cancel();
      if (!_showIndicator) setState(() => _showIndicator = true);
    } else if (notification is ScrollEndNotification) {
      _hideIndicator?.cancel();
      _hideIndicator = Timer(const Duration(milliseconds: 2500), () {
        setState(() => _showIndicator = false);
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final last = widget.assets.length - 1;
    return LayoutBuilder(
      builder: (context, constraints) => AnimatedBuilder(
        animation: controller,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: PageView.builder(
            controller: controller,
            itemCount: widget.assets.length,
            onPageChanged: (index) => setState(() => _index = index),
            itemBuilder: (_, index) {
              final id = SourceMediaItem.fromJson(widget.assets[index]).id;
              return Align(
                alignment: Alignment.topCenter,
                child: widget.buildImage(index, (size) {
                  final ratio = size.aspectRatio;
                  if (!ratio.isFinite ||
                      ratio <= 0 ||
                      _decodedRatios[id] == ratio) {
                    return;
                  }
                  setState(() => _decodedRatios[id] = ratio);
                }),
              );
            },
          ),
        ),
        builder: (context, pages) {
          final position =
              controller.hasClients && controller.position.hasContentDimensions
              ? controller.page
              : null;
          final page = (position ?? controller.initialPage.toDouble()).clamp(
            0.0,
            last.toDouble(),
          );
          final current = page.floor(), next = page.ceil();
          final width = constraints.maxWidth;
          final height =
              width / _ratio(current) +
              (width / _ratio(next) - width / _ratio(current)) *
                  (page - current);
          return SizedBox(
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                pages!,
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 12,
                  child: Center(
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        excluding: !_showIndicator,
                        child: AnimatedOpacity(
                          opacity: _showIndicator ? 1 : 0,
                          duration:
                              _showIndicator ||
                                  MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : WowDesignTokens.badgeMotion,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .7),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              child: Text(
                                '${HostStrings.number(_index + 1)}/${HostStrings.number(widget.assets.length)}',
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(color: Colors.white),
                              ),
                            ),
                          ),
                        ),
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
}

/// Preserve the column's offsets for direct entry, comments and jumps. The
/// enclosing region can move without a scroll event when another image decodes.
class _DeferredDetailImage extends StatefulWidget {
  const _DeferredDetailImage({
    required super.key,
    required this.asset,
    required this.buildImage,
  });

  final Map<String, dynamic> asset;
  final Widget Function() buildImage;

  @override
  State<_DeferredDetailImage> createState() => _DeferredDetailImageState();
}

class _DeferredDetailImageState extends State<_DeferredDetailImage> {
  bool _loaded = false;

  void _checkVisibility(Size screen) {
    if (!mounted || _loaded) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final bounds = box.localToGlobal(Offset.zero) & box.size;
    if (!(Offset.zero & screen).inflate(screen.height).overlaps(bounds)) return;
    // Once revealed, retain the decoded dimensions and any in-flight request.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_loaded) setState(() => _loaded = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loaded) return widget.buildImage();
    final screen = MediaQuery.sizeOf(context);
    final width = (widget.asset['width'] as num?)?.toDouble() ?? 1;
    final height = (widget.asset['height'] as num?)?.toDouble() ?? 1;
    final ratio = width / height;
    return _RelatedVisibility(
      onComposite: () => _checkVisibility(screen),
      child: AspectRatio(aspectRatio: ratio.isFinite && ratio > 0 ? ratio : 1),
    );
  }
}

class _RetainedWorkDetailPane extends StatefulWidget {
  const _RetainedWorkDetailPane({required this.child, this.active = true});

  final Widget child;
  final bool active;

  @override
  State<_RetainedWorkDetailPane> createState() =>
      _RetainedWorkDetailPaneState();
}

class _RetainedWorkDetailPaneState extends State<_RetainedWorkDetailPane>
    with AutomaticKeepAliveClientMixin<_RetainedWorkDetailPane> {
  bool _opened = false;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    _opened |= widget.active;
    return _opened ? widget.child : const SizedBox.shrink();
  }
}
