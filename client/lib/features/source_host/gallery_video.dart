import 'package:wowgallery/plugins/source_media_policy.dart';
import 'settings_metadata.dart';
import '../../plugins/playback_capabilities.dart';
import '../../core/host_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, kIsWeb;
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/device_media_formats.dart';
import '../../plugins/video_playback.dart';
import '../../plugins/video_playback_trace.dart';
import '../../plugins/video_state.dart';
import '../../plugins/playback_plan.dart';
import 'gallery_episode_picker.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_selection_bar.dart' show workSelectionBarDepth;
import '../../plugins/plugin_runtime.dart';
import '../../plugins/playback_session.dart';
import '../../core/network/system_proxy.dart';
import 'source_widgets.dart';
import 'gallery_fullscreen.dart';
import 'gallery_detail_preview.dart';
import 'gallery_danmaku.dart';
import 'gallery_community_segments.dart';
import 'gallery_subtitles.dart';
import 'video_player_controls.dart';
import '../../shared/widgets/gallery_panels.dart';
import 'media_format_picker.dart';
import 'gallery_playback_defaults.dart';
import 'video_save_sheet.dart';
import '../wowpaper/wallpaper_action.dart';
import '../wowpaper/wallpaper_local_media.dart';
import '../wowpaper/wallpaper_queue_screen.dart';
import '../../shared/widgets/wow_toast.dart';
export 'video_player_controls.dart' show videoTime;

part 'gallery_video_handoff.dart';
part 'gallery_video_formats.dart';
part 'gallery_playback_windows.dart';
part 'gallery_listening.dart';
part 'gallery_listening_panels.dart';

// One foreground player shares its overlay choice across parts and routes of
// the same work, scoped to its current source context.
final _enabledDanmaku = Expando<(String, String, String)>();
final _disabledDanmaku = Expando<(String, String, String)>();
final _enabledCommunitySegments = Expando<(String, String, String)>();
final _disabledCommunitySegments = Expando<(String, String, String)>();

Future<bool> _isMeteredVideoNetwork() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    return await const MethodChannel(
          'io.wowgallery.wowgallery/network',
        ).invokeMethod<bool>('isUnmeteredNetwork') ==
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

final _selectedSubtitles =
    Expando<
      ({
        (String, String, String) scope,
        String assetId,
        SubtitleTrack track,
        int revision,
      })
    >();

bool galleryVideoAvailable(
  SourceRegistry registry,
  Map<String, dynamic> asset,
) {
  final media = SourceMediaItem.fromJson(asset);
  return media.kind == SourceMediaKind.video &&
      (media.playableVariants.isNotEmpty || media.hasFormatCatalog);
}

