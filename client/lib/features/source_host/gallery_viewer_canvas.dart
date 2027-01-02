part of 'gallery_viewer.dart';

ImageProvider _viewerPageImage(
  SourceWork work,
  File file,
  int index, {
  GalleryViewerHandoff? handoff,
}) {
  final asset = work.assets[index];
  if (work.type == 'manga' && asset['mimeType'] != 'image/gif') {
    final bands = jsonMap(asset['extensions'])['verticalBands'];
    if (bands is int && bands >= 2 && bands <= 20) {
      return MangaPageImage(file, bands);
    }
  }
  return handoff?.imageProvider(file, index) ?? FileImage(file);
}

class _ViewerCanvas {
  _ViewerCanvas(
    this._registry,
    this._work,
    this._layout,
    this._media,
    this._presentation, {
    required this.notes,
    required this.active,
    required this.changed,
    required this.scheduleProgress,
    required this.loadNearby,
    required this.toggleControls,
    required this.turnPage,
    required this.longPress,
    required this.swipeVideo,
    required this.videoPageChanged,
    required this.onEpisodes,
    required this.selectedPart,
    required this.videoCompleted,
    required this.videoContinuation,
    this.videoHandoff,
    required this.toggleFullscreen,
    required this.saveVideo,
    required this.autoPlayVideo,
    required this.captureMedia,
    this.handoff,
    this.initialVariantAsset,
    this.initialVariantId,
  });
  final SourceRegistry _registry;
  final SourceWork _work;
  final _ViewerLayout _layout;
  final _ViewerMediaLoader _media;
  final _ViewerPresentationSession _presentation;
  final List<SourceAnnotation>? notes;
  final bool Function() active;
  final VoidCallback changed,
      scheduleProgress,
      loadNearby,
      toggleControls,
      longPress;
  final ValueChanged<int> turnPage;
  final ValueChanged<int> swipeVideo;
  final ValueChanged<int> videoPageChanged;
  final void Function(int, GalleryVideoContinuation) videoCompleted;
  final ({int index, GalleryVideoContinuation playback})? videoContinuation;
  final GalleryVideoHandoff? videoHandoff;
  final Future<void> Function([double?]) toggleFullscreen;
  final Future<void> Function(BuildContext, int, String?) saveVideo;
  final bool autoPlayVideo;
  final Future<void> Function()? onEpisodes;
  final int? selectedPart;
  final GalleryViewerHandoff? handoff;
  final ValueChanged<GalleryPreviewOrigin? Function()> captureMedia;
  final String? initialVariantAsset, initialVariantId;
  ImageProvider _pageImage(File file, int index) =>
      _viewerPageImage(_work, file, index, handoff: handoff);

  bool get _animation => jsonMap(_work.data['animation']).isNotEmpty;
  bool get _image =>
      _work.assets.isNotEmpty &&
      SourceMediaItem.fromJson(_work.assets[_layout.index]).imageSupported;
  bool get _video =>
      _work.assets.isNotEmpty &&
      galleryVideoAvailable(_registry, _work.assets[_layout.index]);

  Widget build(BuildContext context) {
    handoff?.index = _layout.index;
    handoff?.spatial =
        !_layout.continuous &&
        _layout.fit == 'screen' &&
        SourceMediaItem.fromJson(_work.assets[_layout.index]).kind ==
            SourceMediaKind.image;
    handoff?.canReturn = () =>
        _layout.pages.hasClients &&
        !_layout.pages.position.isScrollingNotifier.value &&
        ((_layout.pages.page ?? -1) - _layout.index).abs() < .001;
    final canvas = GalleryPreviewAnchor(
      media: _buildCanvas(context),
      builder: (media, capture) {
        captureMedia(capture);
        return media;
      },
    );
    if (handoff == null) return canvas;
    return GalleryPreviewFrame(
      target: handoff!.target,
      child: GalleryPreviewAnchor(
        media: canvas,
        builder: (child, capture) {
          handoff!.captureViewer = capture;
          return ListenableBuilder(
            listenable: handoff!,
            builder: (_, __) =>
                Opacity(opacity: handoff!.entering ? 0 : 1, child: child),
          );
        },
      ),
    );
  }

