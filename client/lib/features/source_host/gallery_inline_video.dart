import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/network/system_proxy.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_runtime.dart';
import '../../core/host_strings.dart';
import 'gallery_video.dart';
import 'gallery_viewer.dart';
import 'gallery_episode_picker.dart';
import 'gallery_fullscreen.dart';
import 'source_widgets.dart';
import 'primary_navigation.dart';
import 'video_save_sheet.dart';
import '../../shared/widgets/wow_toast.dart';

final _coordinators = Expando<_InlineVideos>();

/// The existing authorized player, selected by viewport rather than list build.
/// Fullscreen keeps the same engine and transport; inactive cards own no engine.
class GalleryInlineVideo extends StatefulWidget {
  static Future<void> visitCreator(
    SourceRegistry registry,
    WorkRef work,
    Future<void> Function() navigate,
  ) {
    for (final item
        in _coordinators[registry]?._items ?? <_GalleryInlineVideoState>{}) {
      if (item.widget.videoDetail &&
          item._selected &&
          item._current &&
          item._route?.isCurrent == true &&
          item.widget.work.instanceId == work.instanceId &&
          item.widget.work.id == work.id) {
        return item._handle.visitCreator(
          navigate,
          reselect: (play) {
            if (!item._current || item.measure() == null) return;
            if (play) {
              item._play();
            } else {
              // Restore controls without issuing a new play command.
              item._videos.manual = item;
              item._videos.update();
            }
          },
        );
      }
    }
    return navigate();
  }

  static void playDetail(
    SourceRegistry registry,
    WorkRef work,
    String assetId,
  ) {
    for (final item
        in _coordinators[registry]?._items ?? <_GalleryInlineVideoState>{}) {
      if (item.widget.pinnedDetail &&
          item._current &&
          item._route?.isCurrent != false &&
          item.widget.work.instanceId == work.instanceId &&
          item.widget.work.id == work.id &&
          SourceMediaItem.fromJson(item.widget.asset).id == assetId) {
        item._play();
        return;
      }
    }
  }

  /// Only the live detail video for the selected asset can accept this seek.
  static void seekComment(
    SourceRegistry registry,
    WorkRef work,
    String assetId,
    Duration position,
  ) {
    for (final item
        in _coordinators[registry]?._items ?? <_GalleryInlineVideoState>{}) {
      if (item.widget.commentSeekEnabled &&
          item._current &&
          item._route?.isCurrent != false &&
          item.widget.work.instanceId == work.instanceId &&
          item.widget.work.id == work.id &&
          SourceMediaItem.fromJson(item.widget.asset).id == assetId) {
        if (!item._handle.requestCommentSeek(
          position,
          current: () => item._current && item._route?.isCurrent != false,
        )) {
          item._play();
        }
        return;
      }
    }
  }

  static GalleryVideoHandoff? capture(
    SourceRegistry registry,
    SourceWork work,
    String assetId,
  ) {
    for (final item
        in _coordinators[registry]?._items ?? <_GalleryInlineVideoState>{}) {
      if (item._current &&
          item._selected &&
          item.widget.work.instanceId == work.instanceId &&
          item.widget.work.id == work.id &&
          SourceMediaItem.fromJson(item.widget.asset).id == assetId) {
        return item._handle.capture();
      }
    }
    return null;
  }

