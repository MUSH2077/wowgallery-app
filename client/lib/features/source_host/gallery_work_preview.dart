import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../core/network/system_proxy.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/video_playback.dart';
import 'gallery_playback_defaults.dart';
import 'gallery_video.dart';
import 'source_widgets.dart';
import 'gallery_preview_origin.dart';
import 'gallery_detail_transition.dart';

/// One route-scoped read intent. Never a persisted work or a new detail receipt.
/// A denied media read must also retire its held preview pixels.
bool galleryPreviewAccessDenied(Object? error) {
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

class GalleryWorkPreviewSession {
  GalleryWorkPreviewSession(
    this.registry,
    SourceWork work, {
    this.initialPage = 0,
    bool revealed = false,
    this.onCoverDenied,
    this.origin,
    this.returnCapture,
  }) : work = SourceWork.fromJson(
         work.instanceId,
         jsonMap(jsonDecode(jsonEncode(work.data))),
       ),
       _originAssetId = work.assets
           .elementAtOrNull(initialPage)?['id']
           ?.toString(),
       _context = registry.browseSessionContext(work.instanceId),
       _proxy = SystemProxyManager.instance.contextKey {
    origin?.isVisible = () => canShowOrigin;
    final display = registry.gallery.display(work.instanceId);
    _mask = display['restrictedMask'] == true;
    _playVideo = display['videoPreviewMode'] == 'playback';
    final rating = work.rating?.toLowerCase();
    _revealed = revealed;
    _obscured =
        !revealed &&
        _mask &&
        rating != null &&
        !{'safe', 'general', 'g', 's', 'all'}.contains(rating);
  }
  final int initialPage;
  final VoidCallback? onCoverDenied;
  bool _coverRevoked = false;
  late final bool _revealed;
  final SourceRegistry registry;
  final SourceWork work;
  final GalleryPreviewOrigin? origin;
  final GalleryPreviewOrigin? Function(String assetId)? returnCapture;
  final String? _originAssetId;
  final frame = GalleryPreviewTarget();
  late final bool _mask, _playVideo;
  bool _dismissing = false, _foreground = true, _obscured = false;
  bool get canShowOrigin =>
      authorized &&
      _foreground &&
      !_obscured &&
      (!closed || _dismissing) &&
      (registry.gallery.display(work.instanceId)['restrictedMask'] == true) ==
          _mask;
  final String _context, _proxy;
  bool closed = false;
  Future<void> Function()? _stop;
  GalleryVideoHandoff? Function(String)? _takeVideo;
  GalleryDetailTransition? Function()? _captureDetails;
  GalleryDetailTransition? captureDetails() =>
      current ? _captureDetails?.call() : null;
  GalleryVideoHandoff? takeVideo(String assetId) =>
      current && canShowOrigin ? _takeVideo?.call(assetId) : null;
  Future<void>? _closing;
  bool get current => !closed && authorized;
  bool get authorized {
    final metadata = registry.store.metadata(work.instanceId);
    return metadata != null &&
        metadata.enabled &&
        registry.packages.isEnabled(metadata.pluginId) &&
        !registry.accountNeedsLogin(work.instanceId) &&
        registry.browseSessionContext(work.instanceId) == _context &&
        SystemProxyManager.instance.contextKey == _proxy;
  }

  Future<void> close() {
    closed = true;
    return _closing ??= _stop?.call() ?? Future.value();
  }
}

/// Mounted for the active deck video, never while building a browse list.
class GalleryWorkPreview extends StatefulWidget {
  const GalleryWorkPreview(this.session, {this.fillCard = false, super.key});
  final GalleryWorkPreviewSession session;
  final bool fillCard;
  @override
  State<GalleryWorkPreview> createState() => _GalleryWorkPreviewState();
}

class _GalleryWorkPreviewState extends State<GalleryWorkPreview>
    with WidgetsBindingObserver {
  Animation<double>? _animation;
  Timer? _watch;
  bool _ended = false;
  Size? _closingSize;
  Future<void> Function()? _releaseMedia;
  late final Listenable _changes;
  late final bool _mask;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.session._stop = _stop;
    final registry = widget.session.registry;
    _mask =
        registry.gallery.display(
          widget.session.work.instanceId,
        )['restrictedMask'] ==
        true;
    _changes = Listenable.merge([
      registry.store,
      registry.gallery,
      registry.browsingPolicy,
    ]);
    _changes.addListener(_check);
    _watch = Timer.periodic(const Duration(milliseconds: 100), (_) => _check());
  }

  void _check() {
    if ((widget.session.registry.gallery.display(
                  widget.session.work.instanceId,
                )['restrictedMask'] ==
                true) !=
            _mask ||
        !widget.session.current ||
        mounted && ModalRoute.of(context)?.isCurrent == false) {
      unawaited(widget.session.close());
    }
  }

  Future<void> _stop() {
    if (!_ended) {
      _ended = true;
      if (mounted) {
        final box = context.findRenderObject();
        if (box is RenderBox && box.hasSize) _closingSize = box.size;
        setState(() {});
      }
    }
    return _releaseMedia?.call() ?? Future.value();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animation?.removeStatusListener(_routeStatus);
    _animation = ModalRoute.of(context)?.animation;
    _animation?.addStatusListener(_routeStatus);
  }

  void _routeStatus(AnimationStatus status) {
    if (status == AnimationStatus.reverse) {
      widget.session._dismissing = true;
      unawaited(widget.session.close());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      widget.session._foreground = false;
      unawaited(widget.session.close());
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final media = _CardPreviewMedia(
      widget.session,
      fillCard: widget.fillCard,
      bind: (release, takeVideo) {
        _releaseMedia = release;
        widget.session._takeVideo = takeVideo;
      },
    );
    return SizedBox(
      key: widget.fillCard ? null : const Key('card-preview'),
      child: _ended || !widget.session.current
          ? widget.session._dismissing
                ? SizedBox.fromSize(size: _closingSize)
                : SizedBox(
                    height: 144,
                    child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          ht('hCardPreviewStopped'),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  )
          : widget.session._revealed
          ? media
          : GalleryRestrictedPreview(
              widget.session.registry,
              widget.session.work,
              compact: true,
              onReveal: () => widget.session._obscured = false,
              child: media,
            ),
    );
  }

  @override
  void dispose() {
    _watch?.cancel();
    _changes.removeListener(_check);
    _animation?.removeStatusListener(_routeStatus);
    WidgetsBinding.instance.removeObserver(this);
    // Cancel synchronously before the pop animation disposes its subtree.
    _ended = true;
    unawaited(widget.session.close());
    super.dispose();
  }
}

class _CardPreviewMedia extends StatefulWidget {
  const _CardPreviewMedia(
    this.session, {
    required this.bind,
    this.fillCard = false,
  });
  final GalleryWorkPreviewSession session;
  final void Function(
    Future<void> Function(),
    GalleryVideoHandoff? Function(String),
  )
  bind;
  final bool fillCard;
  @override
  State<_CardPreviewMedia> createState() => _CardPreviewMediaState();
}

class _CardPreviewMediaState extends State<_CardPreviewMedia> {
  late SourceWork _work;
  final _detail = PluginCancellation();
  CancelToken _image = CancelToken();
  VideoPlaybackController? _player;
  SourceMediaSelection? _selectedFormat;
  Future<void>? _stoppingPlayer, _closing;
  int _page = 0, _generation = 0;
  bool _released = false, _started = false;
  Animation<double>? _routeAnimation;
  bool _confirmDetail = false;
  bool _loadingDetail = false, _detailFailed = false;
  Object? _error;
  late final PageController _pages;
  GalleryWorkPreviewSession get session => widget.session;
  @override
  void initState() {
    super.initState();
    _work = session.work;
    _page = session.initialPage.clamp(
      0,
      (_work.assets.length - 1).clamp(0, 0x7fffffff),
    );
    _pages = PageController(initialPage: _page);
    _loadingDetail =
        !_work.mediaComplete || _work.pageCount > _work.assets.length;
    widget.bind(_release, _takeVideo);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (_routeAnimation != animation) {
      _routeAnimation?.removeStatusListener(_routeStatus);
      _routeAnimation = animation;
      _routeAnimation?.addStatusListener(_routeStatus);
    }
    if (!_started) {
      _started = true;
      unawaited(_load());
    }
  }

  void _routeStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) unawaited(_prepareVideo());
  }

  bool get _current => mounted && !_released && session.current;
  Future<void> _load() async {
    // Resolve complete media only on demand (e.g. a card with one cover of many).
    if (_loadingDetail) {
      try {
        final registry = session.registry;
        final part = session._playVideo && _page == 0
            ? _work.initialPlaybackAssetId
            : null;
        // If the card knows its starting part, a capable source can prepare
        // offers alongside the detail. The registry still admits the result.
        final paired = part == null
            ? null
            : await registry.getWorkWithPlaybackDescription(
                _work.ref,
                cancellation: _detail,
                initialPlaybackAssetId: part,
              );
        _detail.check();
        if (!_current) return;
        final complete =
            paired?.work ??
            await registry.getWork(_work.ref, cancellation: _detail);
        if (!_current) return;
        if (complete.id != _work.id ||
            !complete.mediaComplete ||
            complete.assets.length < complete.pageCount) {
          throw const PluginExecutionException('作品身份不匹配', code: 'plugin');
        }
        if (session._originAssetId == null ||
            complete.assets
                    .elementAtOrNull(session.initialPage)?['id']
                    ?.toString() !=
                session._originAssetId) {
          session.origin?.dispose();
        }
        final rating = complete.rating?.toLowerCase();
        final restricted =
            rating != null &&
            !{'safe', 'general', 'g', 's', 'all'}.contains(rating);
        _confirmDetail =
            !session._revealed &&
            restricted &&
            complete.rating != session.work.rating &&
            session.registry.gallery.display(
                  _work.instanceId,
                )['restrictedMask'] ==
                true;
        if (_confirmDetail) {
          session._obscured = true;
          _revokeCover();
          _image.cancel();
          _image = CancelToken();
        }
        setState(() => _work = complete);
      } catch (error) {
        if (_current) {
          _revokeDeniedCover(error);
          setState(() {
            _error = error;
            _detailFailed = true;
          });
        }
      }
    }
    if (_current) setState(() => _loadingDetail = false);
    if (_current && !_confirmDetail && !_detailFailed) await _prepareVideo();
  }

  Future<void> _prepareVideo() async {
    if (!_current ||
        !session._playVideo ||
        !_pagerReady ||
        _player != null ||
        // Keep native surface creation and playback negotiation out of the
        // popup flight. The existing poster remains visible until first frame.
        _routeAnimation?.isCompleted == false) {
      return;
    }
    final media = SourceMediaItem.fromJson(_work.assets[_page]);
    if (media.kind != SourceMediaKind.video ||
        (!media.hasFormatCatalog && media.playableVariants.isEmpty)) {
      return;
    }
    final generation = ++_generation;
    final registry = session.registry;
    try {
      final player = _player = VideoPlaybackController(
        pool: galleryVideoPool(registry),
        reference: AssetRef(_work.ref, media.id),
        previewLimit: const Duration(seconds: 5),
        repeatPreview: true,
        allowPictureInPicture: !media.loop,
        open: (ref, cancel) async {
          void check() {
            if (cancel.isCancelled || !_current || generation != _generation) {
              throw const PluginExecutionException('预览已结束', code: 'cancelled');
            }
          }

          check();
          // The short preview has no format picker. Negotiate a bounded SDR
          // stream through the same source and account checks as the player.
          if (media.hasFormatCatalog) {
            final catalog = await registry.mediaCatalogForPlayback(
              _work,
              ref,
              cancellation: cancel,
            );
            void checkCatalog() {
              check();
              registry.checkMediaCatalogCurrent(catalog);
            }

            checkCatalog();
            final formats = await chooseGalleryPlaybackDefaults(
              catalog,
              limit: 720,
              preferAac: true,
              read: cancel,
              check: checkCatalog,
              findLower: false,
            );
            checkCatalog();
            final selected = formats.preferred;
            if (selected == null) {
              throw PluginExecutionException(
                ht('hMediaUnsupported'),
                code: 'unsupported',
              );
            }
            _selectedFormat = selected;
            return registry.openSelectedPlayback(
              selected,
              automatic: true,
              cancellation: cancel,
            );
          }
          return registry.openPlayback(ref, cancellation: cancel);
        },
      );
      // Use the declared first playable variant, without changing saved quality.
      player.variantId = media.playableVariants.firstOrNull?.id;
      player.addListener(_changed);
      setState(() => _error = null);
      await player.start();
      if (identical(_player, player) &&
          (!_current || generation != _generation)) {
        await player.stop();
      }
    } catch (error) {
      if (_current && generation == _generation) {
        _revokeDeniedCover(error);
        setState(() => _error = error);
      }
    }
  }

  void _changed() {
    if (_current) {
      final error = _player?.errorObject;
      if (error != null) _revokeDeniedCover(error);
      setState(() {});
    }
  }

  Future<void> _stopPlayer() {
    final player = _player;
    _player = null;
    _selectedFormat = null;
    if (player == null) return _stoppingPlayer ?? Future.value();
    player.removeListener(_changed);
    final previous = _stoppingPlayer ?? Future<void>.value();
    Future<void> release() async {
      try {
        await player.stop();
      } catch (_) {
        /* Controller still closes its transport in finally. */
      } finally {
        player.dispose();
      }
    }

    // Include page-switch cleanup even if its player is no longer current.
    return _stoppingPlayer = Future.wait([previous, release()]).then((_) {});
  }

  GalleryVideoHandoff? _takeVideo(String assetId) {
    final player = _player;
    final asset = _work.assets.elementAtOrNull(_page);
    if (!_current || player == null || asset == null) return null;
    final media = SourceMediaItem.fromJson(asset);
    if (media.id != assetId) return null;
    final loan = GalleryVideoHandoff.fromPreparedPreview(
      session.registry,
      _work,
      media,
      player,
      _selectedFormat,
    );
    if (loan == null) return null;
    player.removeListener(_changed);
    _player = null;
    _selectedFormat = null;
    return loan;
  }

  Future<void> _release() {
    if (_closing != null) return _closing!;
    _released = true;
    ++_generation;
    _detail.cancel();
    _image.cancel();
    return _closing = _stopPlayer();
  }

  Widget _failure(Object error, {required VoidCallback retry}) =>
      SingleChildScrollView(
        primary: false,
        child: SourceFailure(error, retry: retry),
      );

  void _revokeDeniedCover(Object error) {
    if (galleryPreviewAccessDenied(error)) _revokeCover();
  }

  void _revokeCover() {
    if (session._coverRevoked) return;
    session._coverRevoked = true;
    session.origin?.dispose();
    session.onCoverDenied?.call();
  }

  void _changePage(int page) {
    // The held image belongs to the pressed card attachment only. Once paging
    // away, never revive those pixels during the reverse route animation.
    if (page != session.initialPage) {
      session.origin?.dispose();
    }
    ++_generation;
    _image.cancel();
    _image = CancelToken();
    final stopping = _stopPlayer();
    setState(() {
      _page = page;
      _error = null;
    });
    unawaited(
      stopping.then((_) {
        if (_current && _page == page) return _prepareVideo();
      }),
    );
  }

  bool get _pagerReady =>
      !_loadingDetail &&
      !_detailFailed &&
      !_confirmDetail &&
      _work.assets.isNotEmpty;

  void _movePage(int direction) {
    if (!_current || !_pagerReady || !_pages.hasClients) return;
    final page = (_page + direction).clamp(0, _work.assets.length - 1);
    unawaited(
      _pages.animateToPage(
        page,
        duration: WowDesignTokens.fastMotion,
        curve: Curves.easeOut,
      ),
    );
  }

  Widget _placeholder(String text) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );

  Widget _frame(Widget child, {int? page, BoxFit fit = BoxFit.contain}) {
    final frame = GalleryPreviewFrame(
      target: session.frame,
      active: page == null || page == _page,
      fit: fit,
      child: Builder(
        builder: (context) {
          final animation = ModalRoute.of(context)?.animation;
          if (session.origin?.image == null || animation == null) return child;
          return AnimatedBuilder(
            animation: animation,
            child: child,
            builder: (context, child) => Opacity(
              opacity: animation.isCompleted || !session.origin!.canPaint
                  ? 1
                  : 0,
              child: child,
            ),
          );
        },
      ),
    );
    final displayedPage = page ?? _page;
    final asset = _work.assets.elementAtOrNull(displayedPage);
    if (asset == null) return frame;
    final media = SourceMediaItem.fromJson(asset);
    final video = media.kind == SourceMediaKind.video;
    if (!media.imageSupported && (!video || !_pagerReady)) return frame;

    return GalleryPreviewAnchor(
      media: frame,
      builder: (preview, capture) {
        if (displayedPage == _page) {
          session._captureDetails = () {
            if (!_current ||
                _page != displayedPage ||
                _confirmDetail ||
                session._obscured ||
                _pages.hasClients && (_pages.page! - _page).abs() > .001) {
              return null;
            }
            return GalleryDetailTransition.capture(
              session.registry,
              _work,
              media.id,
              video && _hasCover
                  ? session.frame.capturePoster(
                      session.origin!,
                      MediaQuery.sizeOf(context),
                    )
                  : capture(),
              returnCapture: session.returnCapture,
            );
          };
        }
        return preview;
      },
    );
  }

  bool get _hasCover =>
      _page == session.initialPage &&
      session.origin?.canPaint == true &&
      _current;

  Widget _pending({BoxFit fit = BoxFit.contain}) {
    final origin = session.origin;
    if (_hasCover) {
      return RawImage(
        key: const Key('card-preview-cover'),
        image: origin!.image,
        scale: origin.scale,
        fit: fit,
        filterQuality: origin.filterQuality,
      );
    }
    return const SizedBox.expand();
  }

  Widget _media(Map<String, dynamic> asset) {
    final media = SourceMediaItem.fromJson(asset);
    if (media.imageSupported) {
      if (_error != null) {
        return Stack(
          fit: StackFit.expand,
          children: [
            _pending(),
            Center(
              child: IconButton(
                tooltip: ht('hRetryImage663'),
                icon: const Icon(Icons.broken_image_outlined),
                onPressed: () => setState(() {
                  _image.cancel();
                  _image = CancelToken();
                  _error = null;
                }),
              ),
            ),
          ],
        );
      }
      final cancellation = _image;
      final display = session.registry.gallery.display(_work.instanceId);
      final quality = media.kind == SourceMediaKind.animatedImage
          ? 'original'
          : '${display['previewQuality'] ?? 'medium'}';
      return SourceImage(
        registry: session.registry,
        ref: AssetRef(_work.ref, media.id, quality: quality),
        asset: asset,
        acceptedWork: _work,
        cancellation: _image,
        loadingPlaceholder: _pending(),
        failureBuilder: (_) => const SizedBox.shrink(),
        onImageResult: (error) {
          if (error != null && _current && cancellation == _image) {
            _revokeDeniedCover(error);
            setState(() => _error = error);
          }
        },
      );
    }
    if (media.kind == SourceMediaKind.video &&
        (media.hasFormatCatalog || media.playableVariants.isNotEmpty)) {
      final player = _player;
      final error = _error ?? player?.errorObject;
      final hint = sourceThumbnailHint(asset);
      final cover = galleryPreviewAccessDenied(error) || _hasCover
          ? _pending(fit: BoxFit.cover)
          : hint == null
          ? _placeholder(ht('hCardPreviewUnavailable'))
          : SourceImage(
              registry: session.registry,
              ref: AssetRef(_work.ref, media.id, quality: 'thumbnail'),
              asset: {'thumbnailResource': hint},
              acceptedWork: _work,
              fit: BoxFit.cover,
              cancellation: _image,
              loadingPlaceholder: widget.fillCard
                  ? const SizedBox.expand()
                  : null,
              failureBuilder: (_) =>
                  _placeholder(ht('hCardPreviewUnavailable')),
            );
      if (error != null) {
        return Stack(
          fit: StackFit.expand,
          children: [
            cover,
            _failure(
              error,
              retry: () async {
                await _stopPlayer();
                await _prepareVideo();
              },
            ),
          ],
        );
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          if (player?.videoSizeReady == true)
            Center(
              child: AspectRatio(
                aspectRatio: player!.value!.aspectRatio,
                child: player.engine!.view,
              ),
            ),
          IgnorePointer(
            child: AnimatedOpacity(
              opacity: player?.firstFrameReady == true ? 0 : 1,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : WowDesignTokens.fastMotion,
              child: cover,
            ),
          ),
          if (!widget.fillCard &&
              session._playVideo &&
              player?.firstFrameReady != true)
            const GalleryProgress(),
        ],
      );
    }
    return _placeholder(ht('hCardPreviewUnavailable'));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (widget.fillCard) {
        final box = Size(
          constraints.maxWidth.isFinite ? constraints.maxWidth : 320,
          constraints.maxHeight.isFinite ? constraints.maxHeight : 180,
        );
        return SizedBox.expand(child: _content(box, BoxFit.cover));
      }
      final asset = _work.assets.elementAtOrNull(_page);
      final media = asset == null ? null : SourceMediaItem.fromJson(asset);
      final video = media?.kind == SourceMediaKind.video;
      final initialAsset = video && _page == session.initialPage
          ? session.work.assets.elementAtOrNull(_page)
          : null;
      final initial = initialAsset == null
          ? null
          : SourceMediaItem.fromJson(initialAsset);
      // The first video keeps the slot established by its card while details
      // arrive. Other pages still use the dimensions of their own media.
      final sizingMedia = initial?.kind == SourceMediaKind.video
          ? initial
          : media;
      final width = sizingMedia?.width ?? 0, height = sizingMedia?.height ?? 0;
      final poster = _hasCover ? session.origin!.image : null;
      final ratio = width > 0 && height > 0
          ? width / height
          : video
          ? poster == null
                ? 16 / 9
                : poster.width / poster.height
          : 4 / 3;
      final controls = _work.assets.length > 1 || video && _work.pageCount > 1;
      final maxImageHeight = (constraints.maxHeight - (controls ? 48 : 0))
          .clamp(1.0, double.infinity);
      final status =
          _confirmDetail ||
          _work.assets.isEmpty ||
          !video &&
              (_loadingDetail || _detailFailed || _error != null && !_hasCover);
      final imageHeight = (status ? 144.0 : constraints.maxWidth / ratio).clamp(
        1.0,
        maxImageHeight,
      );
      final imageWidth = status ? constraints.maxWidth : imageHeight * ratio;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: constraints.maxWidth,
            height: imageHeight,
            child: _content(
              Size(imageWidth, imageHeight),
              video ? BoxFit.cover : BoxFit.contain,
            ),
          ),
          if (controls)
            GalleryPanel(
              child: SizedBox(
                height: 48,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: ht('hCardPreviewPrevious'),
                      style: IconButton.styleFrom(
                        minimumSize: const Size.square(48),
                      ),
                      onPressed: !_pagerReady || _page == 0
                          ? null
                          : () => _movePage(-1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Flexible(
                      child: Semantics(
                        liveRegion: true,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('${_page + 1} / ${_work.assets.length}'),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: ht('hCardPreviewNext'),
                      style: IconButton.styleFrom(
                        minimumSize: const Size.square(48),
                      ),
                      onPressed:
                          !_pagerReady || _page + 1 == _work.assets.length
                          ? null
                          : () => _movePage(1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _mediaBox(Widget child, Size size) => widget.fillCard
      ? SizedBox.expand(key: const Key('card-preview-media'), child: child)
      : Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(WowDesignTokens.sheetRadius),
            child: SizedBox(
              key: const Key('card-preview-media'),
              width: size.width,
              height: size.height,
              child: child,
            ),
          ),
        );

  Widget _content(Size imageSize, BoxFit fit) {
    if (_loadingDetail) {
      final loading = _frame(
        Stack(
          fit: StackFit.expand,
          children: [
            _pending(fit: fit),
            if (!widget.fillCard) const GalleryProgress(),
          ],
        ),
        fit: fit,
      );
      return fit == BoxFit.cover ? _mediaBox(loading, imageSize) : loading;
    }
    if (_detailFailed) {
      final failure = _failure(
        _error!,
        retry: () {
          setState(() {
            _detailFailed = false;
            _loadingDetail = true;
            _error = null;
          });
          unawaited(_load());
        },
      );
      final failed = _frame(
        Stack(
          fit: StackFit.expand,
          children: [
            _pending(fit: fit),
            failure,
          ],
        ),
        fit: fit,
      );
      return fit == BoxFit.cover ? _mediaBox(failed, imageSize) : failed;
    }
    if (_confirmDetail) {
      return Center(
        child: TextButton.icon(
          onPressed: () {
            setState(() => _confirmDetail = false);
            session._obscured = false;
            unawaited(_prepareVideo());
          },
          icon: const Icon(Icons.visibility_off_outlined),
          label: Text(ht('hTapToReveal6', [_work.rating ?? ''])),
        ),
      );
    }
    if (_work.assets.isEmpty) {
      return _error == null
          ? _placeholder(ht('hCardPreviewNoMedia'))
          : _failure(
              _error!,
              retry: () {
                setState(() => _error = null);
                unawaited(_load());
              },
            );
    }
    if (widget.fillCard) {
      return _mediaBox(
        _frame(_media(_work.assets[_page]), page: _page, fit: fit),
        imageSize,
      );
    }
    return PageView.builder(
      controller: _pages,
      itemCount: _work.assets.length,
      onPageChanged: _changePage,
      itemBuilder: (_, index) => index == _page
          ? KeyedSubtree(
              key: ValueKey([_work.ref, index, _image].join(':')),
              child: _mediaBox(
                _frame(_media(_work.assets[index]), page: index, fit: fit),
                imageSize,
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_routeStatus);
    unawaited(_release());
    _pages.dispose();
    super.dispose();
  }
}
