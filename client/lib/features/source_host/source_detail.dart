import 'package:wowgallery/plugins/source_media_policy.dart';
import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';
import '../../plugins/playback_capabilities.dart';
import 'gallery_detail_layout.dart';
import '../wowpaper/wallpaper_local_media.dart';
import '../wowpaper/wallpaper_queue_screen.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/paged_feed_controller.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/work_cover.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/manga_performance_trace.dart';
import '../../library/manga_detail_cache.dart';
import '../../plugins/video_playback_trace.dart';
import 'source_widgets.dart';
import 'creator_route_preview.dart';
import 'web_manga.dart';
import 'source_settings.dart' show SourceLogin;
import '../../plugins/source_auth.dart';
import 'source_session.dart';
import 'gallery_animation.dart';
import 'gallery_viewer.dart';
import 'gallery_video.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_hierarchy_rails.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import 'gallery_inline_video.dart';
import 'gallery_episode_picker.dart';
import 'gallery_series_sheet.dart';
import 'local_media_viewer.dart';
import 'video_parts_picker.dart';
import 'gallery_grid.dart';
import 'gallery_declarative_layouts.dart';
import 'gallery_actions.dart';
import 'gallery_comments.dart';
import 'gallery_interactions.dart';
import 'gallery_creator_header.dart';
import 'gallery_creator_display.dart';
import 'gallery_creator_pages.dart';
import 'wow_creator_tile.dart';
import 'gallery_catalog.dart';
import 'tag_information_page.dart';
import 'gallery_sequence.dart';
import 'gallery_detail_preview.dart';
import 'gallery_detail_transition.dart';
import 'gallery_preview_origin.dart';
import 'gallery_rich_text.dart';
import 'gallery_download_actions.dart';
import 'video_save_sheet.dart';
import 'gallery_detail_info.dart';
import 'source_tag_presentation.dart';
import 'gallery_regions.dart';
import 'host_library_actions.dart';
import 'seen_work_actions.dart';
import 'work_selection_overlay.dart';
import 'work_multipage_prefetcher.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/services.dart';
import 'creator_library_actions.dart';
import 'creator_account_picker.dart';
import '../../library/library_providers.dart' show creatorLibraryProvider;
import '../../plugins/creator_library.dart' show CreatorAccount;
import 'creator_source_profile.dart';
import '../../shared/widgets/wow_toast.dart';

import 'gallery_action_bar.dart';
import 'gallery_remote_action_box.dart';
import 'video_orientation.dart';
import 'video_player_controls.dart'
    show VideoFlowChrome, FlowSleep, VideoFlowMenu, VideoFlowProgress;
import '../../plugins/gallery_continuation.dart';
import '../../plugins/reader_progress.dart';
import '../../core/preferences.dart' show isGlobalIncognitoEnabled;
import 'gallery_reader_layout.dart';

part 'gallery_video_flow.dart';
part 'source_detail_content.dart';
part 'source_detail_actions.dart';
part 'source_detail_presentation.dart';
part 'manga_detail.dart';

class SourceWorkDetail extends ConsumerStatefulWidget {
  const SourceWorkDetail(
    this.workRef, {
    this.sequence,
    this.flow,
    this.returnToPlayer = false,
    this.preview,
    this.transition,
    this.initialAssetId,
    this.videoHandoff,
    this.episodeDirectory,
    this.playSelectedEpisode = false,
    this.onOpened,
    super.key,
  });

  /// Called once after authorized detail content has reached a visible frame.
  final VoidCallback? onOpened;
  final GalleryWorkSequence? sequence;
  final VideoFlowChrome? flow;
  final bool returnToPlayer;
  final GalleryDetailPreview? preview;
  final GalleryDetailTransition? transition;
  final String? initialAssetId;
  final GalleryVideoHandoff? videoHandoff;
  final GalleryEpisodeDirectory? episodeDirectory;
  final bool playSelectedEpisode;
  final WorkRef workRef;
  @override
  ConsumerState<SourceWorkDetail> createState() => _SourceWorkDetailState();
}