  const GalleryInlineVideo(
    this.registry,
    this.work,
    this.asset, {
    this.autoPlay = false,
    this.active = true,
    this.compact = false,
    this.showPosterPlayControl = true,
    this.showPosterDuration = true,
    this.commentSeekEnabled = false,
    this.pinnedDetail = false,
    this.videoDetail = false,
    this.onOpenFeed,
    this.onPlayingChanged,
    this.onControlsChanged,
    this.onAspectRatio,
    this.deferThumbnailUntilVisible = false,
    this.onSelected,
    this.claimStart,
    this.onCompleted,
    this.continuation,
    this.onFullscreenPartReturned,
    this.episodeDirectory,
    this.onFullscreenEpisodeReturned,
    this.detailSaveTargets = const [],
    this.loadedDetail,
    this.posterPlaceholder,
    this.onPosterImageResult,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final SourceWork? loadedDetail;
  final Widget? posterPlaceholder;
  final ValueChanged<Object?>? onPosterImageResult;
  final Map<String, dynamic> asset;
  final bool autoPlay, active, compact;
  final bool showPosterPlayControl;
  final bool showPosterDuration;
  final bool commentSeekEnabled;
  final bool pinnedDetail;
  final bool videoDetail;
  final VoidCallback? onOpenFeed;
  final ValueChanged<bool>? onPlayingChanged, onControlsChanged;
  final ValueChanged<double>? onAspectRatio;
  final bool deferThumbnailUntilVisible;
  final VoidCallback? onSelected;
  final bool Function()? claimStart;
  final ValueChanged<GalleryVideoContinuation>? onCompleted;
  final GalleryVideoContinuation? continuation;
  final void Function(SourceWork, String)? onFullscreenPartReturned;

  /// The detail owns the session-bound catalog and updates its route only
  /// after a full-screen episode change has finished and the viewer exits.
  final GalleryEpisodeDirectory? episodeDirectory;
  final void Function(SourceWork, String)? onFullscreenEpisodeReturned;
  final List<SourceVideoSaveTarget> detailSaveTargets;

  @override
  State<GalleryInlineVideo> createState() => _GalleryInlineVideoState();
}

class _GalleryInlineVideoState extends State<GalleryInlineVideo>
    with WidgetsBindingObserver {
  late final _InlineVideos _videos;
  late final String _context, _proxy;
  late final GalleryVideoHandle _handle;
  GalleryVideoHandoff? _handoff;
  ModalRoute<dynamic>? _route;
  bool _ticking = true, _selected = false, _engaged = false;
  bool _rootInteractive = true;
  bool _requested = false, _fullscreen = false;
  bool _awaitingHandoffFrame = false;
  bool _popup = false;
  bool _thumbnailVisible = false;
  int _playRequest = 0;
  PluginCancellation? _fullscreenRead;
  bool _openingFullscreen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _context = widget.registry.browseSessionContext(widget.work.instanceId);
    _proxy = SystemProxyManager.instance.contextKey;
    _videos = _coordinators[widget.registry] ??= _InlineVideos();
    _handle = GalleryVideoHandle(
      restore: () {
        if (_requested && measure() != null) _videos.manual = this;
        _videos.update();
        return _selected;
      },
    );
    _videos.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final available = _pageAvailable;
    _ticking = TickerMode.valuesOf(context).enabled;
    final page = PrimaryPageScope.maybeOf(context);
    _rootInteractive = page == null || (page.selected && page.interactive);
    _route = ModalRoute.of(context);
    final handoff = GalleryVideoHandoffScope.of(context);
    if (_handoff == null &&
        handoff?.matches(widget.registry, widget.work, widget.asset) == true) {
      _handoff = handoff;
      _engaged = true;
      _awaitingHandoffFrame = true;
      _videos.manual = this;
    }
    if (available != _pageAvailable) {
      if (!_pageAvailable && !_fullscreen) {
        _fullscreenRead?.cancel(reason: PluginCancellationReason.offscreen);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _videos.update();
      });
    }
  }

  bool get _validContext =>
      mounted &&
      widget.registry.browseSessionContext(widget.work.instanceId) ==
          _context &&
      SystemProxyManager.instance.contextKey == _proxy;

  bool get _pageAvailable =>
      (_rootInteractive && _ticking) ||
      _fullscreen ||
      _handoff?.returning == true;

  bool get _current => _validContext && widget.active && _pageAvailable;

  bool get _hasPendingHandoff =>
      _awaitingHandoffFrame &&
      _validContext &&
      widget.active &&
      _route?.isActive != false &&
      _handoff?.matches(widget.registry, widget.work, widget.asset) == true;

  void _revealThumbnailWhenVisible() {
    if (widget.deferThumbnailUntilVisible &&
        !_thumbnailVisible &&
        !_engaged &&
        measure(requireActive: false) != null) {
      setState(() => _thumbnailVisible = true);
    }
  }