  void _handleImageTap(BuildContext context, Offset globalPosition) {
    if (_layout.tapZonesEnabled &&
        _work.assets.length > 1 &&
        !_layout.showAnnotations &&
        !_video &&
        !_animation) {
      final width = MediaQuery.sizeOf(context).width;
      final edge =
          (double.tryParse(_layout.preferences['readerEdgeWidth'] ?? '') ??
              28) /
          100;
      if (width > 0) {
        if (globalPosition.dx < width * edge) {
          turnPage(_layout.mode == 'rtl' ? 1 : -1);
          return;
        }
        if (globalPosition.dx > width * (1 - edge)) {
          turnPage(_layout.mode == 'rtl' ? -1 : 1);
          return;
        }
      }
    }
    toggleControls();
  }

  PhotoViewScaleState _doubleTapCycle(
    PhotoViewScaleState state,
    PhotoViewController controller,
    double? baseScale,
  ) {
    if (_layout.preferences['readerDoubleTap'] == false) return state;
    if (state != PhotoViewScaleState.initial) {
      controller.position = Offset.zero;
      return PhotoViewScaleState.initial;
    }
    final targetBase = controller.scale ?? baseScale;
    if (targetBase != null && targetBase.isFinite && targetBase > 0) {
      controller.scale = targetBase * _layout.doubleTapScale;
      return PhotoViewScaleState.zoomedIn;
    }
    return PhotoViewScaleState.covering;
  }

