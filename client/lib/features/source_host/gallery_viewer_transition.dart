part of 'gallery_viewer.dart';

/// Shared by image links; pixels are visual continuity, never media permission.
Future<void> openGalleryViewer(
  BuildContext context,
  SourceRegistry registry,
  SourceWork work,
  int initial, {
  bool applyBookmark = true,
  bool autoPlayVideo = false,
  bool resume = false,
  GalleryWorkSequence? sequence,
  GalleryPreviewOrigin? origin,
  GalleryPreviewOrigin? Function()? returnCapture,
}) async {
  final entryRoute = ModalRoute.of(context);
  final session = registry.browseSessionContext(work.instanceId);
  Route<void>? viewerRoute;
  try {
    if (!work.mediaComplete) {
      final asset = work.assets.elementAtOrNull(initial)?['id'];
      work = await registry.completeMedia(work);
      if (!context.mounted ||
          entryRoute?.isCurrent == false ||
          session != registry.browseSessionContext(work.instanceId)) {
        return;
      }
      final selected = work.assets.indexWhere((value) => value['id'] == asset);
      initial = selected < 0 ? 0 : selected;
      if (selected < 0) {
        origin?.dispose();
        origin = null;
      }
    }
    viewerRoute = galleryViewerRoute(
      context,
      registry,
      work,
      initial,
      applyBookmark: applyBookmark,
      autoPlayVideo: autoPlayVideo,
      resume: resume,
      sequence: sequence,
      origin: origin,
      returnCapture: returnCapture,
    );
    // The route now owns the captured image, or declined and released it.
    origin = null;
    await Navigator.of(context).push<void>(viewerRoute);
  } catch (error) {
    if (viewerRoute is _ViewerPageRoute) viewerRoute.handoff?.dispose();
    if (context.mounted && entryRoute?.isCurrent != false) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  } finally {
    origin?.dispose();
  }
}

Route<void> galleryViewerRoute(
  BuildContext context,
  SourceRegistry registry,
  SourceWork work,
  int initial, {
  bool applyBookmark = true,
  bool autoPlayVideo = false,
  bool resume = false,
  GalleryWorkSequence? sequence,
  GalleryPreviewOrigin? origin,
  GalleryPreviewOrigin? Function()? returnCapture,
}) {
  final handoff = GalleryViewerHandoff.capture(
    registry,
    work,
    initial,
    origin,
    returnCapture,
  );
  final duration = MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : WowDesignTokens.standardMotion;
  return _ViewerPageRoute(
    handoff,
    duration: duration,
    builder: (_) => SourceMediaViewer(
      registry,
      work,
      initial,
      applyBookmark: applyBookmark,
      autoPlayVideo: autoPlayVideo,
      resume: resume,
      sequence: sequence,
      handoff: handoff,
    ),
  );
}

class _ViewerPageRoute extends PageRouteBuilder<void> {
  _ViewerPageRoute(
    this.handoff, {
    required Duration duration,
    required WidgetBuilder builder,
  }) : super(
         transitionDuration: duration,
         reverseTransitionDuration: duration,
         pageBuilder: (context, _, __) => builder(context),
         transitionsBuilder: (_, animation, __, child) =>
             _ViewerTransitionSurface(
               animation: animation,
               handoff: handoff,
               child: child,
             ),
       );
  final GalleryViewerHandoff? handoff;
  @override
  void dispose() {
    handoff?.dispose();
    super.dispose();
  }
}