class _SourceWorkDetailState extends ConsumerState<SourceWorkDetail>
    with SourceSessionPageGuard<SourceWorkDetail> {
  late final _content = _WorkDetailContent(
    () => widget.workRef,
    routePreview: () => widget.preview,
    transition: () => widget.transition,
    initialAssetId: () => widget.initialAssetId,
    videoHandoff: () => widget.videoHandoff,
    routeEpisodeDirectory: widget.episodeDirectory,
    playSelectedEpisode: widget.playSelectedEpisode,
    registryProvider: () => ref.read(sourceRegistryProvider.future),
    bindSession: bindSourceSession,
    responseCurrent: sourceResponseCurrent,
    active: () => mounted,
    changed: _changed,
    reportError: (error) =>
        showWowToast(context, sourceError(error), tone: WowToastTone.error),
  );
  late final _actions = _WorkDetailActions(
    _content,
    context,
    changed: _changed,
  );

  @override
  String get sessionInstanceId => widget.workRef.instanceId;
  @override
  Future<void> reloadSourceContent() => _content.load();
  @override
  void clearSourceContent() => _content.invalidate();

  @override
  void initState() {
    super.initState();
    widget.transition?.addListener(_changed);
    widget.videoHandoff?.mount(reload: _content.load);
    widget.videoHandoff?.addListener(_changed);
    _content.load(
      previewRegistry: widget.preview == null
          ? null
          : ref.read(sourceRegistryProvider).asData?.value,
    );
  }

  bool _notified = false;
  void _changed() {
    if (!mounted) return;
    setState(() {});
    final opened = widget.onOpened;
    if (opened == null || _notified || _content.work == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _notified ||
          _content.error != null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final work = _content.work;
      final registry = ref.read(sourceRegistryProvider).asData?.value;
      if (work == null ||
          registry == null ||
          work.id != widget.workRef.id ||
          work.instanceId != widget.workRef.instanceId ||
          registry.hidden(work)) {
        return;
      }
      _notified = true;
      opened();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.videoHandoff?.bindRoute(ModalRoute.of(context));
  }

  @override
  void dispose() {
    widget.transition?.removeListener(_changed);
    widget.videoHandoff?.removeListener(_changed);
    widget.videoHandoff?.close();
    _content.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    watchSourceSession();
    return GalleryVideoHandoffScope(
      handoff: widget.videoHandoff,
      child: _WorkDetailPresentation(
        context,
        ref,
        _content,
        _actions,
        widget.sequence,
        flow: widget.flow,
        returnToPlayer: widget.returnToPlayer,
      ).build(),
    );
  }
}

class RelatedWorks extends StatefulWidget {
  const RelatedWorks(
    this.registry,
    this.work, {
    this.videos = false,
    super.key,
  });
  final SourceRegistry registry;
  final WorkRef work;
  final bool videos;
  @override
  State<RelatedWorks> createState() => _RelatedWorksState();
}

class _RelatedWorksState extends State<RelatedWorks> {
  late PagedMediaFeedController<Map<String, dynamic>> _feed;
  late String _sessionContext;
  ScrollPosition? _position;
  bool _visibilityScheduled = false;

  @override
  void initState() {
    super.initState();
    _feed = _createFeed();
    _listen();
  }

  PagedMediaFeedController<Map<String, dynamic>> _createFeed() {
    final work = widget.work;
    final registry = widget.registry;
    final videos = widget.videos;
    final sessionContext = registry.browseSessionContext(work.instanceId);
    final controller = PagedMediaFeedController<Map<String, dynamic>>(
      keyOf: (item) => item['id']?.toString(),
      excludedKeys: {work.id},
      fetchPage: (cursor, cancellation) async {
        final result = await registry.call(work.instanceId, 'related', {
          'id': work.id,
          if (cursor != null) 'cursor': cursor,
        }, cancellation: cancellation);
        if (registry.browseSessionContext(work.instanceId) != sessionContext) {
          cancellation.cancel(
            reason: PluginCancellationReason.selectionChanged,
          );
          return const PagedFeedPage(items: []);
        }
        final filtered = jsonMaps(result['items'])
            .where(
              (item) =>
                  item['id'] != null &&
                  '${item['id']}'.isNotEmpty &&
                  (!videos || item['type'] == 'video'),
            )
            .toList();
        return PagedFeedPage(
          items: filtered,
          nextCursor: result['cursor'],
          metadata: {
            for (final key in [
              'emptyMessage',
              'emptyMessageKey',
              'emptyMessageArgs',
              'notice',
              'noticeKey',
              'noticeArgs',
            ])
              if (result.containsKey(key)) key: result[key],
          },
        );
      },
    );
    controller.addListener(_onFeedChanged);
    return controller;
  }

  void _onFeedChanged() {
    if (!mounted) return;
    setState(() {});
    if (!_feed.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoad());
    }
  }

  void _listen() {
    _sessionContext = widget.registry.browseSessionContext(
      widget.work.instanceId,
    );
    widget.registry.store.addListener(_sessionChanged);
    widget.registry.gallery.addListener(_sessionChanged);
  }

  void _unlisten(SourceRegistry registry) {
    registry.store.removeListener(_sessionChanged);
    registry.gallery.removeListener(_sessionChanged);
  }

  void _sessionChanged() {
    final context = widget.registry.browseSessionContext(
      widget.work.instanceId,
    );
    if (context == _sessionContext) return;
    _sessionContext = context;
    _restart();
  }

  @override
  void didUpdateWidget(covariant RelatedWorks oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry ||
        oldWidget.work.instanceId != widget.work.instanceId ||
        oldWidget.work.id != widget.work.id ||
        oldWidget.videos != widget.videos) {
      _unlisten(oldWidget.registry);
      _listen();
      _restart();
    }
    _scheduleMaybeLoad();
  }

  void _restart() {
    final oldFeed = _feed;
    oldFeed.removeListener(_onFeedChanged);
    oldFeed.dispose();
    _feed = _createFeed();
    setState(() {});
    _scheduleMaybeLoad();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_maybeLoad);
      _position = position;
      _position?.addListener(_maybeLoad);
    }
    _scheduleMaybeLoad();
  }

  void _scheduleMaybeLoad() {
    if (_visibilityScheduled) return;
    _visibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      _maybeLoad();
    });
  }

  void _maybeLoad() {
    if (!mounted || !_feed.canAutoLoad) return;
    if (ModalRoute.isCurrentOf(context) == false) return;
    final screen = MediaQuery.sizeOf(context);
    final position = _position;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) {
      return;
    }
    // Keep initial recommendations out of the primary image/text request path.
    // Once loaded, retain the existing pagination lookahead and page state.
    final lookahead = _feed.hasRequested ? 500.0 : 128.0;
    if (position == null) {
      if (!_feed.hasRequested &&
          (Offset.zero & screen)
              .inflate(lookahead)
              .contains(box.localToGlobal(Offset.zero))) {
        unawaited(_feed.loadNext());
      }
      return;
    }
    if (!position.hasContentDimensions) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport != null &&
        viewport.getOffsetToReveal(box, 1).offset <=
            position.pixels + lookahead) {
      unawaited(_feed.loadNext());
    }
  }

  @override
  void dispose() {
    _unlisten(widget.registry);
    _feed.removeListener(_onFeedChanged);
    _feed.dispose();
    _position?.removeListener(_maybeLoad);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _RelatedVisibility(
    onComposite: _scheduleMaybeLoad,
    child: _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    HostStrings.bind(context);
    final rawMessages = _feed.metadata;
    final messages =
        rawMessages.isNotEmpty &&
            widget.registry.store.metadata(widget.work.instanceId) != null
        ? widget.registry.presentUi(widget.work.instanceId, rawMessages)
        : const <String, dynamic>{};
    final emptyMessage = messages['emptyMessage'] is String
        ? (messages['emptyMessage'] as String).trim()
        : '';
    final notice = messages['notice'] is String
        ? (messages['notice'] as String).trim()
        : '';
    final items = _feed.items;
    if (items.isEmpty &&
        !_feed.loading &&
        _feed.error == null &&
        !_feed.hasMore &&
        emptyMessage.isEmpty &&
        notice.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(
            ht(widget.videos ? 'hRecommendedVideos' : 'hRelatedWorks545'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        CustomScrollView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          slivers: [
            SourceWorkSliver(
              widget.registry,
              widget.work.instanceId,
              items,
              previewContext: _sessionContext,
            ),
          ],
        ),
        if (items.isEmpty &&
            !_feed.loading &&
            _feed.error == null &&
            emptyMessage.isNotEmpty)
          Text(emptyMessage),
        if (!_feed.loading && _feed.error == null && notice.isNotEmpty)
          Text(notice),
        if (_feed.pausedOnEmptyPages && !_feed.loading && _feed.error == null)
          TextButton(
            onPressed: () {
              _feed.resumeFromEmptyPages();
              unawaited(_feed.loadNext());
            },
            child: Text(ht('hContinueLoading265')),
          ),
        if (_feed.loading) const LinearProgressIndicator(),
        if (_feed.error != null)
          SourceFailure(_feed.error!, retry: () => unawaited(_feed.loadNext())),
      ],
    );
  }
}

