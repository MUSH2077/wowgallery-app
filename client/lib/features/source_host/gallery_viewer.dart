import '../../shared/widgets/cover_backdrop.dart';
import '../../core/visual_quality_tier.dart';
import 'package:wowgallery/plugins/source_media_policy.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_containers.dart';
import 'download_enqueue_feedback.dart';
import '../../core/host_cache.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:dio/dio.dart';
import 'gallery_continuous_reader.dart';
import '../../plugins/reader_progress.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:share_plus/share_plus.dart';
import 'package:mime/mime.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/platform_bridge.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_runtime.dart';
import 'gallery_animation.dart';
import 'gallery_image_dimensions.dart';
import 'gallery_reader_layout.dart';
import 'manga_page_image.dart';
import 'gallery_controls.dart';
import 'gallery_download_actions.dart';
import 'source_widgets.dart';
import 'gallery_sequence.dart';
import 'source_branding.dart';
import 'gallery_annotations.dart';
import 'gallery_rich_text.dart';
import 'gallery_video.dart';
import 'gallery_episode_picker.dart';
import 'gallery_fullscreen.dart';
import 'gallery_preview_origin.dart';
import 'gallery_detail_preview.dart';
import '../../core/network/system_proxy.dart';
import '../media_editor/source_image_editor_screen.dart';
import '../media_editor/editor_source_policy.dart';
import '../image_search/image_search_screen.dart';
import '../image_search/quick_image_search_sheet.dart';
import '../wowpaper/wallpaper_action.dart';
import '../wowpaper/wallpaper_local_media.dart';
import '../wowpaper/wallpaper_queue_screen.dart';
import '../../shared/widgets/wow_toast.dart';

part 'gallery_viewer_media.dart';
part 'gallery_viewer_session.dart';
part 'gallery_viewer_layout.dart';
part 'gallery_viewer_controls.dart';
part 'gallery_viewer_canvas.dart';
part 'gallery_viewer_transition.dart';

/// Comment images are an ephemeral group, with the original comment cache
/// identity and resource hints. They are not plugin-resolvable gallery works.
Future<void> openCommentImageViewer(
  BuildContext context,
  SourceRegistry registry,
  WorkRef comment,
  List<Map<String, dynamic>> assets,
  int index,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => SourceMediaViewer(
      registry,
      SourceWork.fromJson(comment.instanceId, {
        'id': comment.id,
        'assets': List.unmodifiable(assets),
      }),
      index,
      commentImages: true,
      applyBookmark: false,
    ),
  ),
);