/// Anchor only the clicked media, excluding neighboring images and chrome.
class GalleryViewerLink extends StatelessWidget {
  const GalleryViewerLink({
    required this.registry,
    required this.work,
    required this.index,
    required this.media,
    required this.builder,
    this.sequence,
    this.applyBookmark = true,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final int index;
  final Widget media;
  final Widget Function(Widget, VoidCallback) builder;
  final GalleryWorkSequence? sequence;
  final bool applyBookmark;

  @override
  Widget build(BuildContext context) => GalleryPreviewAnchor(
    key: ValueKey((work.instanceId, work.id, work.assets[index]['id'])),
    media: media,
    builder: (child, capture) => builder(child, () {
      if (ModalRoute.isCurrentOf(context) == false) return;
      unawaited(
        openGalleryViewer(
          context,
          registry,
          work,
          index,
          sequence: sequence,
          applyBookmark: applyBookmark,
          origin: capture(),
          returnCapture: capture,
        ),
      );
    }),
  );
}

class GalleryViewerHandoff extends ChangeNotifier with WidgetsBindingObserver {
  GalleryViewerHandoff._(
    this.registry,
    this.work,
    this.initial,
    this.entry,
    this.returnCapture,
    this.preview,
  ) : index = initial,
      proxy = SystemProxyManager.instance.contextKey,
      mask =
          registry.gallery.display(work.instanceId)['restrictedMask'] == true {
    entry.isVisible = () => current;
    changes = Listenable.merge([
      registry.store,
      registry.gallery,
      registry.browsingPolicy,
    ]);
    changes.addListener(_check);
    WidgetsBinding.instance.addObserver(this);
    watch = Timer.periodic(const Duration(milliseconds: 100), (_) => _check());
  }
  static GalleryViewerHandoff? capture(
    SourceRegistry registry,
    SourceWork work,
    int initial,
    GalleryPreviewOrigin? origin,
    GalleryPreviewOrigin? Function()? returnCapture,
  ) {
    final preview = GalleryDetailPreview.capture(
      registry,
      work,
      registry.browseSessionContext(work.instanceId),
    );
    final rating = work.rating?.toLowerCase();
    final masked =
        registry.gallery.display(work.instanceId)['restrictedMask'] == true &&
        rating != null &&
        !{'safe', 'general', 'g', 's', 'all'}.contains(rating);
    if (origin?.image == null ||
        !origin!.canPaint ||
        preview == null ||
        masked ||
        initial < 0 ||
        initial >= work.assets.length ||
        !SourceMediaItem.fromJson(work.assets[initial]).imageSupported ||
        jsonMap(work.data['animation']).isNotEmpty) {
      origin?.dispose();
      return null;
    }
    return GalleryViewerHandoff._(
      registry,
      work,
      initial,
      origin,
      returnCapture,
      preview,
    );
  }

  final SourceRegistry registry;
  final SourceWork work;
  final int initial;
  int index;
  final GalleryPreviewOrigin entry;
  final GalleryPreviewOrigin? Function()? returnCapture;
  GalleryPreviewOrigin? Function()? captureViewer;
  bool Function()? canReturn;
  final _decodeSubscriptions = <VoidCallback>{};
  final GalleryDetailPreview preview;
  final String proxy;
  final bool mask;
  final target = GalleryPreviewTarget();
  late final Listenable changes;
  Timer? watch;
  GalleryPreviewOrigin? returning, destination;
  bool _invalid = false, _disposed = false, _arrived = false, _ready = false;
  bool spatial = true;
  bool reversingEntry = false;
  bool get current =>
      !_invalid &&
      !_disposed &&
      preview.currentFor(registry, work.ref) &&
      proxy == SystemProxyManager.instance.contextKey &&
      mask ==
          (registry.gallery.display(work.instanceId)['restrictedMask'] == true);
  bool get entering => spatial && !_arrived && current && index == initial;
  void _check() {
    if (!current) invalidate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) invalidate();
  }

  void arrived() {
    if (_disposed || _arrived) return;
    _arrived = true;
    entry.endFlight();
    if (_ready) entry.dispose();
    notifyListeners();
  }

  void imageReady(int page) {
    if (_disposed || page != initial) return;
    _ready = true;
    if (_arrived) entry.dispose();
  }

  ImageProvider imageProvider(File file, int page) =>
      page == initial && entry.image != null
      ? _ViewerFileImage(file, this, page)
      : FileImage(file);

  void observeFrame(ImageStream stream, int page) {
    if (!current) return;
    var removed = false;
    late final ImageStreamListener listener;
    void remove() {
      if (removed) return;
      removed = true;
      stream.removeListener(listener);
      _decodeSubscriptions.remove(remove);
    }

    listener = ImageStreamListener(
      (info, _) {
        info.dispose();
        remove();
        // PhotoView listens to this same stream. Release only after its frame has
        // had a chance to build and paint, never on file/header availability.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (current) imageReady(page);
        });
      },
      onError: (Object error, StackTrace? stack) {
        remove();
        invalidate();
      },
    );
    _decodeSubscriptions.add(remove);
    stream.addListener(listener);
  }

  void _cancelDecodes() {
    for (final remove in _decodeSubscriptions.toList()) {
      remove();
    }
  }

  Widget? placeholder(int page) {
    if (!current || page != initial || entry.image == null) return null;
    return ListenableBuilder(
      listenable: this,
      builder: (_, __) => current && entry.image != null
          ? RawImage(
              key: const Key('viewer-held-pixels'),
              image: entry.image,
              scale: entry.scale,
              fit: BoxFit.contain,
              filterQuality: entry.filterQuality,
            )
          : const SizedBox.shrink(),
    );
  }

  void prepareReturn() {
    if (current && spatial && !_arrived && index == initial) {
      // The source is deliberately hidden during entry, so recapturing it would
      // fail. Reverse the flight we already own, at its current animation value.
      reversingEntry = true;
      return;
    }
    if (!current || !spatial || index != initial || canReturn?.call() != true) {
      return;
    }
    final source = returnCapture?.call();
    final frame = captureViewer?.call();
    if (source?.image == null || frame?.image == null) {
      source?.dispose();
      frame?.dispose();
      return;
    }
    destination = source;
    returning = frame;
    source!.isVisible = frame!.isVisible = () => current;
    source.beginFlight();
    frame.beginFlight();
  }

  void invalidate() {
    if (_invalid || _disposed) return;
    _invalid = true;
    entry.dispose();
    returning?.dispose();
    destination?.dispose();
    watch?.cancel();
    _cancelDecodes();
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    changes.removeListener(_check);
    WidgetsBinding.instance.removeObserver(this);
    watch?.cancel();
    _cancelDecodes();
    entry.dispose();
    returning?.dispose();
    destination?.dispose();
    captureViewer = null;
    canReturn = null;
    _disposed = true;
    super.dispose();
  }
}