/// Covers do not allocate a native player or resolve the video file.
class GalleryVideoPoster extends StatelessWidget {
  const GalleryVideoPoster(
    this.registry,
    this.work,
    this.asset, {
    required this.onPlay,
    this.showPlayControl = true,
    this.cinema = false,
    this.showThumbnail = true,
    this.showDuration = true,
    this.loadingPlaceholder,
    this.onImageResult,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final Map<String, dynamic> asset;
  final VoidCallback onPlay;
  final bool showPlayControl, cinema;
  final bool showThumbnail;
  final bool showDuration;
  final Widget? loadingPlaceholder;
  final ValueChanged<Object?>? onImageResult;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final media = SourceMediaItem.fromJson(asset),
        hint = sourceThumbnailHint(asset);
    final width = media.width, height = media.height;
    return AspectRatio(
      aspectRatio: width != null && height != null && width > 0 && height > 0
          ? width / height
          : 16 / 9,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: cinema
                ? Colors.black
                : Theme.of(context).colorScheme.surfaceContainerHighest,
          ),
          if (showThumbnail && hint != null)
            SourceImage(
              registry: registry,
              ref: AssetRef(work.ref, media.id, quality: 'thumbnail'),
              asset: {'thumbnailResource': hint},
              fadeSlowThumbnail: loadingPlaceholder == null && showPlayControl,
              loadingPlaceholder:
                  loadingPlaceholder ??
                  (cinema ? const SizedBox.shrink() : null),
              failure: cinema ? const SizedBox.shrink() : null,
              onImageResult: onImageResult,
            )
          else if (loadingPlaceholder != null)
            loadingPlaceholder!,
          if (showPlayControl)
            Center(
              child: IconButton.filled(
                tooltip: media.loop
                    ? ht('hPlayLoopingAnimation80')
                    : ht('hPlayVideo78'),
                iconSize: 40,
                icon: const Icon(Icons.play_arrow),
                onPressed: onPlay,
              ),
            ),
          if (!cinema &&
              showDuration &&
              media.durationMs != null &&
              media.durationMs! > 0)
            Positioned(
              bottom: 8,
              right: 8,
              child: ColoredBox(
                color: Colors.black87,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text(
                    videoTime(
                      Duration(milliseconds: media.durationMs!.toInt()),
                    ),
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

final _galleryVideoPools = Expando<VideoPlaybackPool>();

/// Card previews and full playback must arbitrate the same foreground engine.
VideoPlaybackPool galleryVideoPool(SourceRegistry registry) =>
    _galleryVideoPools[registry] ??= VideoPlaybackPool();

/// Use the actual subtitle box including the animated control inset. Empty
/// cues release the entire canvas without remounting the timeline reader.
class _VideoOverlayLayout extends MultiChildLayoutDelegate {
  _VideoOverlayLayout(this.avoidSubtitles);
  final bool avoidSubtitles;

  @override
  void performLayout(Size size) {
    var available = size.height;
    if (hasChild('subtitles')) {
      final captions = layoutChild('subtitles', BoxConstraints.loose(size));
      final top = size.height - captions.height;
      positionChild(
        'subtitles',
        Offset((size.width - captions.width) / 2, top),
      );
      if (avoidSubtitles) available = top;
    }
    if (hasChild('comments')) {
      layoutChild(
        'comments',
        BoxConstraints.tight(Size(size.width, available)),
      );
      positionChild('comments', Offset.zero);
    }
  }

  @override
  bool shouldRelayout(_VideoOverlayLayout oldDelegate) =>
      oldDelegate.avoidSubtitles != avoidSubtitles;
}

class _VideoPlatform {
  static const channel = MethodChannel('io.wowgallery.wowgallery/video');
  static VideoPlaybackController? active;
  static bool installed = false;
  static _Listening? listening;
  static Future<bool> focus(VideoPlaybackController controller) async {
    if (!installed) {
      installed = true;
      channel.setMethodCallHandler((call) async {
        if (call.method == 'transport') {
          await listening?.transport(call.arguments as Map);
        }
        if (call.method == 'pause') {
          listening?.interrupt();
          await active?.pause(reason: VideoStopReason.platformPause);
        }
      });
    }
    final session = listening;
    if (session != null &&
        session.player == controller &&
        !await session.checkTime()) {
      return false;
    }
    active = controller;
    try {
      return await channel.invokeMethod<bool>('focus') ?? false;
    } on MissingPluginException {
      return true;
    }
  }

  static void playing(VideoPlaybackController controller, bool playing) {
    if (active != controller) return;
    unawaited(
      channel.invokeMethod<void>('playing', playing).catchError((Object _) {}),
    );
  }
}

/// Carries current sound and speed once to the authorized next part.
class GalleryVideoContinuation {
  GalleryVideoContinuation._(
    this._registry,
    SourceWork work,
    String currentAssetId,
    this.muted,
    this.volume,
    this.speed, {
    SourceMediaSelection? selection,
    String? target,
  }) : _context = _registry.browseSessionContext(work.instanceId),
       _previousAssetId = currentAssetId,
       _videoFormat = selection?.video,
       _audioFormat = selection?.audio,
       _proxy = SystemProxyManager.instance.contextKey {
    try {
      final sequence = work.playbackSequence;
      if (sequence?.autoAdvance == true) {
        _next = target == null
            ? sequence!.nextAsset(currentAssetId)
            : sequence!.assetIds.contains(currentAssetId) &&
                  sequence.assetIds.contains(target)
            ? AssetRef(work.ref, target)
            : null;
        _order = sequence.assetIds;
        _stableFormatIds = sequence.stableFormatIds;
      }
    } on FormatException {
      // Invalid ordering cannot authorize an automatic playback entry.
    }
  }
  final SourceRegistry _registry;
  final String _context, _proxy, _previousAssetId;
  AssetRef? _next;
  AssetRef? get next => _next;
  List<String> _order = const [];
  final SourceMediaFormat? _videoFormat, _audioFormat;
  bool _stableFormatIds = false, _formatsRejected = false;
  final bool muted;
  final double volume, speed;
  bool _consumed = false, _entryClaimed = false;

  bool matches(SourceRegistry registry, SourceWork work, String assetId) {
    if (_consumed ||
        !identical(registry, _registry) ||
        _next?.work.instanceId != work.instanceId ||
        _next?.work.id != work.id ||
        _next?.id != assetId ||
        registry.browseSessionContext(work.instanceId) != _context ||
        SystemProxyManager.instance.contextKey != _proxy) {
      return false;
    }
    try {
      final sequence = work.playbackSequence;
      return sequence?.autoAdvance == true &&
          sequence!.assetIds.contains(_previousAssetId) &&
          sequence.assetIds.length == _order.length &&
          sequence.assetIds.indexed.every((row) => _order[row.$1] == row.$2);
    } on FormatException {
      return false;
    }
  }

  /// Claims automatic entry once, even if its picker is dismissed or remounted.
  /// The chosen player's sound preferences are consumed separately.
  bool claimEntry(SourceRegistry registry, SourceWork work, String assetId) {
    if (_entryClaimed || !matches(registry, work, assetId)) return false;
    _entryClaimed = true;
    return true;
  }

  bool _canRestoreFormats(SourceWork work) {
    try {
      return _stableFormatIds &&
          !_formatsRejected &&
          _videoFormat != null &&
          work.playbackSequence?.stableFormatIds == true;
    } on FormatException {
      return false;
    }
  }

  SourceMediaSelection? _rebindFormats(SourceMediaCatalog catalog) {
    bool sameGrade(SourceMediaFormat current, SourceMediaFormat previous) =>
        current.id == previous.id &&
        current.kind == previous.kind &&
        current.profileId == previous.profileId &&
        current.mimeType == previous.mimeType &&
        current.codecs == previous.codecs &&
        current.hdrType == previous.hdrType &&
        current.sampleRate == previous.sampleRate &&
        current.channels == previous.channels;
    final video = catalog.videoFormats
        .where((format) => sameGrade(format, _videoFormat!))
        .singleOrNull;
    final audio = _audioFormat == null
        ? null
        : catalog.audioFormats
              .where((format) => sameGrade(format, _audioFormat))
              .singleOrNull;
    if (video == null || _audioFormat != null && audio == null) return null;
    try {
      return SourceMediaSelection.choose(
        catalog,
        videoId: video.id,
        audioId: audio?.id,
      );
    } on FormatException {
      return null;
    }
  }

  GalleryVideoContinuation? _take(
    SourceRegistry registry,
    SourceWork work,
    String assetId,
  ) {
    if (!matches(registry, work, assetId)) return null;
    _consumed = true;
    return this;
  }
}

class GalleryVideo extends StatefulWidget {
  const GalleryVideo(
    this.registry,
    this.work,
    this.asset, {
    required this.active,
    this.onSave,
    this.onControlsChanged,
    this.onPlayingChanged,
    this.onAspectRatio,
    this.onClose,
    this.onFullscreen,
    this.onFullscreenChanged,
    this.onPopupChanged,
    this.episodeDirectory,
    this.flow,
    this.flowActions,
    this.onComments,
    this.onLike,
    this.onDetails,
    this.creator,
    this.avatar,
    this.onCreator,
    this.onOpenFeed,
    this.autoPlay = false,
    this.startMuted = false,
    this.playRequest = 0,
    this.onPlayRequested,
    this.onCompleted,
    this.continuation,
    this.fullscreen = false,
    this.compact = false,
    this.detailControls = false,
    this.pageLabel,
    this.onHorizontalSwipe,
    this.onEpisodes,
    this.handle,
    this.handoff,
    this.initialVariantId,
    this.detailSaveTargets = const [],
    this.loadedDetail,
    this.posterPlaceholder,
    this.showPosterDuration = true,
    this.onPosterImageResult,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final SourceWork? loadedDetail;
  final Widget? posterPlaceholder;
  final bool showPosterDuration;
  final ValueChanged<Object?>? onPosterImageResult;
  final Map<String, dynamic> asset;
  final bool active;
  final ValueChanged<bool>? onControlsChanged;
  final ValueChanged<bool>? onPlayingChanged;
  final ValueChanged<double>? onAspectRatio;
  final Future<void> Function(String?)? onSave;
  final VoidCallback? onClose;
  final ValueChanged<double>? onFullscreen;
  final ValueChanged<bool>? onFullscreenChanged;
  final ValueChanged<bool>? onPopupChanged;
  final GalleryEpisodeDirectory? episodeDirectory;
  final VideoFlowChrome? flow;
  final Widget? flowActions;
  final VoidCallback? onComments, onLike, onDetails, onCreator, onOpenFeed;
  final String? creator;
  final Widget? avatar;
  final bool autoPlay, startMuted;
  final int playRequest;
  final VoidCallback? onPlayRequested;
  final ValueChanged<GalleryVideoContinuation>? onCompleted;
  final GalleryVideoContinuation? continuation;
  final bool fullscreen, compact, detailControls;
  final String? pageLabel;
  final ValueChanged<int>? onHorizontalSwipe;

  /// The viewer resolves only visible episodes for its current work and session.
  final Future<void> Function()? onEpisodes;
  final GalleryVideoHandle? handle;
  final GalleryVideoHandoff? handoff;
  final String? initialVariantId;
  final List<SourceVideoSaveTarget> detailSaveTargets;
  @override
  State<GalleryVideo> createState() => _GalleryVideoState();
}

class _GalleryVideoState extends State<GalleryVideo>
    with WidgetsBindingObserver {
  final _inlinePosterKey = GlobalKey();
  final _fullscreenPosterKey = GlobalKey();
  final _windowVideoKey = GlobalKey();
  final _overlayRevision = ValueNotifier<int>(0);
  late DanmakuPreferences _danmakuPrefs;
  bool _controlsVisible = true;
  List<CommunitySegmentMarker> _timelineSegments = const [];
  _GalleryPlaybackWindowsState? _windows;
  VideoPlaybackController? _player;
  Timer? _visibility;
  bool _isFullscreen = false, _popupVisible = false;
  bool get _fullscreen => _isFullscreen;
  bool get _controlsPopup => _popupVisible;
  set _fullscreen(bool value) {
    _isFullscreen = value;
    if (!value) _resumeCompletion();
  }

  set _controlsPopup(bool value) {
    _popupVisible = value;
    if (!value) _resumeCompletion();
  }

  void _resumeCompletion() {
    if (_completionSent) {
      scheduleMicrotask(() {
        if (mounted) _windows?.listening.resumeCompletion(this);
      });
    }
  }

  bool _userPaused = false, _activated = false;
  bool _explicitPlay = false;
  bool _completionSent = false;
  bool _continuationAutoPlay = false;
  bool? _lastReportedPlaying;
  bool _preserveOnActivation = false;
  double? _reportedRatio;
  bool _manual = false;
  bool? _allowListening;
  bool get _eligible =>
      widget.detailControls &&
      !SourceMediaItem.fromJson(widget.asset).loop &&
      _selection?.catalog.hasAudio != false &&
      SourceMediaItem.fromJson(widget.asset).hasAudio != false;
  void _intent(bool play) {
    _userPaused = !play;
    if (play) {
      _manual = true;
      _player?.manualPlayback = true;
    } else {
      _windows?.listening.interrupt(_player);
    }
  }

  Object? _initialError;
  GalleryVideoHandoff? _handoff;
  int? _accountEpoch;
  int _prepareGeneration = 0;
  bool _preparing = false, _formatDismissed = false;
  PluginCancellation? _formatRead;
  _GalleryVideoFormats? _formats;
  SourceMediaSelection? get _selection =>
      _formats?.selection(_player?.variantId);
  PopupRoute<SourceMediaSelection>? _formatRoute;
  PopupRoute<dynamic>? _formatProfileMenuRoute;
  ModalRoute<dynamic>? _formatPresenterRoute;
  bool get _ownsPlayback => _handoff?._owns(this) ?? true;
  bool get _activePreview =>
      mounted &&
      _ownsPlayback &&
      widget.active &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      (_fullscreen ||
          _controlsPopup ||
          ModalRoute.of(context)?.isCurrent != false);
  bool get _formatPresentationCurrent =>
      _activePreview &&
      _formatPresenterRoute?.isActive != false &&
      (_formatRoute?.isCurrent == true ||
          (_formatRoute?.isActive == true &&
              _formatProfileMenuRoute?.isCurrent == true) ||
          (_formatPresenterRoute ?? ModalRoute.of(context))?.isCurrent !=
              false);

  void _cancelFormatPreparation(PluginCancellationReason reason) {
    if (!_preparing && _formatRoute == null) return;
    _prepareGeneration++;
    _preparing = false;
    _formatRead?.cancel(reason: reason);
    _formatRead = null;
    final route = _formatRoute;
    final menuRoute = _formatProfileMenuRoute;
    _formatRoute = null;
    _formatProfileMenuRoute = null;
    _formatPresenterRoute = null;
    if (_controlsPopup) {
      _controlsPopup = false;
      if (reason != PluginCancellationReason.disposed) {
        widget.onPopupChanged?.call(false);
      }
    }
    if (route != null) {
      void retire() {
        if (menuRoute != null && menuRoute.isActive) {
          menuRoute.navigator?.removeRoute(menuRoute);
        }
        if (route.isActive) route.navigator?.removeRoute(route);
      }

      if (WidgetsBinding.instance.schedulerPhase == SchedulerPhase.idle) {
        retire();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) => retire());
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _danmakuPrefs = DanmakuPreferences.load(
      widget.registry.store.preferences,
      widget.work.instanceId,
    );
    _manual = widget.playRequest > 0;
    _continuationAutoPlay =
        widget.continuation?.claimEntry(
          widget.registry,
          widget.work,
          SourceMediaItem.fromJson(widget.asset).id,
        ) ==
        true;
    widget.handle?._state = this;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_prepare());
    });
    _visibility = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_windows?.listening.player == _player) {
        _windows?.listening.revalidate();
      }
      if (SourceMediaItem.fromJson(widget.asset).hasFormatCatalog) {
        if (_preparing && !_formatPresentationCurrent) {
          final generation = _prepareGeneration;
          final binding = WidgetsBinding.instance;
          // A newly pushed quality menu identifies itself during its build.
          binding.addPostFrameCallback((_) {
            if (mounted &&
                generation == _prepareGeneration &&
                _preparing &&
                !_formatPresentationCurrent) {
              _cancelFormatPreparation(PluginCancellationReason.offscreen);
            }
          });
          binding.ensureVisualUpdate();
        } else if (!_preparing &&
            _player == null &&
            _initialError == null &&
            !_formatDismissed &&
            _formatPresentationCurrent) {
          unawaited(_prepare());
        }
      }
      if (_accountEpoch != null &&
          _accountEpoch !=
              widget.registry.accountVersion(widget.work.instanceId)) {
        _accountEpoch = null;
        unawaited(_player?.stop(reason: VideoStopReason.accountChanged));
        if (mounted) {
          setState(() => _initialError = '账号已变化，请重新准备播放');
        }
      }
      if (mounted &&
          !_fullscreen &&
          !_controlsPopup &&
          _ownsPlayback &&
          _windows?.holds(_player, WidgetsBinding.instance.lifecycleState) !=
              true &&
          _handoff?.returning != true &&
          ModalRoute.of(context)?.isCurrent == false) {
        unawaited(_player?.pause(reason: VideoStopReason.routeHidden));
      }
    });
  }

  Future<void> _prepare({bool reusePreview = true}) async {
    if (_preparing) return;
    _preparing = true;
    final generation = ++_prepareGeneration;
    var retryWithoutPreview = false;
    try {
      if (widget.handoff case final handoff? when !handoff.fromPreview) {
        if (!handoff._claim(this)) {
          throw PluginExecutionException(
            ht('hAccountChangedPreparePlaybackAgain641'),
            code: 'auth_changed',
          );
        }
        _player = handoff.player;
        _formats = handoff._formats;
        _accountEpoch = widget.registry.accountVersion(widget.work.instanceId);
        _activated = true;
        _userPaused = handoff.userPaused;
        _manual = _manual || _windows?.listening.retains(_player) == true;
        _preserveOnActivation = !widget.active;
        _player!.addListener(_changed);
        // A paused loan already has a decoded size and may send no more events.
        _reportAspectRatio(_player!);
        setState(() {});
        return;
      }
      final media = SourceMediaItem.fromJson(widget.asset),
          id = widget.work.instanceId;
      final preview = switch (widget.handoff) {
        final loan?
            when reusePreview &&
                widget.initialVariantId == null &&
                widget.continuation == null &&
                loan.fromPreview &&
                loan.matches(widget.registry, widget.work, widget.asset) &&
                loan.player.canLendPreparedPreview =>
          loan,
        _ => null,
      };
      if (media.hasFormatCatalog) {
        _formatPresenterRoute = ModalRoute.of(context);
      }
      if (media.hasFormatCatalog && !_formatPresentationCurrent) return;
      final registry = widget.registry, workId = widget.work.id;
      final sourceContext = registry.browseSessionContext(id);
      final proxy = SystemProxyManager.instance.contextKey;
      void check() {
        if (!mounted || generation != _prepareGeneration) {
          throw const PluginExecutionException('请求已取消', code: 'cancelled');
        }
        if (media.hasFormatCatalog && !_formatPresentationCurrent) {
          throw const PluginExecutionException('请求已取消', code: 'cancelled');
        }
        if (!identical(widget.registry, registry) ||
            widget.work.instanceId != id ||
            widget.work.id != workId ||
            SourceMediaItem.fromJson(widget.asset).id != media.id ||
            registry.browseSessionContext(id) != sourceContext ||
            SystemProxyManager.instance.contextKey != proxy) {
          throw PluginExecutionException(
            ht('rSourceOrAccountChangedReopenTheVideo264'),
            code: 'auth_changed',
          );
        }
      }

      final epoch = widget.registry.accountVersion(id);
      PluginCancellation? read;
      if (media.hasFormatCatalog) {
        _formatRead?.cancel(reason: PluginCancellationReason.selectionChanged);
        read = _formatRead = PluginCancellation();
      }
      final loaded = widget.loadedDetail;
      final description =
          media.hasFormatCatalog &&
              loaded != null &&
              widget.continuation == null
          ? await registry.descriptionForPlayback(
              loaded,
              AssetRef(widget.work.ref, media.id),
              cancellation: read,
            )
          : await registry.descriptionFor(id, cancellation: read);
      check();
      if (!description.playback.supported) {
        throw FormatException(ht('hThisPluginHasNotDeclaredVideoPlayback128'));
      }
      final settings = VideoState(widget.registry.store.preferences);
      final prefs = settings.preferences(id);
      String? account;
      for (final field in <String>{
        '${description.auth.data['identityCredential'] ?? 'userId'}',
        'username',
      }) {
        final identity = widget.registry.knownInteractionAccount(id, field);
        account = await (read?.wait(identity) ?? identity);
        check();
        if (account != null) break;
      }
      final history =
          widget.registry.gallery.local(id)['recordHistory'] != false;
      if (!mounted) return;
      if (epoch != widget.registry.accountVersion(id)) {
        throw FormatException(ht('hAccountChangedTryAgain637'));
      }
      _accountEpoch = epoch;
      String? selectedId, lowerId;
      if (media.hasFormatCatalog) {
        final candidate = widget.continuation;
        final continuing =
            candidate?.matches(registry, widget.work, media.id) == true
            ? candidate
            : null;
        final restoreFormats =
            continuing?._canRestoreFormats(widget.work) == true;
        final ref = AssetRef(widget.work.ref, media.id);
        final preparedSelection = preview?._previewSelection;
        final catalog =
            preparedSelection?.catalog ??
            (!restoreFormats && loaded != null
                ? await registry.mediaCatalogForPlayback(
                    loaded,
                    ref,
                    cancellation: read,
                  )
                : await registry.mediaCatalog(
                    ref,
                    profileId: restoreFormats
                        ? continuing!._videoFormat?.profileId
                        : null,
                    cancellation: read,
                  ));
        check();
        registry.checkMediaCatalogCurrent(catalog);
        if (!mounted) return;
        final selectionTrace = VideoPlaybackTrace('selection');
        SourceMediaSelection? selection, lower;
        var automatic = preparedSelection != null;
        if (preparedSelection != null) {
          // The current stream has already decoded on this device. The
          // default applies to fresh playback and the picker can change it.
          selection = preparedSelection;
        } else if (restoreFormats) {
          void checkContinuation() {
            check();
            registry.checkMediaCatalogCurrent(catalog);
            if (!continuing!._canRestoreFormats(widget.work) ||
                !continuing.matches(registry, widget.work, media.id)) {
              throw const PluginExecutionException('请求已取消', code: 'cancelled');
            }
          }

          checkContinuation();
          selection = continuing!._rebindFormats(catalog);
          if (selection == null) {
            continuing._formatsRejected = true;
            throw PluginExecutionException(
              ht('hMediaSelectionUnavailable'),
              code: 'unsupported',
            );
          }
          for (final format in [
            selection.video,
            if (selection.audio case final audio?) audio,
          ]) {
            final support = await DeviceMediaFormats.queryFormat(format);
            checkContinuation();
            // This is the same explicit grade that already finished playing.
            // Keep unknown capability unknown; it cannot select a new grade or
            // certify HDR output. A known rejection still stops continuation.
            if (support.advertisedSupported == false) {
              continuing._formatsRejected = true;
              throw PluginExecutionException(
                ht('hMediaUnsupported'),
                code: 'unsupported',
              );
            }
          }
          checkContinuation();
        } else {
          final defaultLimit = prefs['formatHeight'] as int;
          final cellularLimit = (prefs['formatHeightCellular'] as num? ?? 0)
              .toInt();
          var effectiveLimit = defaultLimit;
          if (cellularLimit > 0 && await _isMeteredVideoNetwork()) {
            check();
            if (cellularLimit < effectiveLimit) effectiveLimit = cellularLimit;
          }
          final choices = await chooseGalleryPlaybackDefaults(
            catalog,
            limit: effectiveLimit,
            preferAac: prefs['formatAudio'] == 'aac',
            preferredCodec: '${prefs['videoCodec'] ?? 'auto'}',
            preferHdr: prefs['preferHdr'] == true,
            read: read!,
            check: () {
              check();
              registry.checkMediaCatalogCurrent(catalog);
            },
          );
          check();
          selection = choices.preferred;
          automatic = selection != null;
          lower = choices.lower;
          if (selection == null && mounted) {
            selection = await _showFormats(context, catalog);
          }
        }
        selectionTrace.mark('ready');
        check();
        if (selection == null) {
          read?.cancel(reason: PluginCancellationReason.selectionChanged);
          _formatRead = null;
          setState(() => _formatDismissed = true);
          return;
        }
        final formats = _formats = _GalleryVideoFormats(
          registry,
          AssetRef(widget.work.ref, media.id),
        );
        final allowFallback =
            automatic &&
            description.playback.data['automaticMp4Fallback'] == true;
        selectedId = formats.remember(
          selection,
          read!,
          automatic: allowFallback,
        );
        if (lower != null) {
          lowerId = formats.rememberAlternative(
            lower,
            read,
            automatic: allowFallback,
          );
        }
        _formatRead = null;
      }
      final formats = _formats;
      final initial = widget.continuation?._take(
        registry,
        widget.work,
        media.id,
      );
      if (selectedId == null) {
        final variants = media.playableVariants
          ..sort(
            (a, b) => (a.data['bitRate'] as num? ?? 0).compareTo(
              b.data['bitRate'] as num? ?? 0,
            ),
          );
        final requested = widget.initialVariantId;
        if (requested != null && !variants.any((v) => v.id == requested)) {
          throw FormatException(ht('hDownloadVariantUnavailable'));
        }
        selectedId =
            requested ??
            preview?.player.variantId ??
            (prefs['version'] == 'lowest'
                    ? variants.firstOrNull
                    : variants.lastOrNull)
                ?.id;
      }
      late final VideoPlaybackController player;
      player = VideoPlaybackController(
        pool: galleryVideoPool(widget.registry),
        reference: AssetRef(widget.work.ref, media.id),
        open: (ref, cancel) {
          if (epoch != widget.registry.accountVersion(id)) {
            throw PluginExecutionException(
              ht('hAccountChangedPreparePlaybackAgain641'),
              code: 'auth_changed',
            );
          }
          return formats == null
              ? registry.openPlayback(ref, cancellation: cancel)
              : formats.open(ref, cancel);
        },
        muted: initial?.muted ?? (widget.startMuted || prefs['muted'] != false),
        rate: initial?.speed ?? (prefs['speed'] as num).toDouble(),
        loop: media.loop,
        // Inline sessions can be lent to detail. Host lifecycle rules still
        // pause the engine unless the detail owns PiP or an audible session.
        allowPictureInPicture:
            !media.loop && (widget.detailControls || widget.handle != null),
        mimeTypeHint: media.mimeType,
        subtitleFormatsHint: const [],
        durationHint:
            media.durationMs != null &&
                media.durationMs!.isFinite &&
                media.durationMs! > 0
            ? Duration(milliseconds: media.durationMs!.toInt())
            : null,
        resume: media.loop || !history
            ? Duration.zero
            : settings.progress(id, account, widget.work.id, media.id) ??
                  Duration.zero,
        onPosition: (position) => settings.saveProgress(
          id,
          account,
          widget.work.id,
          media.id,
          position,
          loop: media.loop,
          recordHistory:
              epoch == widget.registry.accountVersion(id) &&
              widget.registry.gallery.local(id)['recordHistory'] != false,
        ),
        focus: () => _VideoPlatform.focus(player),
        onPlaying: (value) => _VideoPlatform.playing(player, value),
      );
      if (initial != null) {
        player.volume = initial.volume;
      }
      player.variantId = selectedId;
      player.manualPlayback =
          _manual || _continuationAutoPlay || widget.flow != null;
      if (preview != null) {
        var adopted = false;
        try {
          final transferred = await preview.adoptPreview(
            player,
            work: widget.work,
            asset: widget.asset,
            selection: formats?.selection(player.variantId),
            currentDestination: () =>
                mounted && generation == _prepareGeneration,
          );
          check();
          adopted = transferred;
        } finally {
          if (!adopted) {
            player.dispose();
            formats?.dispose();
            if (identical(_formats, formats)) _formats = null;
          }
        }
        retryWithoutPreview = !adopted;
      }
      if (!retryWithoutPreview) {
        _player = player;
        player.addListener(_changed);
        _reportAspectRatio(player);
        setState(() {});
        if (_activePreview) {
          final lower = lowerId;
          unawaited(
            _activate(lower: lower, stillCurrent: lower == null ? null : check),
          );
        }
      }
    } catch (error) {
      if (mounted && generation == _prepareGeneration) {
        if (error is! PluginExecutionException || error.code != 'cancelled') {
          setState(() => _initialError = error);
        }
      }
    } finally {
      if (generation == _prepareGeneration) {
        _preparing = false;
        _formatPresenterRoute = null;
      }
    }
    if (retryWithoutPreview) await _prepare(reusePreview: false);
  }

  Future<SourceMediaSelection?> _showFormats(
    BuildContext presenter,
    SourceMediaCatalog catalog, {
    SourceMediaSelection? initial,
    bool reusePreparedProfiles = false,
  }) async {
    final generation = _prepareGeneration;
    final owner = _formatRead;
    _controlsPopup = true;
    widget.onPopupChanged?.call(true);
    final navigator = Navigator.of(presenter);
    final localizations = MaterialLocalizations.of(presenter);
    Widget picker(BuildContext sheetContext) => SourceMediaFormatPicker(
      registry: widget.registry,
      catalog: catalog,
      initialSelection: initial,
      reusePreparedProfiles: reusePreparedProfiles,
      ownerCancellation: owner,
      onProfileMenuRoute: (menu) {
        final sheet = _formatRoute;
        if (generation == _prepareGeneration &&
            sheet != null &&
            !identical(menu, sheet) &&
            identical(menu.navigator, sheet.navigator)) {
          _formatProfileMenuRoute = menu;
        }
      },
      onSelected: (value) => Navigator.pop(sheetContext, value),
    );
    final PopupRoute<SourceMediaSelection> route =
        _fullscreen || widget.fullscreen
        ? galleryPlayerPanel<SourceMediaSelection>(presenter, picker)
        : ModalBottomSheetRoute<SourceMediaSelection>(
            isScrollControlled: true,
            useSafeArea: true,
            capturedThemes: InheritedTheme.capture(
              from: presenter,
              to: navigator.context,
            ),
            barrierLabel: localizations.scrimLabel,
            barrierOnTapHint: localizations.scrimOnTapHint(
              localizations.bottomSheetLabel,
            ),
            builder: (sheetContext) => SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .85,
              child: picker(sheetContext),
            ),
          );
    _formatRoute = route;
    try {
      return await navigator.push(route);
    } finally {
      if (identical(_formatRoute, route)) {
        _formatRoute = null;
        _formatProfileMenuRoute = null;
      }
      if (mounted && generation == _prepareGeneration) {
        _controlsPopup = false;
        widget.onPopupChanged?.call(false);
      }
    }
  }

  Future<void> _chooseFormats(BuildContext presenter) async {
    final formats = _formats, player = _player, previous = _selection;
    if (_preparing || formats == null || player == null || previous == null) {
      return;
    }
    _formatPresenterRoute = ModalRoute.of(presenter);
    if (!_formatPresentationCurrent) {
      _formatPresenterRoute = null;
      return;
    }
    _preparing = true;
    final generation = ++_prepareGeneration;
    final read = _formatRead = PluginCancellation();
    void check({bool beforeSwitch = true}) {
      if (beforeSwitch) read.check();
      if (!mounted ||
          !presenter.mounted ||
          generation != _prepareGeneration ||
          !_formatPresentationCurrent) {
        throw const PluginExecutionException('请求已取消', code: 'cancelled');
      }
      widget.registry.checkMediaCatalogCurrent(previous.catalog);
    }

    try {
      check();
      final reuse = widget.registry.hasPreparedPlaybackProfile(
        previous.catalog,
      );
      final catalog = reuse
          ? previous.catalog
          : await widget.registry.mediaCatalog(
              formats.ref,
              profileId: previous.video.profileId,
              cancellation: read,
            );
      check();
      if (!presenter.mounted) return;
      final selected = await _showFormats(
        presenter,
        catalog,
        initial: player.automaticMp4Height != null ? null : previous,
        reusePreparedProfiles: reuse,
      );
      check();
      if (selected != null) {
        final selectedHeight = galleryVideoResolution(selected.video);
        if (selectedHeight != null &&
            VideoState.formatHeights.contains(selectedHeight)) {
          unawaited(
            VideoState(
              widget.registry.store.preferences,
            ).set(widget.work.instanceId, 'formatHeight', selectedHeight),
          );
        }
        final id = formats.remember(selected, read);
        _formatRead = null;
        final wasPlaying = player.value?.isPlaying == true;
        final previousId = player.variantId;
        await player.switchVersion(id);
        check(beforeSwitch: false);
        if (previousId != null &&
            previousId != id &&
            _canRetryVideoFormat(player)) {
          await player.switchVersion(previousId, play: wasPlaying);
          check(beforeSwitch: false);
          if (player.error == null && presenter.mounted) {
            showWowToast(
              presenter,
              ht('hRestorePreviousWorkingVersion248'),
              tone: WowToastTone.error,
            );
          }
        }
      }
    } on PluginExecutionException catch (error) {
      if (error.code != 'cancelled') rethrow;
    } finally {
      if (identical(_formatRead, read)) {
        read.cancel(reason: PluginCancellationReason.selectionChanged);
        _formatRead = null;
      }
      if (generation == _prepareGeneration) {
        _preparing = false;
        _formatPresenterRoute = null;
      }
    }
  }

  void _reportAspectRatio(VideoPlaybackController player) {
    final ratio = player.value?.aspectRatio;
    if (widget.onAspectRatio != null &&
        player.videoSizeReady &&
        ratio != null &&
        ratio.isFinite &&
        ratio > 0 &&
        _reportedRatio != ratio) {
      _reportedRatio = ratio;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && player == _player && ratio == _reportedRatio) {
          widget.onAspectRatio?.call(ratio);
        }
      });
    }
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _applyCommentSeek();
    final player = _player;
    _schedulePictureInPictureUpdate();
    final playing = player?.value?.isPlaying == true;
    if (player != null) _reportAspectRatio(player);
    if (player != null &&
        _ownsPlayback &&
        widget.detailControls &&
        (playing || _windows?.listening.player == player)) {
      _windows?.listening.observe(this);
    }
    if (widget.onPlayingChanged != null && playing != _lastReportedPlaying) {
      _lastReportedPlaying = playing;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && playing == _lastReportedPlaying) {
          widget.onPlayingChanged?.call(playing);
        }
      });
    }
    if (player?.completed != true) {
      _completionSent = false;
      return;
    }
    if (_completionSent) return;
    _completionSent = true;
    if (_windows?.listening.finish(this) == true || widget.flow != null) return;
    final videoPrefs = VideoState(
      widget.registry.store.preferences,
    ).preferences(widget.work.instanceId);
    final endAction = '${videoPrefs['endAction'] ?? 'next'}';
    if (endAction == 'loop' &&
        _activePreview &&
        player!.error == null &&
        player.seekable) {
      unawaited(() async {
        try {
          await player.seek(Duration.zero);
          await player.start();
        } catch (_) {}
      }());
      return;
    }
    if (endAction == 'pause' ||
        widget.onCompleted == null ||
        !_activePreview ||
        _fullscreen ||
        _controlsPopup ||
        player!.error != null) {
      return;
    }
    final generation = _prepareGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          generation == _prepareGeneration &&
          identical(_player, player) &&
          player.completed &&
          player.error == null &&
          _activePreview &&
          !_fullscreen &&
          !_controlsPopup &&
          _accountEpoch ==
              widget.registry.accountVersion(widget.work.instanceId)) {
        widget.onCompleted?.call(
          GalleryVideoContinuation._(
            widget.registry,
            widget.work,
            SourceMediaItem.fromJson(widget.asset).id,
            player.muted,
            player.volume,
            player.rate,
            selection: player.automaticMp4Height != null ? null : _selection,
          ),
        );
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _windows = _GalleryPlaybackWindowScope.of(context)?.windows;
    _schedulePictureInPictureUpdate();
  }

  bool _pictureInPictureUpdateScheduled = false;
  void _schedulePictureInPictureUpdate() {
    if (!widget.detailControls ||
        _windows == null ||
        _pictureInPictureUpdateScheduled) {
      return;
    }
    _pictureInPictureUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pictureInPictureUpdateScheduled = false;
      if (mounted) _windows?.syncCandidate(this);
    });
  }

  bool _applyCommentSeek() {
    final handle = widget.handle;
    final player = _player;
    final request = handle?._commentSeek;
    if (request == null) return false;
    if (!request.current()) {
      handle!._commentSeek = null;
      return true;
    }
    if (!_activePreview ||
        player == null ||
        player.loading ||
        player.error != null ||
        player.value?.isInitialized != true) {
      return false;
    }
    handle!._commentSeek = null;
    if (player.seekable && request.position <= player.value!.duration) {
      unawaited(_seekFromComment(player, request.position));
    }
    return true;
  }

  Future<void> _seekFromComment(
    VideoPlaybackController player,
    Duration position,
  ) async {
    try {
      await player.seek(position);
    } catch (error) {
      if (mounted && _activePreview && identical(player, _player)) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  bool _canRetryVideoFormat(VideoPlaybackController player) =>
      player.errorObject is PluginExecutionException &&
      (player.errorObject as PluginExecutionException).code == 'decode';

  Future<void> _activate({String? lower, VoidCallback? stillCurrent}) async {
    final player = _player;
    if (player == null || !_activePreview) return;
    if (_preserveOnActivation) {
      _preserveOnActivation = false;
      return;
    }
    final listening = _windows?.listening;
    if (!_activated && listening != null && listening.player == null) {
      final slot = widget.flow?.timer;
      final timer = slot?.pending;
      slot?.pending = null;
      if (timer?.episodes != null) {
        showWowToast(context, '已换作品，取消按集定时');
      } else if (timer != null) {
        listening.observe(this);
        if (listening.player == player) {
          listening.sleep = timer;
          final allowed = await listening.checkTime();
          if (!mounted ||
              _player != player ||
              !_activePreview ||
              listening.player != player) {
            return;
          }
          if (!allowed) _userPaused = true;
          listening.resetTimer();
        }
      }
    }
    // First activation may be an explicit inline play. Subsequent visibility
    // changes must never restore sound or override a user's pause.
    final play =
        (widget.autoPlay || _continuationAutoPlay) &&
        !_userPaused &&
        (_explicitPlay || !_activated || player.muted || player.loop);
    _explicitPlay = false;
    _activated = true;
    try {
      if (play) {
        await player.start();
      } else {
        await player.prepare();
      }
    } catch (error) {
      if (_activePreview && identical(player, _player)) {
        setState(() => _initialError = error);
      }
      return;
    }
    if (lower != null &&
        _canRetryVideoFormat(player) &&
        mounted &&
        identical(player, _player) &&
        _activePreview &&
        !_userPaused) {
      try {
        stillCurrent?.call();
      } on PluginExecutionException {
        return;
      }
      await player.switchVersion(lower, play: play);
    }
  }

  @override
  void didUpdateWidget(GalleryVideo old) {
    super.didUpdateWidget(old);
    if (old.playRequest != widget.playRequest) {
      _userPaused = false;
      _explicitPlay = true;
      _intent(true);
      _preserveOnActivation = false;
      if (old.active &&
          widget.active &&
          _player != null &&
          !_preparing &&
          _initialError == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_activate());
        });
      }
    }
    if (old.active &&
        !widget.active &&
        _ownsPlayback &&
        _windows?.holds(_player, WidgetsBinding.instance.lifecycleState) !=
            true) {
      widget.handle?._commentSeek = null;
      _cancelFormatPreparation(PluginCancellationReason.offscreen);
      final player = _player;
      if (player != null && widget.handle?._creatorVisit == player) {
        unawaited(player.pause(reason: VideoStopReason.routeHidden));
      } else {
        unawaited(player?.stop(reason: VideoStopReason.inactive));
      }
    }
    if (!old.active && _activePreview && _initialError == null) {
      if (_player == null && !_formatDismissed) {
        unawaited(_prepare());
      } else {
        unawaited(_activate());
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      if (_windows?.holds(_player, state) == true) return;
      widget.handle?._commentSeek = null;
      _cancelFormatPreparation(PluginCancellationReason.background);
      if (_ownsPlayback) {
        final player = _player;
        if (player != null && widget.handle?._creatorVisit == player) {
          unawaited(player.stop(reason: VideoStopReason.background));
        } else {
          unawaited(player?.pause(reason: VideoStopReason.background));
        }
      }
    } else if (_activePreview && _initialError == null) {
      // Returning to the app prepares the frame without restoring sound.
      if (_player == null && !_formatDismissed) {
        unawaited(_prepare());
      } else {
        unawaited(_player?.prepare());
      }
    }
  }

  Future<void> _full() async {
    if (!_ownsPlayback || _fullscreen || _player?.engine == null) return;
    setState(() => _fullscreen = true);
    widget.onFullscreenChanged?.call(true);
    MaterialPageRoute<void>? pushedRoute;
    try {
      await setVideoFullscreen(true, aspectRatio: _player!.value!.aspectRatio);
      if (!mounted) return;
      final route = MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          body: ValueListenableBuilder<int>(
            valueListenable: _overlayRevision,
            builder: (routeContext, _, _) => _content(routeContext, full: true),
          ),
        ),
      );
      final popped = Navigator.of(context).push(route);
      pushedRoute = route;
      await popped;
    } finally {
      try {
        await setVideoFullscreen(false);
        // A pop completes before the exit animation removes the overlay. Keep
        // ownership while orientation and the underlying viewport settle.
        await pushedRoute?.completed;
      } finally {
        _fullscreen = false;
        widget.onFullscreenChanged?.call(false);
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _saveDetailVideo(BuildContext context) async {
    if (!_activePreview ||
        _accountEpoch != null &&
            _accountEpoch !=
                widget.registry.accountVersion(widget.work.instanceId) ||
        widget.registry.hidden(widget.work)) {
      return;
    }
    final targets = widget.detailSaveTargets;
    final selected = _player?.automaticMp4Height != null ? null : _selection;
    _controlsPopup = true;
    widget.onPopupChanged?.call(true);
    try {
      await showSourceVideoSave(
        context,
        widget.registry,
        targets,
        initialSelection:
            targets.length == 1 &&
                selected?.catalog.ref.id == targets.single.assetId
            ? selected
            : null,
      );
    } finally {
      if (mounted) {
        _controlsPopup = false;
        widget.onPopupChanged?.call(false);
      }
    }
  }

  Widget _content(BuildContext context, {bool full = false}) {
    final player = _player;
    final detailSaveTargets = widget.detailSaveTargets;
    Widget withSaveMenu(Widget child) => withDetailVideoSaveMenu(
      child,
      detailSaveTargets,
      () => unawaited(_saveDetailVideo(context)),
    );
    if (_formatDismissed) {
      return withSaveMenu(
        GalleryVideoPoster(
          widget.registry,
          widget.work,
          widget.asset,
          cinema: widget.flow != null,
          showDuration: widget.showPosterDuration,
          onPlay: () {
            setState(() => _formatDismissed = false);
            widget.onPlayRequested?.call();
            unawaited(_prepare());
          },
        ),
      );
    }
    if (_initialError != null) {
      return withSaveMenu(
        SourceFailure(
          _initialError!,
          retry: () async {
            if (full) Navigator.pop(context);
            if (_handoff ?? widget.handoff case final handoff?) {
              await handoff.retryDetail();
              return;
            }
            await _player?.stop();
            _player?.removeListener(_changed);
            _player?.dispose();
            _player = null;
            _formats?.dispose();
            _formats = null;
            if (mounted) setState(() => _initialError = null);
            await _prepare();
          },
        ),
      );
    }
    final previewFrame =
        !full && player?.engine == null && widget.handoff?.fromPreview == true
        ? widget.handoff!.placeholder(widget.work, widget.asset)
        : null;
    final starting =
        previewFrame == null &&
        _activePreview &&
        (player == null || player.error == null && !player.firstFrameReady);
    // Keep the thumbnail and indicator mounted when format selection hands
    // off to the native player so neither flashes during the transition.
    return Stack(
      fit: StackFit.expand,
      children: [
        if (previewFrame != null)
          withSaveMenu(Center(child: previewFrame))
        else if (player == null)
          withSaveMenu(
            widget.flow == null
                ? _startupPoster(full: full)
                : Center(child: _startupPoster(full: full)),
          )
        else
          SettingsMetadataBuilder(
            registry: widget.registry,
            builder: (context) => _controls(context, player, full: full),
          ),
        if (!full && (starting || player?.showProgress == true))
          widget.flow != null
              ? const VideoFlowProgress()
              : const GalleryProgress(),
      ],
    );
  }

  Widget _startupPoster({required bool full}) => GalleryVideoPoster(
    widget.registry,
    widget.work,
    widget.asset,
    key: full
        ? _fullscreenPosterKey
        : widget.flow?.coverKey ?? _inlinePosterKey,
    onPlay: () {},
    showPlayControl: false,
    cinema: widget.flow != null,
    showDuration: full || widget.showPosterDuration,
    loadingPlaceholder: full ? null : widget.posterPlaceholder,
    onImageResult: full ? null : widget.onPosterImageResult,
  );

  Future<void> _chooseSubtitles(
    BuildContext context,
    GallerySubtitleSource subtitles,
    (String, String, String) scope,
    String? language, {
    bool sidePanel = false,
  }) async {
    if (!_activePreview || !subtitles.current) return;
    _controlsPopup = true;
    widget.onPopupChanged?.call(true);
    try {
      final selected = await chooseVideoSubtitle(
        context,
        subtitles,
        language,
        sidePanel: sidePanel,
      );
      if (mounted && _activePreview && subtitles.current && selected != null) {
        setState(() {
          _selectedSubtitles[widget.registry] = selected.id.isEmpty
              ? null
              : (
                  scope: scope,
                  assetId: subtitles.asset.id,
                  track: selected,
                  revision:
                      (_selectedSubtitles[widget.registry]?.revision ?? 0) + 1,
                );
        });
        _bumpOverlayRevision();
      }
    } finally {
      if (mounted) {
        _controlsPopup = false;
        widget.onPopupChanged?.call(false);
      }
    }
  }

  void _bumpOverlayRevision() {
    _overlayRevision.value++;
  }

  void _updateDanmakuPreferences(DanmakuPreferences next) {
    if (!mounted) return;
    setState(() => _danmakuPrefs = next);
    _bumpOverlayRevision();
    unawaited(
      next.save(widget.registry.store.preferences, widget.work.instanceId),
    );
  }

  Future<void> _showDanmakuSettingsSheet(BuildContext presenter) async {
    if (!_activePreview) return;
    final source = widget.registry;
    final id = widget.work.instanceId;
    final session = source.browseSessionContext(id);
    final workId = widget.work.id;
    final assetId = widget.asset['id'];
    bool current() =>
        mounted &&
        identical(source, widget.registry) &&
        id == widget.work.instanceId &&
        workId == widget.work.id &&
        assetId == widget.asset['id'] &&
        session == source.browseSessionContext(id) &&
        PlaybackCapabilities(
              source.cachedDescription(id),
            ).forAsset(VideoFeature.danmaku, widget.asset) !=
            null;
    if (!current()) return;
    _controlsPopup = true;
    widget.onPopupChanged?.call(true);
    try {
      await showWowActionSheet<void>(
        context: presenter,
        backgroundColor: const Color(0xFF14161A),
        showDragHandle: true,
        bottomOnly: true,
        maxWidth: 640,
        builder: (sheetContext) => SettingsMetadataBuilder(
          registry: source,
          builder: (_) {
            if (!current()) {
              final route = ModalRoute.of(sheetContext);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (route != null && route.isActive && !current()) {
                  route.navigator?.removeRoute(route);
                }
              });
              return const SizedBox.shrink();
            }
            return Theme(
              data: ThemeData.dark(),
              child: StatefulBuilder(
                builder: (_, setSheetState) => SafeArea(
                  top: false,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      20,
                      0,
                      20,
                      20 + MediaQuery.viewInsetsOf(sheetContext).bottom,
                    ),
                    child: DanmakuSettingsPanel(
                      value: _danmakuPrefs,
                      onChanged: (next) {
                        if (!current()) return;
                        _updateDanmakuPreferences(next);
                        setSheetState(() {});
                      },
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
    } finally {
      if (mounted) {
        _controlsPopup = false;
        widget.onPopupChanged?.call(false);
      }
    }
  }

  Widget _controls(
    BuildContext context,
    VideoPlaybackController player, {
    required bool full,
  }) {
    final detailSaveTargets = widget.detailSaveTargets;
    final source = widget.registry;
    final work = widget.work;
    final instance = source.store.metadata(work.instanceId);
    final description =
        instance != null &&
            instance.enabled &&
            source.packages.isEnabled(instance.pluginId)
        ? source.cachedDescription(work.instanceId)
        : null;
    final playback = PlaybackCapabilities(description);
    final media = SourceMediaItem.fromJson(widget.asset);
    final operation = playback.forAsset(VideoFeature.danmaku, widget.asset);
    final canShowDanmaku = operation != null;
    final active = widget.active && _ownsPlayback;
    final segmentsOperation = playback.forAsset(
      VideoFeature.segments,
      widget.asset,
    );
    final videoPrefs = VideoState(
      source.store.preferences,
    ).preferences(work.instanceId);
    final communityMode = '${videoPrefs['communitySegmentsMode'] ?? 'prompt'}';
    final danmakuDefaultOn = videoPrefs['danmakuDefaultOn'] == true;
    final seekStepSeconds = (videoPrefs['seekStepSeconds'] as num? ?? 10)
        .toInt();
    final longPressSpeed = (videoPrefs['longPressSpeed'] as num? ?? 2.0)
        .toDouble();
    final canShowSegments = communityMode != 'off' && segmentsOperation != null;
    final subtitlesOperation = playback.operation(VideoFeature.subtitles);
    final captions = subtitlesOperation != null
        ? GallerySubtitleSource(
            source,
            AssetRef(work.ref, media.id),
            subtitlesOperation,
          )
        : null;
    final sourceContext = canShowDanmaku || canShowSegments || captions != null
        ? source.browseSessionContext(work.instanceId)
        : '';
    final danmakuScope = (work.instanceId, work.id, sourceContext);
    final danmakuEnabled =
        _enabledDanmaku[source] == danmakuScope ||
        (danmakuDefaultOn && _disabledDanmaku[source] != danmakuScope);
    final segmentsEnabled =
        _enabledCommunitySegments[source] == danmakuScope ||
        (communityMode == 'autoSkip' &&
            _disabledCommunitySegments[source] != danmakuScope);
    final subtitleSelection = _selectedSubtitles[source];
    final subtitleTrack =
        captions != null && subtitleSelection?.scope == danmakuScope
        ? subtitleSelection?.track
        : null;
    final windows = _windows;
    final canWindow =
        widget.detailControls &&
        windows != null &&
        player.windowCompatible &&
        _ownsPlayback;
    final canPip =
        canWindow && player.allowPictureInPicture && windows.pipAvailable;
    Widget controls(
      Future<void> Function()? wallpaper,
      Future<void> Function()? wallpaperQueue,
    ) => VideoPlayerControls(
      flow: full ? null : widget.flow,
      flowActions: widget.flowActions,
      onComments: widget.onComments,
      onLike: widget.onLike,
      onDetails: widget.onDetails,
      creator: widget.creator,
      avatar: widget.avatar,
      onCreator: widget.onCreator,
      onOpenFeed: widget.onOpenFeed,
      onWallpaper: wallpaper,
      onWallpaperQueue: wallpaperQueue,
      player: player,
      media: media,
      title: widget.work.title,
      active: active,
      fullscreen: full || widget.fullscreen,
      // The separately pushed fullscreen route listens through the controls.
      showProgress: full,
      compact: widget.compact && !full && !widget.fullscreen,
      detailControls: widget.detailControls,
      // A platform view binds the engine to its own SurfaceView. When a
      // window presents this player, the outgoing route must release its view.
      showVideoOutput: !identical(
        _GalleryPlaybackWindowScope.of(context)?.presentedPlayer,
        player,
      ),
      videoKey: canWindow ? _windowVideoKey : null,
      onMiniPlayer:
          canWindow &&
              !full &&
              !widget.fullscreen &&
              (widget.handle != null || widget.handoff != null) &&
              ModalRoute.of(context)?.canPop == true
          ? () => windows.openMini(context, this)
          : null,
      onPictureInPicture: canPip
          ? () => windows.enterPictureInPicture(this)
          : null,
      autoPictureInPicture: canPip ? windows.autoEnabled(this) : null,
      onToggleAutoPictureInPicture: canPip
          ? () => windows.toggleAuto(this)
          : null,
      qualityLabel: player.automaticMp4Height != null
          ? '${player.automaticMp4Height}p'
          : switch (_selection?.video) {
              final format? when galleryVideoResolution(format) != null =>
                '${galleryVideoResolution(format)}p',
              _ => null,
            },
      onFullscreen: full
          ? () => Navigator.pop(context)
          : widget.onFullscreen == null
          ? _full
          : () => widget.onFullscreen!(player.value?.aspectRatio ?? 16 / 9),
      onClose: widget.onClose,
      onControlsChanged: (visible) {
        if (_controlsVisible != visible && mounted) {
          setState(() => _controlsVisible = visible);
          _bumpOverlayRevision();
        }
        widget.onControlsChanged?.call(visible);
      },
      onPopupChanged: (value) {
        _controlsPopup = value;
        widget.onPopupChanged?.call(value);
      },
      onPlaybackIntent: _intent,
      onQueue: windows != null && widget.detailControls && !media.loop
          ? () => windows.listening.showQueue(context, this)
          : null,
      onSleep: windows != null && widget.detailControls && !media.loop
          ? () => windows.listening.showSleep(context, this)
          : null,
      sleepLabel: windows?.listening.sleepLabel,
      listening: windows?.listening.retains(player) == true,
      onListening:
          windows != null && _eligible && videoPrefs['backgroundAudio'] != 'off'
          ? () => windows.listening.toggle(this)
          : null,
      onActivate: widget.onPlayRequested,
      saveLabel: detailSaveTargets.isEmpty
          ? null
          : detailVideoSaveLabel(detailSaveTargets),
      onSave:
          !SourceMediaPolicy(
            description,
          ).forItem(media, SourceMediaUse.download)
          ? null
          : detailSaveTargets.isNotEmpty
          ? (_) => _saveDetailVideo(context)
          : _selection == null
          ? widget.onSave
          : !playback.offersSave
          ? null
          : (_) async {
              final selected = _selection;
              if (selected == null || !_activePreview) return;
              _controlsPopup = true;
              widget.onPopupChanged?.call(true);
              try {
                await showSourceVideoSave(
                  context,
                  widget.registry,
                  [
                    SourceVideoSaveTarget(
                      widget.work.ref,
                      assetId: selected.catalog.ref.id,
                      label: '${widget.asset['title'] ?? widget.work.title}',
                    ),
                  ],
                  initialSelection: player.automaticMp4Height != null
                      ? null
                      : selected,
                );
              } finally {
                if (mounted) {
                  _controlsPopup = false;
                  widget.onPopupChanged?.call(false);
                }
              }
            },
      onFormats: _formats == null ? null : () => _chooseFormats(context),
      onEpisodes: widget.onEpisodes,
      subtitlesEnabled: subtitleTrack != null,
      onSubtitles: captions == null
          ? null
          : () => _chooseSubtitles(
              context,
              captions,
              danmakuScope,
              subtitleTrack?.language,
              sidePanel: full || widget.fullscreen,
            ),
      onHorizontalSwipe: full || widget.fullscreen
          ? null
          : widget.onHorizontalSwipe,
      pageLabel: widget.pageLabel,
      poster: _startupPoster(full: full),
      seekStepSeconds: seekStepSeconds,
      longPressSpeed: longPressSpeed,
      onMutedChanged: !media.loop && media.hasAudio != false
          ? (muted) {
              if (!muted) {
                _manual = true;
                player.manualPlayback = true;
              }
              if (_ownsPlayback && widget.detailControls) {
                _windows?.listening.observe(this);
              }
              unawaited(
                VideoState(
                  source.store.preferences,
                ).set(work.instanceId, 'muted', muted),
              );
            }
          : null,
      onSpeedChanged: (speed) {
        if (VideoState.speeds.contains(speed)) {
          unawaited(
            VideoState(
              source.store.preferences,
            ).set(work.instanceId, 'speed', speed),
          );
        }
      },
      danmakuEnabled: canShowDanmaku && danmakuEnabled,
      onDanmaku: canShowDanmaku
          ? () {
              final nextEnabled = !danmakuEnabled;
              setState(() {
                if (danmakuEnabled) {
                  _enabledDanmaku[source] = null;
                  _disabledDanmaku[source] = danmakuScope;
                } else {
                  _enabledDanmaku[source] = danmakuScope;
                  _disabledDanmaku[source] = null;
                }
              });
              unawaited(
                VideoState(
                  source.store.preferences,
                ).set(work.instanceId, 'danmakuDefaultOn', nextEnabled),
              );
              _bumpOverlayRevision();
            }
          : null,
      danmakuSettingsBuilder: canShowDanmaku
          ? (close) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              child: DanmakuSettingsPanel(
                value: _danmakuPrefs,
                onChanged: _updateDanmakuPreferences,
                onClose: close,
              ),
            )
          : null,
      onDanmakuSettings: canShowDanmaku && !full && !widget.fullscreen
          ? () => unawaited(_showDanmakuSettingsSheet(context))
          : null,
      communitySegmentsEnabled: segmentsEnabled,
      onCommunitySegments: canShowSegments
          ? () {
              setState(() {
                if (segmentsEnabled) {
                  _enabledCommunitySegments[source] = null;
                  _disabledCommunitySegments[source] = danmakuScope;
                  _timelineSegments = const [];
                } else {
                  _enabledCommunitySegments[source] = danmakuScope;
                  _disabledCommunitySegments[source] = null;
                }
              });
              _bumpOverlayRevision();
            }
          : null,
      timelineSegments: canShowSegments && segmentsEnabled
          ? _timelineSegments
          : const [],
      communitySegments:
          canShowSegments &&
              _activePreview &&
              segmentsEnabled &&
              player.firstFrameReady
          ? (showList, interactive, onMenuChanged) => GalleryCommunitySegments(
              key: ValueKey((
                work.instanceId,
                work.id,
                media.id,
                segmentsOperation,
                player,
                sourceContext,
                communityMode,
                SystemProxyManager.instance.contextKey,
              )),
              registry: source,
              asset: AssetRef(work.ref, media.id),
              operation: segmentsOperation,
              player: player,
              showList: showList,
              interactive: interactive,
              mode: communityMode,
              onMenuChanged: onMenuChanged,
              onSegmentsLoaded: (segments) {
                if (!mounted) return;
                setState(() => _timelineSegments = segments);
                _bumpOverlayRevision();
              },
            )
          : null,
      overlay: _activePreview && player.firstFrameReady
          ? CustomMultiChildLayout(
              delegate: _VideoOverlayLayout(_danmakuPrefs.avoidSubtitles),
              children: [
                if (canShowDanmaku && danmakuEnabled)
                  LayoutId(
                    id: 'comments',
                    key: const ValueKey('comments'),
                    child: ClipRect(
                      child: GalleryDanmaku(
                        key: ValueKey((
                          work.instanceId,
                          work.id,
                          media.id,
                          operation,
                          player,
                          sourceContext,
                          SystemProxyManager.instance.contextKey,
                        )),
                        registry: source,
                        asset: AssetRef(work.ref, media.id),
                        operation: operation,
                        player: player,
                        preferences: _danmakuPrefs,
                      ),
                    ),
                  ),
                if (captions != null && subtitleTrack != null)
                  LayoutId(
                    id: 'subtitles',
                    key: const ValueKey('subtitles'),
                    child: GallerySubtitles(
                      key: ValueKey((
                        captions.asset,
                        subtitleTrack,
                        subtitleSelection?.revision,
                        sourceContext,
                        player,
                        SystemProxyManager.instance.contextKey,
                      )),
                      source: captions,
                      fontSize:
                          16 * (videoPrefs['subtitleScale'] as num).toDouble(),
                      background: videoPrefs['subtitleBackground'] == true,
                      player: player,
                      language: subtitleTrack.language,
                      track: subtitleSelection?.assetId == media.id
                          ? subtitleTrack
                          : null,
                      controlsVisible: _controlsVisible,
                    ),
                  ),
              ],
            )
          : null,
    );
    final variantId = player.variantId;
    final wallpaperMedia = active
        ? WallpaperLocalMedia(
            source,
            work,
            widget.asset,
            video: true,
            variantId: variantId,
            selection: _formats?.selection(variantId),
          )
        : null;
    return WallpaperAction(
      media: wallpaperMedia,
      current: () =>
          mounted &&
          widget.active &&
          _ownsPlayback &&
          identical(_player, player) &&
          identical(widget.registry, source) &&
          identical(widget.work, work) &&
          widget.asset['id'] == media.id &&
          player.variantId == variantId &&
          ModalRoute.of(context)?.isCurrent != false,
      builder: (context, wallpaper, enqueue) => controls(
        wallpaper,
        enqueue != null && wallpaperMedia?.hasDeviceIdentity == true
            ? () => WallpaperQueueScreen.open(context, [wallpaperMedia!])
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    _schedulePictureInPictureUpdate();
    if (_fullscreen) return const SizedBox.shrink();
    final content = _content(context);
    if (!widget.detailControls || _windows == null) return content;
    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped && mounted) _windows?.onDeparture(this);
      },
      child: content,
    );
  }

  @override
  void dispose() {
    _windows?.listening.detach(this);
    _windows?.removeCandidate(this);
    _cancelFormatPreparation(PluginCancellationReason.disposed);
    _prepareGeneration++;
    _visibility?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _player?.removeListener(_changed);
    if (widget.handle?._state == this) widget.handle?._state = null;
    if (_handoff case final handoff?) {
      handoff._detach(this);
    } else {
      _formatRead?.cancel(reason: PluginCancellationReason.disposed);
      _formats?.dispose();
      _player?.dispose();
    }
    _overlayRevision.dispose();
    super.dispose();
  }
}