/// Observe natural composition, including retained layers moving after a sibling
/// changes size. This adds no layer, schedules no frame and changes no scroll state.
class _CreatorShellLoadingBody extends StatelessWidget {
  const _CreatorShellLoadingBody();

  @override
  Widget build(BuildContext context) => const Center(
    child: SizedBox(
      width: 24,
      height: 24,
      child: CircularProgressIndicator(strokeWidth: 2),
    ),
  );
}

class _RelatedVisibility extends SingleChildRenderObjectWidget {
  const _RelatedVisibility({required this.onComposite, required super.child});
  final VoidCallback onComposite;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RelatedVisibilityBox(onComposite);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RelatedVisibilityBox renderObject,
  ) => renderObject.onComposite = onComposite;
}

class _RelatedVisibilityBox extends RenderProxyBox {
  _RelatedVisibilityBox(this.onComposite);
  VoidCallback onComposite;
  VoidCallback? _removeCompositionCallback;

  @override
  void paint(PaintingContext context, Offset offset) {
    _removeCompositionCallback?.call();
    _removeCompositionCallback = context.addCompositionCallback((_) {
      if (attached) onComposite();
    });
    super.paint(context, offset);
  }

  @override
  void detach() {
    _removeCompositionCallback?.call();
    _removeCompositionCallback = null;
    super.detach();
  }
}