/// Preserve FileImage's cache key and decoding; only observe its first frame.
class _ViewerFileImage extends FileImage {
  const _ViewerFileImage(super.file, this.handoff, this.page);
  final GalleryViewerHandoff handoff;
  final int page;
  @override
  Future<FileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<FileImage>(FileImage(file, scale: scale));
  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    FileImage key,
    ImageErrorListener handleError,
  ) {
    // Let the ordinary FileImage own both its key and decoder. FileImage's
    // loader requires key == this, including on a genuine cache miss.
    key.resolveStreamForKey(configuration, stream, key, handleError);
    handoff.observeFrame(stream, page);
  }
}

class _ViewerTransitionSurface extends StatefulWidget {
  const _ViewerTransitionSurface({
    required this.animation,
    required this.handoff,
    required this.child,
  });
  final Animation<double> animation;
  final GalleryViewerHandoff? handoff;
  final Widget child;
  @override
  State<_ViewerTransitionSurface> createState() =>
      _ViewerTransitionSurfaceState();
}

class _ViewerTransitionSurfaceState extends State<_ViewerTransitionSurface> {
  final surface = GlobalKey();
  Offset offset() =>
      (surface.currentContext?.findRenderObject() as RenderBox?)?.localToGlobal(
        Offset.zero,
      ) ??
      Offset.zero;
  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_status);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.animation.isCompleted) {
        widget.handoff?.arrived();
      } else if (widget.animation.status == AnimationStatus.forward &&
          widget.handoff?.current == true &&
          widget.handoff!.spatial) {
        widget.handoff!.entry.beginFlight();
      }
    });
  }

  @override
  void didUpdateWidget(_ViewerTransitionSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_status);
      widget.animation.addStatusListener(_status);
    }
  }

  void _status(AnimationStatus status) {
    // Only direction and endpoints change the flight tree. The existing
    // painter and fade render object listen to each animation tick directly.
    if (mounted) setState(() {});
    if (status == AnimationStatus.completed) widget.handoff?.arrived();
    if (status == AnimationStatus.reverse) widget.handoff?.prepareReturn();
    if (status == AnimationStatus.dismissed) {
      widget.handoff?.entry.endFlight();
      widget.handoff?.destination?.endFlight();
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_status);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.handoff ?? kAlwaysCompleteAnimation,
    builder: (_, __) {
      final handoff = widget.handoff;
      final reverse = widget.animation.status == AnimationStatus.reverse;
      final flyingBack =
          reverse &&
          handoff?.current == true &&
          handoff?.returning != null &&
          handoff?.destination != null;
      final reversingEntry = reverse && handoff?.reversingEntry == true;
      return Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            ignoring: widget.animation.status == AnimationStatus.forward,
            child: FadeTransition(
              opacity: widget.animation.drive(
                CurveTween(curve: WowDesignTokens.outQuintEnter),
              ),
              child: widget.child,
            ),
          ),
          if (handoff?.current == true &&
              !widget.animation.isCompleted &&
              (reverse
                  ? flyingBack || reversingEntry
                  : handoff!.spatial && handoff.index == handoff.initial))
            IgnorePointer(
              child: CustomPaint(
                key: surface,
                painter: flyingBack
                    ? GalleryPreviewFlight.betweenFrames(
                        ReverseAnimation(widget.animation),
                        handoff!.returning!,
                        handoff.destination!,
                        offset,
                      )
                    : GalleryPreviewFlight.toTarget(
                        widget.animation,
                        handoff!.entry,
                        handoff.target,
                        offset,
                      ),
                child: reverse && !reversingEntry
                    ? const SizedBox.expand(key: Key('viewer-return-flight'))
                    : null,
              ),
            ),
        ],
      );
    },
  );
}