class SourceMediaViewer extends ConsumerStatefulWidget {
  const SourceMediaViewer(
    this.registry,
    this.work,
    this.initial, {
    this.applyBookmark = true,
    this.autoPlayVideo = false,
    this.resume = false,
    this.sequence,
    this.handoff,
    this.initialVariantId,
    this.videoHandoff,
    this.initialVideoFullscreen = false,
    this.onVideoExit,
    this.episodeDirectory,
    this.onEpisode,
    this.commentImages = false,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final int initial;
  final bool applyBookmark, resume, autoPlayVideo;
  final GalleryWorkSequence? sequence;
  final GalleryViewerHandoff? handoff;
  final String? initialVariantId;
  final GalleryVideoHandoff? videoHandoff;
  final bool initialVideoFullscreen;
  final void Function(SourceWork, String)? onVideoExit;

  /// Ordered entries are supplied by the parent detail, which owns route
  /// replacement. No callback means only same-work parts are offered.
  final GalleryEpisodeDirectory? episodeDirectory;
  final ValueChanged<FullscreenVideoChoice>? onEpisode;
  final bool commentImages;
  @override
  ConsumerState<SourceMediaViewer> createState() => _SourceMediaViewerState();
}

class _SourceMediaViewerState extends ConsumerState<SourceMediaViewer> {
  late final _layout = _ViewerLayout(widget.work, widget.initial);
  late final _ViewerMediaLoader _media = _ViewerMediaLoader(
    widget.registry,
    widget.work,
    commentImages: widget.commentImages,
    changed: () {
      if (_media.errors.containsKey(_layout.index)) {
        widget.handoff?.invalidate();
      }
      if (mounted) setState(() {});
    },
    onFileReady: _precachePage,
    qualityFailed: (index) {
      if (mounted && index == _layout.index) {
        showWowToast(
          context,
          ht('hSelectedQualityFailedToLoadTheCurrent477'),
          tone: WowToastTone.error,
        );
      }
    },
  );

  void _precachePage(int index, File file) {
    if (!mounted || _session.invalidated || _animation) return;
    unawaited(
      precacheImage(
        _viewerPageImage(widget.work, file, index, handoff: widget.handoff),
        context,
        onError: (_, __) {},
      ),
    );
  }

  String _defaultQuality = '';
  late final _session = _ViewerReadingSession(
    widget.registry,
    widget.work,
    commentImages: widget.commentImages,
    applyBookmark: widget.applyBookmark,
    resume: widget.resume,
    active: () => mounted,
    position: () => ReaderPosition(
      '${widget.work.assets[_layout.index]['id']}',
      _layout.index,
      _layout.fraction,
    ),
    restorePosition: _layout.restorePosition,
    invalidatedChanged: _readerInvalidated,
    reportError: _reportError,
    reportPruneError: (error) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reportError(error);
      });
    },
    readyChanged: _settingsChanged,
  );
  late final _presentation = _ViewerPresentationSession(
    active: () => mounted,
    changed: () => setState(() {}),
  );

  void _reportError(Object error) {
    showWowToast(context, sourceError(error), tone: WowToastTone.error);
  }

  void _readerInvalidated() {
    widget.handoff?.invalidate();
    widget.videoHandoff?.reject();
    _media.invalidate();
    if (!mounted) return;
    setState(() {});
    // Remove modal overlays as well as this viewer; never leave the previous
    // account's media visible beneath a settings sheet or jump dialog.
    final route = ModalRoute.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || route == null || !route.isActive) return;
      final navigator = Navigator.of(context);
      navigator.popUntil((candidate) => candidate == route);
      if (navigator.canPop()) navigator.pop();
    });
  }

  String? _overrideQuality;
  bool _openingEditor = false;
  bool _openingImageSearch = false;
  bool _volumeKeysActive = false;
  bool _keepScreenOnActive = false;

  Future<dynamic> _handleViewerChannelCall(MethodCall call) async {
    if (call.method == 'volumeKey') {
      final direction = call.arguments;
      if (!_layout.volumeKeysEnabled ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      final forward = _layout.preferences['readerInvertVolume'] == true
          ? -1
          : 1;
      if (direction == 'up') {
        _turnMangaPage(-forward);
      } else if (direction == 'down') {
        _turnMangaPage(forward);
      }
    }
  }

  void _turnMangaPage(int delta) {
    if (!mounted ||
        _session.invalidated ||
        !isMangaWork(widget.work) ||
        _video ||
        _animation ||
        widget.work.assets.length <= 1) {
      return;
    }
    final target = (_layout.index + delta).clamp(
      0,
      widget.work.assets.length - 1,
    );
    if (target == _layout.index) return;
    if (_layout.continuous) {
      _layout.continuousPages.jump(ReaderAnchor(target));
      return;
    }
    if (!_layout.pages.hasClients) return;
    if (_layout.preferences['readerAnimateTurn'] == false ||
        MediaQuery.disableAnimationsOf(context)) {
      _layout.pages.jumpToPage(target);
    } else {
      unawaited(
        _layout.pages.animateToPage(
          target,
          duration: WowDesignTokens.fastMotion,
          curve: WowDesignTokens.outQuintEnter,
        ),
      );
    }
  }

  void _syncMangaHardwareControls({bool forceDisable = false}) {
    final activeSurface =
        !forceDisable &&
        mounted &&
        _presentation.surfaceActive &&
        !widget.commentImages &&
        !_session.invalidated;
    final wantVolume = activeSurface && _layout.volumeKeysEnabled;
    final wantKeepOn = activeSurface && _layout.keepScreenOnEnabled;
    if (wantVolume != _volumeKeysActive) {
      _volumeKeysActive = wantVolume;
      viewerPlatformChannel.setMethodCallHandler(
        wantVolume ? _handleViewerChannelCall : null,
      );
      unawaited(setViewerVolumeKeyPaging(wantVolume));
    }
    if (wantKeepOn != _keepScreenOnActive) {
      _keepScreenOnActive = wantKeepOn;
      unawaited(setViewerKeepScreenOn(wantKeepOn));
    }
  }

  bool get _canOpenImageSearch =>
      mounted &&
      _session.ready &&
      !_session.invalidated &&
      !_animation &&
      !_openingImageSearch &&
      !_openingEditor &&
      ModalRoute.of(context)?.isCurrent == true &&
      const {
        'original',
        'large',
        'medium',
        'thumbnail',
        'preview',
      }.contains(_media.loadedQuality[_layout.index] ?? _media.quality);

  Future<void> _searchCurrentPage() async {
    if (!_canOpenImageSearch) {
      return;
    }
    final page = _layout.index;
    final quality = _media.loadedQuality[page] ?? _media.quality;
    setState(() => _openingImageSearch = true);
    try {
      final choice = await showQuickEmbeddedImageSearchSheet(
        context,
        registry: widget.registry,
        previewFile: _media.files[page],
        pageNumber: widget.work.assets.length > 1 ? page + 1 : null,
      );
      if (choice == null || !mounted || _session.invalidated) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SourceImageSearchScreen(
            widget.registry,
            widget.work,
            page: page,
            quality: quality,
            initialEngineIds: choice.engineIds,
            autoSubmit: choice.autoSubmit,
            startWithCrop: choice.startWithCrop,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _openingImageSearch = false);
    }
  }

  bool get _canOpenEditor =>
      mounted &&
      !_openingEditor &&
      !_openingImageSearch &&
      _session.ready &&
      _session.localEditorAllowed &&
      widget.work.assets.isNotEmpty &&
      SourceMediaPolicy(
        widget.registry.cachedDescription(widget.work.instanceId),
      ).forItem(widget.work.mediaItems[_layout.index], SourceMediaUse.edit) &&
      !_session.invalidated &&
      !_animation;

  Future<void> _editCurrentPage() async {
    if (!_canOpenEditor) return;
    // Capture synchronously before any asynchronous work or reader navigation.
    final page = _layout.index;
    final file = _media.files[page];
    final origin = _captureCurrentMedia();
    setState(() => _openingEditor = true);
    try {
      await GalleryMediaHandoff.open(
        context,
        origin: origin,
        builder: (handoff) => SourceImageEditorScreen(
          widget.registry,
          widget.work,
          page,
          loadingImage: file == null ? null : FileImage(file),
          handoff: handoff,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _openingEditor = false);
      } else {
        _openingEditor = false;
      }
    }
  }

  GalleryPreviewOrigin? Function()? _captureMedia;

  GalleryPreviewOrigin? _captureCurrentMedia() {
    if (MediaQuery.disableAnimationsOf(context) ||
        _layout.continuous ||
        !_layout.pages.hasClients ||
        _layout.pages.position.isScrollingNotifier.value ||
        ((_layout.pages.page ?? -1) - _layout.index).abs() > .001) {
      return null;
    }
    final origin = _captureMedia?.call();
    final page = _layout.index;
    origin?.isVisible = () =>
        mounted && !_session.invalidated && _layout.index == page;
    return origin;
  }

  @override
  void deactivate() {
    _presentation.surfaceActive = false;
    _syncMangaHardwareControls(forceDisable: true);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _presentation.surfaceActive = true;
    _syncMangaHardwareControls();
  }

  void _toggleControls() => _presentation.toggleControls();

  Future<void> _toggleFullscreen([double? videoAspectRatio]) async {
    if (widget.initialVideoFullscreen) {
      Navigator.of(context).pop();
      return;
    }
    await _presentation.toggleFullscreen(
      video: _video,
      aspectRatio: videoAspectRatio,
    );
  }

  ({int index, GalleryVideoContinuation playback})? _videoContinuation;

  int? _selectedPart;
  bool get _canChooseEpisodes =>
      _presentation.fullscreen &&
      _video &&
      (galleryVideoParts(widget.work).contains(_layout.index) ||
          (widget.onEpisode != null &&
              (widget.episodeDirectory
                          ?.visibleFor(widget.registry, widget.work.ref)
                          .length ??
                      0) >
                  1));

  Future<void> _chooseEpisode() async {
    if (!_canChooseEpisodes || _session.invalidated) return;
    final before = _layout.index;
    final choice = await showFullscreenEpisodes(
      context,
      registry: widget.registry,
      work: widget.work,
      index: before,
      directory: widget.onEpisode == null ? null : widget.episodeDirectory,
    );
    if (!mounted ||
        choice == null ||
        _session.invalidated ||
        !_presentation.fullscreen ||
        _layout.index != before ||
        ModalRoute.of(context)?.isCurrent != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (!identical(choice.work, widget.work)) {
      if (widget.episodeDirectory?.canOpen(widget.registry, choice.work.ref) ==
          true) {
        widget.onEpisode?.call(choice);
      }
      return;
    }
    if (!_layout.pages.hasClients ||
        _layout.pages.position.isScrollingNotifier.value) {
      return;
    }
    _selectedPart = choice.index;
    _layout.pages.jumpToPage(choice.index);
  }

  void _videoPageChanged(int index) {
    if (_selectedPart != index) _selectedPart = null;
    if ('${widget.work.assets[index]['id']}' != widget.videoHandoff?.assetId) {
      widget.videoHandoff?.retireForPartChange();
    }
    if (_videoContinuation?.index != index) _videoContinuation = null;
    if (_video) _presentation.controls = true;
    _layout.pageChanged(index);
    setState(() {});
    _loadNearby();
    _session.scheduleProgress();
  }

  void _videoCompleted(int index, GalleryVideoContinuation continuation) {
    if (!mounted ||
        _session.invalidated ||
        index != _layout.index ||
        ModalRoute.of(context)?.isCurrent == false ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        !_layout.pages.hasClients ||
        _layout.pages.position.isScrollingNotifier.value) {
      return;
    }
    try {
      final sequence = widget.work.playbackSequence;
      if (sequence?.autoAdvance != true) return;
      final next = continuation.next;
      if (next == null ||
          !continuation.matches(widget.registry, widget.work, next.id)) {
        return;
      }
      final nextIndex = widget.work.assets.indexWhere(
        (asset) => '${asset['id']}' == next.id,
      );
      if (nextIndex < 0) return;
      setState(
        () => _videoContinuation = (index: nextIndex, playback: continuation),
      );
      _layout.pages.jumpToPage(nextIndex);
    } on FormatException {
      // Malformed or incomplete sequences cannot authorize automatic entry.
    }
  }

  void _swipeVideo(int direction) {
    final next = _layout.index + direction;
    if (next >= 0 && next < widget.work.assets.length) {
      unawaited(
        _layout.pages.animateToPage(
          next,
          duration: WowDesignTokens.standardMotion,
          curve: Curves.easeOut,
        ),
      );
    }
  }

  bool _notesBusy = false;
  List<SourceAnnotation>? _notes;
  void _setAnnotationMode(bool enabled) {
    _layout.setAnnotations(enabled);
    setState(() {});
    _loadNearby();
  }

  String? get _annotationOperation => widget.registry
      .cachedDescription(widget.work.instanceId)
      ?.presentation
      .region('viewer')
      .blocks
      .where((b) => b.data['role'] == 'annotations')
      .firstOrNull
      ?.operation;
  Future<void> _toggleAnnotations() async {
    if (_notesBusy) return;
    if (_layout.showAnnotations) {
      _setAnnotationMode(false);
      return;
    }
    setState(() => _notesBusy = true);
    try {
      if (_notes == null) {
        final result = await widget.registry.call(
          widget.work.instanceId,
          _annotationOperation!,
          {'id': widget.work.id},
        );
        _notes = jsonMaps(
          result['annotations'],
        ).take(1000).map(SourceAnnotation.fromJson).toList();
      }
      if (!mounted) return;
      final asset = widget.work.assets[_layout.index];
      final size = _viewerOriginalSize(asset);
      final currentNotes = _notes!
          .where((n) => n.assetId == '${asset['id']}')
          .toList();
      final validNotes = size == null
          ? <SourceAnnotation>[]
          : currentNotes.where((n) => n.fits(size.width, size.height)).toList();
      if (size == null ||
          currentNotes.isEmpty ||
          validNotes.length != currentNotes.length) {
        await showWowFormSheet<void>(
          context: context,
          builder: (_) => SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (currentNotes.isEmpty)
                  Text(ht('hThisWorkHasNoImageAnnotations140')),
                if (currentNotes.isNotEmpty)
                  Text(
                    ht(
                      'hAnnotationsWithUnavailableCoordinatesAreDisplayedAs709',
                    ),
                  ),
                for (final note in currentNotes) GalleryRichText(note.body),
              ],
            ),
          ),
        );
      }
      if (validNotes.isNotEmpty && mounted) {
        _setAnnotationMode(true);
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _notesBusy = false);
    }
  }

  bool get _supportsOriginalSwitch =>
      _session.qualities.contains('large') &&
      _session.qualities.contains('original');
  bool get _animation => jsonMap(widget.work.data['animation']).isNotEmpty;
  bool get _video =>
      widget.work.assets.isNotEmpty &&
      galleryVideoAvailable(widget.registry, widget.work.assets[_layout.index]);
  @override
  void initState() {
    super.initState();
    if (widget.initialVideoFullscreen) {
      _presentation.fullscreen = true;
      _presentation.controls = false;
    }
    widget.videoHandoff?.mount(
      reload: () async {
        if (mounted) await Navigator.of(context).maybePop();
      },
    );
    widget.registry.gallery.addListener(_settingsChanged);
    widget.registry.browsingPolicy.addListener(_loadNearby);
    _session.attach();
    unawaited(_session.initialize());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.videoHandoff?.bindRoute(ModalRoute.of(context));
  }

  void _settingsChanged() {
    if (!_session.ready || _session.invalidated) return;
    if (staticImageWork(widget.work) &&
        _session.accountEpoch !=
            widget.registry.accountVersion(widget.work.instanceId)) {
      return;
    }
    final preferences = widget.registry.gallery.display(widget.work.instanceId);
    if (widget.commentImages) {
      if (_media.quality != 'thumbnail') {
        _layout.configure({
          ...preferences,
          'readerMode': 'ltr',
          'readerFit': 'screen',
        });
        _media.selectQuality('thumbnail');
        _loadNearby();
      }
      if (mounted) setState(() {});
      return;
    }
    final reset = _layout.configure(preferences);
    _syncMangaHardwareControls();
    final preference = '${preferences['fullscreenQuality']}';
    if (_defaultQuality != preference) {
      _defaultQuality = preference;
      _overrideQuality = null;
    }
    final selected = _overrideQuality ?? _defaultQuality;
    final quality =
        _session.qualities.isEmpty || _session.qualities.contains(selected)
        ? selected
        : _session.qualities.contains('large')
        ? 'large'
        : _session.qualities.contains('original')
        ? 'original'
        : _session.qualities.first;
    if (_media.quality == quality) {
      if (reset) _loadNearby();
      if (mounted) setState(() {});
      return;
    }
    _media.selectQuality(quality);
    if (mounted) setState(() {});
    _loadNearby();
  }

  void _loadNearby() {
    if (_animation || !_session.ready || _session.invalidated) return;
    _media.loadNearby(
      _layout.continuous
          ? (_layout.visiblePages.isEmpty
                ? {_layout.index}
                : _layout.visiblePages)
          : {_layout.index},
      preload: !widget.registry.dataSaver(),
    );
  }

  void _toggleOriginal() {
    if (_media.loading.contains(_layout.index)) return;
    if (_media.errors.containsKey(_layout.index)) {
      setState(() => _media.errors.remove(_layout.index));
      unawaited(_media.load(_layout.index));
      return;
    }
    _overrideQuality = _media.quality == 'original' ? 'large' : 'original';
    _settingsChanged();
  }

  void _longPress() {
    if (widget.work.assets.isEmpty) return;
    final isImage = SourceMediaItem.fromJson(
      widget.work.assets[_layout.index],
    ).imageSupported;
    if (!_animation && !isImage) {
      return;
    }
    final hasFile = _media.files.containsKey(_layout.index);
    final canCopy = !_animation && isImage && Platform.isAndroid;
    final canShare = !widget.commentImages && !_animation && isImage;
    if (widget.commentImages) {
      if (!canCopy) return;
      unawaited(
        showWowActionSheet<String>(
          context: context,
          builder: (context) => WowActionSheet(
            sections: [
              WowActionSection(
                title: ht('hActionGroupPrimary'),
                children: [
                  ListTile(
                    leading: const Icon(Icons.copy),
                    title: Text(ht('hCopyImage212')),
                    enabled: hasFile,
                    onTap: () => Navigator.pop(context, 'copy'),
                  ),
                ],
              ),
            ],
          ),
        ).then((choice) {
          if (choice == 'copy' && mounted) unawaited(_copyImage());
        }),
      );
      return;
    }
    unawaited(
      showGallerySaveMenu(
        context,
        ref,
        widget.registry,
        widget.work,
        _layout.index,
        applyBookmark: widget.applyBookmark,
        onCopyImage: canCopy ? _copyImage : null,
        canCopy: hasFile,
        onShareImage: canShare ? () => unawaited(_action(true)) : null,
        canShare: hasFile,
      ),
    );
  }

  Future<void> _copyImage() async {
    final file = _media.files[_layout.index];
    if (file == null) return;
    try {
      await sourcePlatformChannel.invokeMethod<void>('copyImage', {
        'path': file.path,
      });
      if (mounted) {
        showWowToast(context, ht('hImageCopiedPasteItIntoAnApp503'));
      }
    } catch (_) {
      if (mounted) {
        showWowToast(
          context,
          ht('hCopyFailedCheckThatTheImageFormat211'),
          tone: WowToastTone.error,
        );
      }
    }
  }

  Future<void> _action(bool share) async {
    try {
      if (share) {
        final page = _layout.index;
        final instance = widget.work.instanceId;
        final expectedContext = widget.registry.browseSessionContext(instance);
        final file = _media.files[page];
        if (file != null) {
          final cache = await widget.registry.prepareCache();
          final lease = widget.registry.retainMedia(file);
          final shareLease = cache.retainSharingSession();
          try {
            // HTTP cache names intentionally have no extension. Read a bounded
            // header from the already retained current file, without resolving
            // its source again or guessing JPEG from an unknown filename.
            final header = await file
                .openRead(0, 256)
                .expand((bytes) => bytes)
                .toList();
            if (!mounted ||
                _session.invalidated ||
                _layout.index != page ||
                !identical(_media.files[page], file) ||
                ModalRoute.of(context)?.isCurrent != true ||
                expectedContext !=
                    widget.registry.browseSessionContext(instance)) {
              return;
            }
            final mime =
                lookupMimeType(file.path, headerBytes: header) ??
                'application/octet-stream';
            await SharePlus.instance.share(
              ShareParams(files: [XFile(file.path, mimeType: mime)]),
            );
          } finally {
            shareLease.release();
            lease.release();
          }
        }
      } else {
        var format = 'original';
        if (_animation) {
          final result = await showWowActionSheet<String>(
            context: context,
            builder: (context) => WowActionSheet(
              sections: [
                WowActionSection(
                  children: [
                    ListTile(
                      title: Text(ht('hExportGif161')),
                      onTap: () => Navigator.pop(context, 'gif'),
                    ),
                    ListTile(
                      title: Text(ht('hExportOriginalZip165')),
                      onTap: () => Navigator.pop(context, 'original'),
                    ),
                  ],
                ),
              ],
            ),
          );
          if (result == null) return;
          format = result;
        }
        await (await ref.read(sourceDownloadsProvider.future)).enqueue(
          widget.work,
          format: format,
          applyBookmark: widget.applyBookmark,
          assetIds: _animation
              ? null
              : {'${widget.work.assets[_layout.index]['id']}'},
        );
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  Future<void> _saveVideo(
    BuildContext context,
    int index,
    String? variant, {
    bool resaveUnavailable = false,
  }) async {
    if (variant == null) {
      throw FormatException(ht('hNoVideoVersionIsAvailableToSave337'));
    }
    final result = await (await ref.read(sourceDownloadsProvider.future))
        .enqueueVideo(
          widget.work,
          '${widget.work.assets[index]['id']}',
          variant,
          resaveUnavailable: resaveUnavailable,
        );
    if (context.mounted) {
      showDownloadEnqueueFeedback(
        context,
        result,
        resaveUnavailable: () =>
            _saveVideo(context, index, variant, resaveUnavailable: true),
      );
    }
  }

  @override
  void dispose() {
    final asset = widget.work.assets.elementAtOrNull(_layout.index);
    if (asset != null) widget.onVideoExit?.call(widget.work, '${asset['id']}');
    widget.videoHandoff?.close();
    _session.saveOnClose();
    _media.dispose();
    _layout.disposeContinuous();

    if (!widget.initialVideoFullscreen) _presentation.restoreSystemUi();
    _syncMangaHardwareControls(forceDisable: true);
    widget.registry.gallery.removeListener(_settingsChanged);
    widget.registry.browsingPolicy.removeListener(_loadNearby);
    _session.dispose();
    _layout.disposePages();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          _layout.preferences['readerBackground'] == 'theme' &&
              Theme.of(context).brightness == Brightness.light
          ? SystemUiOverlayStyle.dark
          : SystemUiOverlayStyle.light,
      child: PopScope(
        canPop:
            widget.initialVideoFullscreen ||
            !(_video && _presentation.fullscreen),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _video && _presentation.fullscreen) {
            unawaited(_toggleFullscreen());
          }
        },
        child: _buildViewer(context),
      ),
    );
  }

  Widget _buildViewer(BuildContext context) {
    if (_session.invalidated) {
      return Scaffold(
        body: SourceFailure(
          const PluginExecutionException('账号已变化，请重新打开', code: 'auth_changed'),
        ),
      );
    }
    final rating = widget.work.rating?.toLowerCase();
    final masked =
        widget.registry.gallery.display(
              widget.work.instanceId,
            )['restrictedMask'] ==
            true &&
        rating != null &&
        !const {'safe', 'general', 'g', 's', 'all'}.contains(rating);
    final backdrop =
        !_video &&
        !_animation &&
        !masked &&
        !widget.commentImages &&
        !_layout.continuous &&
        !_layout.isManga &&
        _layout.preferences['readerBackground'] != 'theme';
    final controls = _ViewerControls(
      widget.registry,
      widget.work,
      _layout,
      _media,
      _presentation,
      commentImages: widget.commentImages,
      toggleOriginal: _toggleOriginal,
      editCurrentPage: _editCurrentPage,
      canEdit: () => _canOpenEditor,
      wallpaper: _wallpaperAction(context),
      imageSearch: _searchCurrentPage,
      canImageSearch: () => _canOpenImageSearch,
      toggleAnnotations: _toggleAnnotations,
      annotationOperation: _annotationOperation,
      notesBusy: _notesBusy,
      active: () => mounted && !_session.invalidated,
    );
    return Theme(
      data: applySourceBranding(
        Theme.of(context),
        ref.watch(sourceBrandingProvider(widget.work.instanceId)).asData?.value,
      ),
      child: Scaffold(
        backgroundColor: _layout.background(context),
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (backdrop)
              Positioned.fill(
                key: ValueKey((
                  widget.work.ref,
                  widget.registry.browseSessionContext(widget.work.instanceId),
                )),
                child: IgnorePointer(
                  child: CoverBackdrop(
                    file: _media.files[_layout.index],
                    tier: effectiveVisualQualityTier(context, ref),
                  ),
                ),
              ),
            _ViewerCanvas(
              widget.registry,
              widget.work,
              _layout,
              _media,
              _presentation,
              notes: _notes,
              active: () => mounted,
              changed: () => setState(() {}),
              scheduleProgress: _session.scheduleProgress,
              loadNearby: _loadNearby,
              toggleControls: _toggleControls,
              turnPage: _turnMangaPage,
              longPress: _longPress,
              swipeVideo: _swipeVideo,
              videoPageChanged: _videoPageChanged,
              onEpisodes: _canChooseEpisodes ? _chooseEpisode : null,
              selectedPart: _selectedPart,
              videoCompleted: _videoCompleted,
              videoContinuation: _videoContinuation,
              videoHandoff: widget.videoHandoff,
              toggleFullscreen: _toggleFullscreen,
              saveVideo: _saveVideo,
              autoPlayVideo: widget.autoPlayVideo,
              handoff: widget.handoff,
              captureMedia: (capture) => _captureMedia = capture,
              initialVariantAsset: widget.initialVariantId == null
                  ? null
                  : '${widget.work.assets[widget.initial]['id']}',
              initialVariantId: widget.initialVariantId,
            ).build(context),
            if (!_video)
              controls.floatingToolbar(
                context,
                supportsOriginalSwitch: _supportsOriginalSwitch,
              ),
          ],
        ),
      ),
    );
  }

  Widget? _wallpaperAction(BuildContext context) {
    final work = widget.work;
    final page = _layout.index;
    if (!_session.ready ||
        _animation ||
        widget.commentImages ||
        page < 0 ||
        page >= work.assets.length) {
      return null;
    }
    final asset = work.assets[page];
    if (!SourceMediaItem.fromJson(asset).imageSupported ||
        asset['mimeType'] == 'image/gif') {
      return null;
    }
    final registry = widget.registry;
    return WallpaperAction(
      media: WallpaperLocalMedia(registry, work, asset, video: false),
      current: () =>
          mounted &&
          _presentation.surfaceActive &&
          !_session.invalidated &&
          identical(widget.registry, registry) &&
          identical(widget.work, work) &&
          _layout.index == page &&
          ModalRoute.of(context)?.isCurrent != false,
      builder: (context, apply, enqueue) => apply == null
          ? const SizedBox.shrink()
          : Wrap(
              children: [
                IconButton(
                  color: _layout.foreground(context),
                  tooltip: ht('hWallpaperSet'),
                  icon: const Icon(Icons.wallpaper_outlined),
                  onPressed: apply,
                ),
                if (enqueue != null)
                  IconButton(
                    color: _layout.foreground(context),
                    tooltip: ht('hWallpaperQueueAdd'),
                    icon: const Icon(Icons.playlist_add),
                    onPressed: () => WallpaperQueueScreen.open(context, [
                      WallpaperLocalMedia(registry, work, asset, video: false),
                    ], origin: _captureCurrentMedia()),
                  ),
              ],
            ),
    );
  }
}