class SourceCreator extends ConsumerStatefulWidget {
  const SourceCreator(this.creatorRef, {this.preview, super.key});
  final CreatorRef creatorRef;

  /// Optional detached preview captured at navigation time so the target
  /// `CreatorAvatarHero` and header render on push frame 0 instead of a
  /// full-screen loading spinner.
  final CreatorRoutePreview? preview;
  @override
  ConsumerState<SourceCreator> createState() => _SourceCreatorState();
}

class _SourceCreatorState extends ConsumerState<SourceCreator>
    with SourceSessionPageGuard<SourceCreator> {
  @override
  String get sessionInstanceId => widget.creatorRef.instanceId;
  @override
  Future<void> reloadSourceContent() => _load();
  int _generation = 0;
  @override
  void clearSourceContent() {
    final accessFailure = _registry?.accountAccessFailure(
      widget.creatorRef.instanceId,
    );
    if (accessFailure == null && _registry != null) {
      // Cross-instance session rotation without an actual auth failure:
      // silently reload instead of flashing a spurious error screen.
      unawaited(_load());
      return;
    }
    ++_generation;
    setState(() {
      _creator = null;
      _description = null;
      _error =
          accessFailure ??
          const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    });
  }

  SourceRegistry? _registry;
  Map<String, dynamic>? _creator;
  SourceDescription? _description;
  Object? _error;
  bool _busy = false;
  Animation<double>? _routeAnimation;
  bool _routeSettled = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextAnimation = ModalRoute.of(context)?.animation;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (!identical(nextAnimation, _routeAnimation)) {
      _routeAnimation?.removeStatusListener(_onRouteStatus);
      _routeAnimation = nextAnimation;
      if (_routeAnimation != null &&
          !disableAnimations &&
          !_routeAnimation!.isCompleted) {
        _routeSettled = false;
        _routeAnimation!.addStatusListener(_onRouteStatus);
      } else {
        _routeSettled = true;
      }
    } else if (disableAnimations && !_routeSettled) {
      _routeSettled = true;
    }
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_routeSettled && mounted) {
      setState(() => _routeSettled = true);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _registry?.gallery.removeListener(_changed);
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _creator = null;
      _description = null;
      _error = null;
    });
    try {
      final registry = await ref.read(sourceRegistryProvider.future);
      final sessionVersion = await bindSourceSession();
      if (!sourceResponseCurrent(sessionVersion) || generation != _generation) {
        return;
      }
      _registry?.gallery.removeListener(_changed);
      _registry = registry;
      registry.gallery.addListener(_changed);
      final descriptor = await registry.describe(
        registry.store.find(widget.creatorRef.instanceId),
      );
      if (!sourceResponseCurrent(sessionVersion) || generation != _generation) {
        return;
      }
      setState(() {
        _registry = registry;
        _description = descriptor;
      });
      final creator = await registry.call(
        widget.creatorRef.instanceId,
        'creator',
        {'id': widget.creatorRef.id},
      );
      if (sourceResponseCurrent(sessionVersion) && generation == _generation) {
        setState(() {
          _registry = registry;
          _creator = creator;
          _description = descriptor;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = error);
      }
    }
  }

  Future<void> _action(String operation, Map<String, dynamic> values) async {
    setState(() => _busy = true);
    try {
      await _registry!.call(widget.creatorRef.instanceId, operation, {
        'id': _creator!['id'],
        ...values,
      });
      await _load();
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _page(String operation, {Map<String, dynamic> values = const {}}) =>
      context.push(
        browsePath(widget.creatorRef.instanceId, operation, {
          'id': widget.creatorRef.id,
          ...values,
        }),
        extra: '${_creator!['displayName'] ?? _creator!['name']}',
      );

  Widget _buildPreviewAvatar(
    BuildContext context,
    CreatorRoutePreview preview,
  ) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: colors.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.person_outline, size: 40)),
    );
    final file = preview.cachedAvatarFile;
    final visual = file != null
        ? Image.file(
            file,
            fit: BoxFit.cover,
            cacheWidth: creatorAvatarDecodeWidth(context),
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => placeholder,
          )
        : placeholder;
    final heroTag =
        widget.creatorRef.instanceId.isNotEmpty &&
            widget.creatorRef.id.isNotEmpty
        ? creatorAvatarHeroTag(
            widget.creatorRef.instanceId,
            widget.creatorRef.id,
          )
        : null;
    final avatarChild = ClipOval(child: visual);
    return Container(
      width: 88,
      height: 88,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: colors.surface, shape: BoxShape.circle),
      child: heroTag == null
          ? avatarChild
          : CreatorAvatarHero(
              tag: heroTag,
              shuttleChild: RepaintBoundary(child: visual),
              child: avatarChild,
            ),
    );
  }

  List<Map<String, dynamic>> _shellPages(SourceDescription? descriptor) {
    if (descriptor != null) {
      return descriptor.creatorPages(
        const <String, dynamic>{},
        works: ht('hWork686'),
        bookmarks: ht('hFavorite449'),
      );
    }
    return [
      {'id': 'works', 'operation': 'creatorWorks', 'label': ht('hWork686')},
    ];
  }

  Widget _buildPreviewHeader(
    BuildContext context,
    SourceRegistry? registry,
    CreatorRoutePreview preview,
  ) {
    final hasCover = preview.hasBackground;
    final hasAvatar = preview.hasAvatar || preview.cachedAvatarFile != null;
    final scheme = Theme.of(context).colorScheme;
    final header = registry != null
        ? GalleryCreatorHeader(
            registry,
            widget.creatorRef,
            preview.toPreviewCreatorMap(),
            key: ValueKey(
              'creator-header:${widget.creatorRef.instanceId}:${widget.creatorRef.id}',
            ),
          )
        : (!hasCover && !hasAvatar)
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SizedBox(
              // Unified with-cover template keeps avatarHero at exact target
              // coordinates before the registry or full profile resolves.
              height: hasAvatar ? 224 : 192,
              child: Stack(
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    bottom: hasAvatar ? 32 : 0,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color.alphaBlend(
                                scheme.primaryContainer.withValues(alpha: 0.22),
                                scheme.surfaceContainerHighest,
                              ),
                              scheme.surfaceContainerLow,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (hasAvatar)
                    Positioned(
                      bottom: 0,
                      left: 16,
                      child: _buildPreviewAvatar(context, preview),
                    ),
                ],
              ),
            ),
          );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          if (preview.displayName != null)
            Padding(
              padding: hasCover || hasAvatar
                  ? EdgeInsets.zero
                  : const EdgeInsets.symmetric(horizontal: 48),
              child: Text(
                preview.displayName!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    watchSourceSession();
    if (_error != null) {
      return SourceScaffold(
        instanceId: widget.creatorRef.instanceId,
        immersive: true,
        description: _description,
        resolveDescription: false,
        title: ht('hCreator124'),
        body: SourceFailure(_error!, retry: _load),
      );
    }
    final liveRegistry =
        _registry ?? ref.watch(sourceRegistryProvider).asData?.value;
    final descriptor =
        _description ??
        liveRegistry?.cachedDescription(widget.creatorRef.instanceId);
    final currentSession = liveRegistry?.browseSessionContext(
      widget.creatorRef.instanceId,
    );
    final preview =
        widget.preview != null &&
            widget.preview!.matches(
              widget.creatorRef,
              currentSessionContext: currentSession,
            )
        ? widget.preview
        : null;
    // Render one unified GalleryCreatorPages shell from frame 0 when a preview
    // is available (no separate standalone loading screen). Defer live
    // SourceBrowser mounting until the route transition settles, then fetch
    // creatorWorks in parallel with the creator profile RPC.
    Widget page({
      required String title,
      required Widget body,
      Widget? switcher,
      Widget? bottomRight,
    }) => SourceScaffold(
      instanceId: widget.creatorRef.instanceId,
      immersive: true,
      immersiveTrailing: switcher,
      immersiveBottomRight: bottomRight,
      description: descriptor,
      resolveDescription: false,
      title: title,
      body: body,
    );
    if (_creator == null) {
      final shellPreview =
          preview ?? CreatorRoutePreview(ref: widget.creatorRef);
      final shellPages = _shellPages(descriptor);
      final canLoadWorksInParallel =
          _routeSettled &&
          liveRegistry != null &&
          descriptor != null &&
          (descriptor.parallelCreatorWorks ||
              descriptor.capabilities.supports('creatorWorks')) &&
          shellPages.isNotEmpty;
      return page(
        title: shellPreview.displayName ?? ht('hCreator124'),
        body: GalleryCreatorPages(
          widget.creatorRef,
          key: ValueKey(
            'creator-pages:${widget.creatorRef.instanceId}:${widget.creatorRef.id}',
          ),
          pages: shellPages,
          tabBarStore: liveRegistry?.tabBars,
          header: _buildPreviewHeader(context, liveRegistry, shellPreview),
          profile: const _CreatorShellLoadingBody(),
          pageBodies: canLoadWorksInParallel
              ? null
              : [for (final _ in shellPages) const _CreatorShellLoadingBody()],
        ),
      );
    }
    final value = _registry!.presentUi(
      widget.creatorRef.instanceId,
      _registry!.gallery.entity(
        widget.creatorRef.instanceId,
        'creator',
        _creator!,
      ),
    );
    final caps = _description!.capabilities;
    final origin = _registry!.store.find(widget.creatorRef.instanceId);
    final currentIds = {
      widget.creatorRef.id,
      if (value['id'] != null) '${value['id']}',
      if (value['lookupKey'] != null) '${value['lookupKey']}',
    };
    final accounts = jsonMaps(value['accounts']).where((account) {
      final instanceId = account['instanceId'];
      if (instanceId != null && instanceId != origin.id) return true;
      final sameSource =
          instanceId == origin.id ||
          account['sourceId'] == (origin.sourceId ?? origin.pluginId);
      final sameCreator = [
        account['id'],
        account['lookupKey'],
      ].where((id) => id != null).any((id) => currentIds.contains('$id'));
      return !sameSource || !sameCreator;
    });
    final profileImage = GalleryCreatorImage(widget.creatorRef, value);
    final hasImage =
        profileImage.hasMedia('background') || profileImage.hasMedia('avatar');
    final library = ref.watch(creatorLibraryProvider).asData?.value;
    final generation = _generation;
    Iterable<CreatorAccount> siteAccounts() sync* {
      if (!mounted || generation != _generation) return;
      if (library != null) {
        final saved = _registry!
            .creatorMapping(library)
            .imported(widget.creatorRef, value);
        if (saved != null && !library.isInRecycleBin(saved)) {
          for (final account in saved.accounts) {
            if (account.instanceId == origin.id &&
                (currentIds.contains(account.creatorId) ||
                    account.previousCreatorIds.any(currentIds.contains))) {
              continue;
            }
            yield account;
          }
        }
      }
      for (final raw in accounts) {
        final account = declaredCreatorAccount(_registry!, origin, raw);
        if (account != null) yield account;
      }
    }

    final pages = _description!.creatorPages(
      value,
      works: ht('hWork686'),
      bookmarks: ht('hFavorite449'),
    );
    return page(
      title: '${value['displayName'] ?? value['name']}',
      switcher: CreatorSiteSwitcher(
        registry: _registry!,
        library: library,
        accounts: siteAccounts,
        instanceId: origin.id,
      ),
      bottomRight: AuthorLibraryButton(
        _registry!,
        widget.creatorRef,
        value,
        floatingDock: true,
      ),
      body: GalleryCreatorPages(
        widget.creatorRef,
        key: ValueKey(
          'creator-pages:${widget.creatorRef.instanceId}:${widget.creatorRef.id}',
        ),
        pages: pages,
        tabBarStore: _registry!.tabBars,
        pageBodies: _routeSettled
            ? null
            : [for (final _ in pages) const _CreatorShellLoadingBody()],
        header: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GalleryCreatorHeader(
                _registry!,
                widget.creatorRef,
                value,
                key: ValueKey(
                  'creator-header:${widget.creatorRef.instanceId}:${widget.creatorRef.id}',
                ),
              ),
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact =
                      constraints.maxWidth < 360 ||
                      MediaQuery.textScalerOf(context).scale(14) > 18;
                  final name = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${value['displayName'] ?? value['name']}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      if (value['totalFollowing'] != null)
                        Text(
                          ht('hFollowing24', [value['totalFollowing']]),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  );
                  final actions = [
                    if (_description!.canFollowCreator(value))
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: GalleryFollowButton(
                          _registry!,
                          widget.creatorRef.instanceId,
                          value,
                          compact: compact,
                          settings: galleryLongPressAction(
                            _description,
                            'follow',
                          ),
                        ),
                      ),
                  ];
                  if (!hasImage) {
                    // A text-only profile shares its first line with the
                    // floating controls. Let long actions wrap below it.
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 48),
                          child: name,
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          alignment: WrapAlignment.end,
                          runSpacing: 8,
                          children: actions,
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: name),
                      ...actions,
                    ],
                  );
                },
              ),
              if (('${value['description'] ?? ''}'
                      .replaceAll(RegExp(r'\s+'), ' ')
                      .trim())
                  case final bio when bio.isNotEmpty && bio != '-')
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    bio,
                    key: const ValueKey('creator-header-bio'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
        profile: Padding(
          padding: const EdgeInsets.all(16),
          child: CreatorSourceProfileCard(
            instanceId: origin.id,
            name:
                '${value['displayName'] ?? value['name'] ?? widget.creatorRef.id}',
            sourceName: origin.name,
            profileUrl: '${value['profileUrl'] ?? ''}',
            child: GalleryRegion(
              _registry!,
              _description!,
              widget.creatorRef,
              name: 'creator.profile',
              entity: value,
              defaults: {
                ...creatorProfileSections(
                  context,
                  value,
                  '${value['profileUrl'] ?? ''}',
                ),
                'profile': Column(
                  children: [
                    for (final field in jsonMaps(value['profileFields']))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${field['label']}'),
                        subtitle: SelectableText('${field['value']}'),
                        trailing: WowCopyActionButton(
                          tooltip: ht('hCopy207', [field['label']]),
                          onPressed: () => Clipboard.setData(
                            ClipboardData(text: '${field['value']}'),
                          ),
                        ),
                        onTap: galleryLink('${field['url']}') == null
                            ? null
                            : () => launchUrl(
                                galleryLink('${field['url']}')!,
                                mode: LaunchMode.externalApplication,
                              ),
                      ),
                  ],
                ),
                'actions': Builder(
                  builder: (context) {
                    final scheme = Theme.of(context).colorScheme;
                    final pillStyle = TextButton.styleFrom(
                      backgroundColor: scheme.surfaceContainerHighest,
                      foregroundColor: scheme.onSurface,
                      side: BorderSide(color: scheme.outlineVariant, width: 1),
                      minimumSize: const Size(44, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    );
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (caps.supports('creatorFavorite'))
                            WowPressScale(
                              enabled: !_busy,
                              child: TextButton(
                                style: pillStyle,
                                onPressed: _busy
                                    ? null
                                    : () => _action('creatorFavorite', {}),
                                child: Text(
                                  value['isFollowed'] == true
                                      ? ht('hUnfavorite397')
                                      : ht('hFavoriteCreator451'),
                                ),
                              ),
                            ),
                          for (final form in _description!.actions.where(
                            (a) =>
                                a['scope'] == 'creator' &&
                                a['trigger'] != 'longPress' &&
                                jsonMaps(a['fields']).isNotEmpty &&
                                sourceActionAvailable(
                                  _description!,
                                  a,
                                  scope: 'creator',
                                  entity: value,
                                ),
                          ))
                            WowPressScale(
                              child: TextButton(
                                style: pillStyle,
                                onPressed: () async {
                                  if (await showGalleryAction(
                                        context,
                                        _registry!,
                                        widget.creatorRef,
                                        form,
                                        entity: value,
                                      ) &&
                                      mounted) {
                                    await _load();
                                  }
                                },
                                child: Text('${form['label']}'),
                              ),
                            ),
                          for (final page in jsonMaps(value['pages']))
                            if (isProfileCreatorPage(page) &&
                                page['enabled'] != false &&
                                _description!.canOpenPage(page['operation']))
                              WowPressScale(
                                child: TextButton(
                                  style: pillStyle,
                                  onPressed: () => _page(
                                    '${page['operation']}',
                                    values: jsonMap(page['parameters']),
                                  ),
                                  child: Text('${page['label']}'),
                                ),
                              ),
                          if (caps.supports('subscribe'))
                            WowPressScale(
                              enabled: !_busy,
                              child: TextButton(
                                style: pillStyle,
                                onPressed: _busy
                                    ? null
                                    : () => _action('subscribe', {
                                        'name':
                                            value['displayName'] ??
                                            value['name'],
                                      }),
                                child: Text(ht('hSubscriptions177')),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
                'accounts': Column(
                  children: [
                    for (final account in accounts)
                      Builder(
                        builder: (context) {
                          final target = declaredCreatorAccount(
                            _registry!,
                            origin,
                            account,
                          );
                          final enabled =
                              target != null &&
                              creatorAccountUnavailableReason(
                                    target,
                                    _registry!,
                                  ) ==
                                  null;
                          return ListTile(
                            title: Text('${account['name']}'),
                            subtitle: Text('${account['sourceId']}'),
                            enabled: enabled,
                            onTap: !enabled
                                ? null
                                : () {
                                    if (generation != _generation ||
                                        creatorAccountUnavailableReason(
                                              target,
                                              _registry!,
                                            ) !=
                                            null) {
                                      return;
                                    }
                                    context.push(
                                      creatorPath(
                                        target.instanceId,
                                        target.creatorId,
                                      ),
                                      extra: CreatorRoutePreview.capture(
                                        registry: _registry,
                                        ref: CreatorRef(
                                          target.instanceId,
                                          target.creatorId,
                                        ),
                                        creator: {
                                          'id': target.creatorId,
                                          'displayName':
                                              account['displayName'] ??
                                              account['name'],
                                          'avatarUrl': account['avatarUrl'],
                                          'avatarResource':
                                              account['avatarResource'],
                                          'backgroundUrl':
                                              account['backgroundUrl'],
                                        },
                                      ),
                                    );
                                  },
                          );
                        },
                      ),
                  ],
                ),
              },
            ),
          ),
        ),
      ),
    );
  }
}