  Widget _buildCanvas(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (_video ||
              (_layout.mode == 'vertical' || _layout.continuous) ||
              _layout.fit != 'screen') {
            return;
          }
          _layout.pointers++;
          _layout.gestureIndex = _layout.index;
          _layout.start =
              _layout.pointers == 1 &&
                  (_layout.scales[_layout.gestureIndex]?.scaleState ??
                          PhotoViewScaleState.initial) ==
                      PhotoViewScaleState.initial
              ? event.position
              : null;
        },
        onPointerUp: (event) {
          if (_video ||
              (_layout.mode == 'vertical' || _layout.continuous) ||
              _layout.fit != 'screen') {
            _layout.pointers = 0;
            _layout.start = null;
            return;
          }
          final start = _layout.start;
          final scale =
              _layout.scales[_layout.gestureIndex]?.scaleState ??
              PhotoViewScaleState.initial;
          if (_layout.pointers == 1 &&
              start != null &&
              scale == PhotoViewScaleState.initial &&
              (_image || _animation) &&
              event.position.dy - start.dy > 120 &&
              (event.position.dx - start.dx).abs() < 60) {
            Navigator.of(context).maybePop();
          }
          _layout.pointers = (_layout.pointers - 1).clamp(0, 10);
          _layout.start = null;
        },
        onPointerCancel: (_) {
          _layout.pointers = 0;
          _layout.start = null;
        },
        child: GestureDetector(
          onLongPress: _work.assets.isEmpty ? null : longPress,
          onTapUp: _image || _animation
              ? (details) => _handleImageTap(context, details.globalPosition)
              : null,
          child: _animation
              ? InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Center(
                    child: SourceAnimation(
                      _registry,
                      _work,
                      showControls: _presentation.controls,
                    ),
                  ),
                )
              : _layout.continuous
              ? _buildContinuous()
              : LayoutBuilder(
                  builder: (context, constraints) => PhotoViewGallery.builder(
                    scrollPhysics: _video && _presentation.fullscreen
                        ? const NeverScrollableScrollPhysics()
                        : null,
                    // PhotoViewGallery captures the controller on first build.
                    // Restoring progress can replace it without changing mode.
                    key: ObjectKey(_layout.pages),
                    scrollDirection: _layout.mode == 'vertical'
                        ? Axis.vertical
                        : Axis.horizontal,
                    reverse: _layout.mode == 'rtl',
                    pageController: _layout.pages,
                    itemCount: _work.assets.length,
                    gaplessPlayback: true,
                    backgroundDecoration: BoxDecoration(
                      color: _image && !_layout.isManga
                          ? Colors.transparent
                          : _layout.background(context),
                    ),
                    onPageChanged: videoPageChanged,
                    builder: (context, index) {
                      if (!_media.commentImages &&
                          !SourceMediaPolicy(
                            _registry.cachedDescription(_work.instanceId),
                          ).forItem(
                            SourceMediaItem.fromJson(_work.assets[index]),
                            SourceMediaUse.preview,
                          )) {
                        return PhotoViewGalleryPageOptions.customChild(
                          child: GalleryUnsupportedMedia(
                            _registry,
                            _work,
                            _work.assets[index],
                          ),
                          disableGestures: true,
                        );
                      }
                      if (galleryVideoAvailable(
                        _registry,
                        _work.assets[index],
                      )) {
                        return PhotoViewGalleryPageOptions.customChild(
                          child: GalleryVideo(
                            _registry,
                            _work,
                            _work.assets[index],
                            initialVariantId:
                                '${_work.assets[index]['id']}' ==
                                    initialVariantAsset
                                ? initialVariantId
                                : null,
                            onClose: () => Navigator.maybePop(context),
                            onFullscreen: toggleFullscreen,
                            fullscreen: _presentation.fullscreen,
                            detailControls:
                                _registry
                                    .cachedDescription(_work.instanceId)
                                    ?.playback
                                    .videoDetailPresentation ==
                                true,
                            pageLabel: _work.assets.length > 1
                                ? '${index + 1}/${_work.assets.length}'
                                : null,
                            onHorizontalSwipe: _work.assets.length > 1
                                ? swipeVideo
                                : null,
                            onSave: (variant) =>
                                saveVideo(context, index, variant),
                            key: ValueKey((
                              '${_work.ref.toJson()}/${_work.assets[index]['id']}',
                              videoContinuation?.index == index
                                  ? videoContinuation?.playback
                                  : null,
                              videoHandoff?.matches(
                                        _registry,
                                        _work,
                                        _work.assets[index],
                                      ) ==
                                      true
                                  ? videoHandoff
                                  : null,
                            )),
                            active: index == _layout.index,
                            autoPlay: autoPlayVideo || selectedPart == index,
                            onEpisodes: onEpisodes,
                            handoff:
                                videoHandoff?.matches(
                                      _registry,
                                      _work,
                                      _work.assets[index],
                                    ) ==
                                    true
                                ? videoHandoff
                                : null,
                            onCompleted: (value) =>
                                videoCompleted(index, value),
                            continuation: videoContinuation?.index == index
                                ? videoContinuation?.playback
                                : null,
                            onControlsChanged: (value) {
                              if (active() && index == _layout.index) {
                                _presentation.controls = value;
                                changed();
                              }
                            },
                          ),
                          disableGestures: true,
                        );
                      }
                      if (!SourceMediaItem.fromJson(
                        _work.assets[index],
                      ).imageSupported) {
                        return PhotoViewGalleryPageOptions.customChild(
                          child: GalleryUnsupportedMedia(
                            _registry,
                            _work,
                            _work.assets[index],
                          ),
                          disableGestures: true,
                        );
                      }
                      final file = _media.files[index];
                      if (file == null) {
                        return PhotoViewGalleryPageOptions.customChild(
                          child: _media.errors.containsKey(index)
                              ? SourceFailure(
                                  _media.errors[index]!,
                                  retry: () {
                                    _media.errors.remove(index);
                                    _media.load(index);
                                  },
                                )
                              : handoff?.placeholder(index) ??
                                    const Center(
                                      child: CircularProgressIndicator(),
                                    ),
                          disableGestures: true,
                        );
                      }
                      final asset = _work.assets[index];
                      final size = _viewerOriginalSize(asset);
                      if (_layout.showAnnotations && size != null) {
                        // Keep PhotoView's layout box inside the viewport;
                        // original-size custom children paint beyond its
                        // hit-test box when their contained scale is < 1.
                        final displaySize = applyBoxFit(
                          BoxFit.contain,
                          size,
                          constraints.biggest,
                        ).destination;
                        return PhotoViewGalleryPageOptions.customChild(
                          child: GalleryAnnotatedImage(
                            file,
                            size,
                            notes!
                                .where((n) => n.assetId == '${asset['id']}')
                                .toList(),
                            displaySize: displaySize,
                            imageProvider: _pageImage(file, index),
                            loadingPlaceholder: handoff?.placeholder(index),
                            errorBuilder: (_, error, __) =>
                                SourceFailure(error),
                          ),
                          childSize: displaySize,
                          scaleStateController: _layout.scales.putIfAbsent(
                            index,
                            PhotoViewScaleStateController.new,
                          ),
                          initialScale: _layout.fit == 'screen'
                              ? PhotoViewComputedScale.contained
                              : readerImageScale(
                                  displaySize,
                                  constraints.biggest,
                                  _layout.fit,
                                ),
                          scaleStateCycle:
                              _layout.preferences['readerDoubleTap'] == false
                              ? (state) => state
                              : null,
                          minScale: PhotoViewComputedScale.contained,
                          maxScale: PhotoViewComputedScale.covered * 4,
                        );
                      }
                      final pageController = _layout.controllers.putIfAbsent(
                        index,
                        PhotoViewController.new,
                      );
                      final double? computedBase =
                          _media.imageSizes[index] == null
                          ? null
                          : readerImageScale(
                              _media.imageSizes[index]!,
                              constraints.biggest,
                              _layout.fit,
                            );
                      return PhotoViewGalleryPageOptions(
                        controller: pageController,
                        imageProvider: _pageImage(file, index),
                        loadingBuilder: (_, __) =>
                            handoff?.placeholder(index) ??
                            ColoredBox(color: _layout.background(context)),
                        errorBuilder: (_, error, __) => SourceFailure(error),
                        scaleStateController: _layout.scales.putIfAbsent(
                          index,
                          PhotoViewScaleStateController.new,
                        ),
                        initialScale:
                            _layout.fit == 'screen' || computedBase == null
                            ? PhotoViewComputedScale.contained
                            : computedBase,
                        scaleStateCycle: (state) => _doubleTapCycle(
                          state,
                          pageController,
                          computedBase,
                        ),
                        minScale: PhotoViewComputedScale.contained,
                        maxScale: PhotoViewComputedScale.covered * 4,
                        onTapUp: (ctx, details, _) =>
                            _handleImageTap(ctx, details.globalPosition),
                      );
                    },
                  ),
                ),
        ),
      ),
    ],
  );

  Widget _buildContinuous() => GalleryContinuousReader(
    controller: _layout.continuousPages,
    gap: double.tryParse(_layout.preferences['readerPageGap'] ?? '') ?? 0,
    fit: _layout.fit,
    preload: !_registry.dataSaver(),
    sizes: [
      for (var index = 0; index < _work.assets.length; index++)
        _media.imageSizes[index] ?? _viewerOriginalSize(_work.assets[index]),
    ],
    onVisible: (visible) {
      if (!active()) return;
      _layout.visiblePages = visible;
      loadNearby();
    },
    onAnchor: (anchor) {
      if (!active()) return;
      if (_layout.anchorChanged(anchor)) changed();
      scheduleProgress();
    },
    pageBuilder: (context, index, size, viewport) {
      final file = _media.files[index];
      if (file == null) {
        return SizedBox.fromSize(
          size: size,
          child: _media.errors.containsKey(index)
              ? SourceFailure(
                  _media.errors[index]!,
                  retry: () {
                    _media.errors.remove(index);
                    _media.load(index);
                  },
                )
              : handoff?.placeholder(index) ??
                    TickerMode(
                      enabled: _layout.visiblePages.contains(index),
                      child: const Center(child: CircularProgressIndicator()),
                    ),
        );
      }
      final imageSize =
          _media.imageSizes[index] ??
          _viewerOriginalSize(_work.assets[index]) ??
          viewport;
      final initial = readerImageScale(imageSize, viewport, _layout.fit);
      return RepaintBoundary(
        child: GalleryContinuousImage(
          key: ValueKey('${_work.assets[index]['id']}/${_layout.fit}'),
          image: _pageImage(file, index),
          loadingPlaceholder: handoff?.placeholder(index),
          errorBuilder: (_, error, __) => SourceFailure(error),
          background: _layout.background(context),
          initialScale: initial,
          doubleTap: _layout.preferences['readerDoubleTap'] != false,
          doubleTapScale: _layout.doubleTapScale,
          onTap: toggleControls,
        ),
      );
    },
  );
}