  ({double fraction, double distance})? measure({bool requireActive = true}) {
    if (_validContext && widget.active && _handle.inSystemWindow) {
      return (fraction: 1, distance: -1);
    }
    if (!_validContext ||
        !_pageAvailable ||
        (requireActive && !widget.active) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return null;
    }
    if (_fullscreen) return (fraction: 1, distance: -1);
    if (_handoff?.returning == true) return (fraction: 1, distance: -1);
    if (!_ticking) return null;
    if (_popup) return (fraction: 1, distance: -1);
    if (_route?.isCurrent == false) return null;
    // A collapsed detail header still owns the paused texture and transport.
    if (widget.pinnedDetail) return (fraction: 1, distance: 0);
    final box = context.findRenderObject();
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        box.size.isEmpty) {
      return null;
    }
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    if (!rect.isFinite || rect.isEmpty) return null;
    final screen = MediaQuery.sizeOf(context);
    Rect viewport = Offset.zero & screen;
    var capacityWidth = math.min(rect.width, screen.width);
    var capacityHeight = math.min(rect.height, screen.height);
    RenderObject child = box;
    for (
      RenderObject? parent = box.parent;
      parent != null;
      parent = parent.parent
    ) {
      Rect? clip = parent.describeApproximatePaintClip(child);
      if (parent is RenderAbstractViewport && parent is RenderBox) {
        final viewportBox = parent as RenderBox;
        if (!viewportBox.hasSize) return null;
        clip ??= Offset.zero & viewportBox.size;
      }
      if (clip != null) {
        final bounds = MatrixUtils.transformRect(
          parent.getTransformTo(null),
          clip,
        );
        if (!bounds.isFinite || bounds.isEmpty) return null;
        viewport = viewport.intersect(bounds);
        // A card's PageView moves with it. Its screen-clipped remnant must
        // not become the denominator and make a sliver look fully visible.
        capacityWidth = math.min(capacityWidth, bounds.width);
        capacityHeight = math.min(capacityHeight, bounds.height);
      }
      child = parent;
    }
    final visible = rect.intersect(viewport);
    if (visible.isEmpty || viewport.isEmpty) return null;
    final area = capacityWidth * capacityHeight;
    if (area <= 0 || !area.isFinite) return null;
    return (
      fraction: visible.width * visible.height / area,
      distance: (visible.center - viewport.center).distance,
    );
  }

  void select(bool value) {
    if (!mounted) return;
    if (_awaitingHandoffFrame &&
        (_selected || value) &&
        _handle.handoffStartupSettled) {
      _awaitingHandoffFrame = false;
    }
    if (_selected == value) return;
    setState(() {
      _selected = value;
      _engaged |= value;
    });
  }

  void _play() {
    if (!_validContext) return;
    if (!widget.active && widget.onSelected != null) {
      widget.onSelected!();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_current) _play();
      });
      return;
    }
    if (!_current) return;
    setState(() {
      _requested = true;
      _playRequest++;
    });
    _videos.manual = this;
    _videos.update();
  }

  bool _acceptPendingPlay() {
    final continuation = widget.continuation;
    final claimed =
        widget.claimStart?.call() == true ||
        continuation?.claimEntry(
              widget.registry,
              widget.work,
              SourceMediaItem.fromJson(widget.asset).id,
            ) ==
            true;
    if (!claimed) return false;
    setState(() {
      _requested = true;
      _playRequest++;
    });
    return true;
  }

  bool get _hasEpisodes =>
      widget.onFullscreenEpisodeReturned != null &&
      (widget.episodeDirectory
                  ?.visibleFor(widget.registry, widget.work.ref)
                  .length ??
              0) >
          1;

  bool get _hasParts {
    try {
      return (widget.work.playbackSequence?.assetIds.length ?? 0) > 1;
    } on FormatException {
      return false;
    }
  }

  Future<void> _fullParts(double ratio) async {
    if (!_current || !_selected || _fullscreen || _openingFullscreen) {
      return;
    }
    final read = _fullscreenRead = PluginCancellation();
    final instanceId = widget.work.instanceId, workId = widget.work.id;
    final assetId = SourceMediaItem.fromJson(widget.asset).id;
    GalleryVideoHandoff? loan;
    MaterialPageRoute<void>? route;
    ({SourceWork work, String assetId})? returned;
    var enteredFullscreen = false;
    _openingFullscreen = true;
    void check() {
      read.check();
      if (!_current ||
          !_selected ||
          !_rootInteractive ||
          !_ticking ||
          widget.work.instanceId != instanceId ||
          widget.work.id != workId ||
          SourceMediaItem.fromJson(widget.asset).id != assetId ||
          // A visible fullscreen button expresses explicit intent. The
          // autoplay fraction would cancel valid taps on clipped players.
          (!_fullscreen && measure() == null) ||
          _route?.isCurrent == false ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        throw const PluginExecutionException('请求已取消', code: 'cancelled');
      }
    }

    try {
      var work = SourceWork.fromJson(
        widget.work.instanceId,
        await widget.registry.call(widget.work.instanceId, 'getWork', {
          'id': widget.work.id,
        }, cancellation: read),
      );
      check();
      if (!work.mediaComplete) work = await widget.registry.completeMedia(work);
      check();
      final index = work.assets.indexWhere(
        (asset) => '${asset['id']}' == assetId,
      );
      if (work.id != widget.work.id || index < 0) {
        throw PluginExecutionException(
          ht('rSourceOrAccountChangedReopenTheVideo264'),
          code: 'auth_changed',
        );
      }
      _fullscreen = true;
      enteredFullscreen = true;
      _videos.update();
      await setVideoFullscreen(true, aspectRatio: ratio);
      check();
      // Capture immediately before mounting. A loan deliberately expires at
      // the next frame when no destination has mounted it.
      loan = _handle.capture(forFullscreen: true);
      if (loan == null) return;
      loan.acceptDetail(work);
      if (!loan.matches(widget.registry, work, work.assets[index])) return;
      if (!mounted) return;
      final directory = widget.episodeDirectory;
      // Keep one full-screen route. Each series entry owns a fresh viewer;
      // the opening asset's loan must never be attached to another work.
      var current = work;
      var initial = index;
      var changedEpisode = false;
      final registry = widget.registry;
      route = MaterialPageRoute<void>(
        builder: (_) => StatefulBuilder(
          builder: (viewerContext, update) => SourceMediaViewer(
            registry,
            current,
            initial,
            key: ValueKey((current.instanceId, current.id)),
            applyBookmark: false,
            videoHandoff: changedEpisode ? null : loan,
            initialVideoFullscreen: true,
            autoPlayVideo: changedEpisode,
            episodeDirectory: directory,
            onEpisode: directory == null
                ? null
                : (choice) {
                    if (!_current ||
                        !viewerContext.mounted ||
                        ModalRoute.of(viewerContext)?.isCurrent != true ||
                        !directory.canOpen(registry, choice.work.ref)) {
                      return;
                    }
                    loan?.retireForPartChange();
                    update(() {
                      changedEpisode = true;
                      current = choice.work;
                      initial = choice.index;
                      returned = null;
                    });
                  },
            onVideoExit: (closed, id) {
              if (identical(closed, current)) {
                returned = (work: closed, assetId: id);
              }
            },
          ),
        ),
      );
      await Navigator.of(context).push<void>(route);
      await route.completed;
      if (_validContext && returned != null) {
        if (changedEpisode) {
          widget.onFullscreenEpisodeReturned?.call(
            returned!.work,
            returned!.assetId,
          );
        } else if (returned!.assetId != assetId) {
          widget.onFullscreenPartReturned?.call(
            returned!.work,
            returned!.assetId,
          );
        }
      }
    } catch (error) {
      final cancelled =
          error is PluginExecutionException && error.code == 'cancelled';
      if (mounted && _validContext && !cancelled) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      loan?.close();
      if (enteredFullscreen) await setVideoFullscreen(false);
      read.cancel(reason: PluginCancellationReason.disposed);
      if (identical(_fullscreenRead, read)) _fullscreenRead = null;
      _fullscreen = false;
      _openingFullscreen = false;
      if (mounted) _videos.update();
    }
  }

  @override
  void didUpdateWidget(GalleryInlineVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.work.instanceId != widget.work.instanceId ||
        oldWidget.work.id != widget.work.id ||
        SourceMediaItem.fromJson(oldWidget.asset).id !=
            SourceMediaItem.fromJson(widget.asset).id ||
        oldWidget.active && !widget.active) {
      _fullscreenRead?.cancel(
        reason: PluginCancellationReason.selectionChanged,
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _fullscreenRead?.cancel(reason: PluginCancellationReason.background);
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final media = SourceMediaItem.fromJson(widget.asset);
    final w = media.width ?? 0, h = media.height ?? 0;
    final posterIsPlayTarget = !_engaged && !widget.showPosterPlayControl;
    return AspectRatio(
      aspectRatio: w > 0 && h > 0 ? w / h : 16 / 9,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        button: posterIsPlayTarget,
        label: posterIsPlayTarget
            ? ht(media.loop ? 'hPlayLoopingAnimation80' : 'hPlayVideo78')
            : null,
        onTap: posterIsPlayTarget ? _play : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: posterIsPlayTarget,
          onTap: !_selected || posterIsPlayTarget ? _play : null,
          child: !_engaged
              ? withDetailVideoSaveMenu(
                  GalleryVideoPoster(
                    widget.registry,
                    widget.work,
                    widget.asset,
                    onPlay: _play,
                    showPlayControl: widget.showPosterPlayControl,
                    showDuration: widget.showPosterDuration,
                    loadingPlaceholder: widget.posterPlaceholder,
                    onImageResult: widget.onPosterImageResult,
                    showThumbnail:
                        !widget.deferThumbnailUntilVisible || _thumbnailVisible,
                  ),
                  widget.detailSaveTargets,
                  () {
                    if (_current && _route?.isCurrent != false) {
                      unawaited(
                        showSourceVideoSave(
                          context,
                          widget.registry,
                          widget.detailSaveTargets,
                        ),
                      );
                    }
                  },
                )
              : GalleryVideo(
                  key: const ValueKey('inline-video-player'),
                  widget.registry,
                  widget.work,
                  widget.asset,
                  loadedDetail: widget.loadedDetail,
                  posterPlaceholder: widget.posterPlaceholder,
                  showPosterDuration: widget.showPosterDuration,
                  onPosterImageResult: widget.onPosterImageResult,
                  active: _selected && _pageAvailable,
                  autoPlay: widget.autoPlay || _requested,
                  startMuted: widget.autoPlay,
                  compact: widget.compact,
                  detailControls: widget.videoDetail,
                  episodeDirectory: widget.episodeDirectory,
                  onOpenFeed: widget.onOpenFeed,
                  onPlayingChanged: widget.onPlayingChanged,
                  onControlsChanged: widget.onControlsChanged,
                  onAspectRatio: widget.onAspectRatio,
                  detailSaveTargets: widget.detailSaveTargets,
                  playRequest: _playRequest,
                  onPlayRequested: _play,
                  continuation: widget.continuation,
                  onCompleted: (preferences) {
                    if (_current && _selected) {
                      widget.onCompleted?.call(preferences);
                    }
                  },
                  handle: _handle,
                  handoff: _handoff,
                  onFullscreen: _hasParts || _hasEpisodes
                      ? (ratio) => unawaited(_fullParts(ratio))
                      : null,
                  onPopupChanged: (value) {
                    _popup = value;
                    _videos.update();
                  },
                  onFullscreenChanged: (value) {
                    _fullscreen = value;
                    _videos.update();
                  },
                ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _fullscreenRead?.cancel(reason: PluginCancellationReason.disposed);
    WidgetsBinding.instance.removeObserver(this);
    _videos.remove(this);
    super.dispose();
  }
}

/// One lightweight viewport check for the registry, only while video cards exist.
/// Arbitration happens before preparing any native player or resolving media.
class _InlineVideos {
  final _items = <_GalleryInlineVideoState>{};
  Timer? _watch;
  _GalleryInlineVideoState? manual;

  void add(_GalleryInlineVideoState item) {
    _items.add(item);
    _watch ??= Timer.periodic(
      const Duration(milliseconds: 150),
      (_) => update(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => update());
  }

  void remove(_GalleryInlineVideoState item) {
    _items.remove(item);
    if (manual == item) manual = null;
    if (_items.isEmpty) {
      _watch?.cancel();
      _watch = null;
    }
  }

  void update() {
    _GalleryInlineVideoState? selected;
    double best = double.infinity;
    for (final item in _items) {
      final visibility = item.measure();
      if (visibility == null) {
        if (manual == item) manual = null;
        continue;
      }
      if (visibility.fraction >= .6 && item._acceptPendingPlay()) {
        manual = item;
      } else if (manual == null && item._hasPendingHandoff) {
        // A layout or route change can interrupt visibility more than once
        // while detail is still preparing. Resume the same validated loan.
        manual = item;
      }
      if (item._fullscreen ||
          item._popup ||
          item._handle.inSystemWindow ||
          manual == item) {
        selected = item;
        break;
      }
      if (item.widget.autoPlay &&
          !SourceMediaItem.fromJson(item.widget.asset).hasFormatCatalog &&
          visibility.fraction >= .6 &&
          visibility.distance < best) {
        selected = item;
        best = visibility.distance;
      }
    }
    for (final item in _items.toList()) {
      item._revealThumbnailWhenVisible();
      item.select(item == selected);
    }
  }
}
