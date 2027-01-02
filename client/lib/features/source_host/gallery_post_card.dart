import '../../plugins/gallery_preferences.dart';
import '../../shared/widgets/motion/wow_motion.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/gallery_card_color.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../shared/widgets/wow_components.dart';
import 'external_entity_actions.dart';
import 'gallery_sequence.dart';
import 'gallery_preview_origin.dart';
import 'gallery_post_media_strip.dart';
import 'gallery_rich_text.dart';
import 'gallery_repost_context.dart';
import 'gallery_viewer.dart';
import 'gallery_inline_video.dart';
import 'gallery_video.dart'
    show GalleryVideoContinuation, galleryVideoAvailable;
import 'source_widgets.dart';
import '../../shared/widgets/gallery_card_view.dart';
import 'gallery_card_fields.dart';
import 'primary_navigation.dart';

/// A list record is enough to draw this card. Detail and interaction reads are
/// user intents, never prerequisites for mounting or scrolling the feed.
class GalleryPostCard extends StatefulWidget {
  const GalleryPostCard({
    required this.registry,
    required this.work,
    required this.settings,
    required this.sourceBadge,
    required this.actions,
    required this.onAction,
    required this.onMore,
    required this.onDetail,
    required this.onLongPress,
    this.onCreator,
    this.onDetailFromMedia,
    this.sequence,
    this.onMediaOpening,
    this.timestamps = const [],
    this.cardFields = const [],
    this.badges = const [],
    this.cardTags = const {},
    this.dynamicColor,
    this.unavailable,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final Map<String, dynamic> settings;
  final Widget sourceBadge;
  final List<GalleryEntityAction> actions;
  final ValueChanged<String> onAction;
  final VoidCallback onMore, onDetail;
  final VoidCallback onLongPress;
  final VoidCallback? onCreator;
  final void Function(
    SourceWork,
    int,
    GalleryPreviewOrigin?,
    GalleryPreviewOrigin? Function(String),
  )?
  onDetailFromMedia;
  final GalleryWorkSequence? sequence;
  final VoidCallback? onMediaOpening;
  final List<Widget> timestamps, badges;
  final Map<String, GalleryCardTagWidgets> cardTags;
  final Color? dynamicColor;
  final List<SourceBlock> cardFields;
  final Widget? unavailable;
  @override
  State<GalleryPostCard> createState() => _GalleryPostCardState();
}

class _GalleryPostCardState extends State<GalleryPostCard> {
  late SourceWork _work = widget.work;
  late final String _context = widget.registry.browseSessionContext(
    _work.instanceId,
  );
  late final _changes = Listenable.merge([
    widget.registry.store,
    widget.registry.gallery,
    widget.registry.browsingPolicy,
  ]);
  late PageController _pages;
  bool _initialized = false;
  PluginCancellation? _detail;
  Future<void>? _pendingDetail;
  bool _expanded = false, _invalidated = false, _loading = false;
  bool _opening = false;
  int _openGeneration = 0;
  Object? _error;
  int _page = 0, _stripEpoch = 0;
  ({String assetId, GalleryVideoContinuation playback})? _continuation;
  String? _fullscreenPausedAsset;
  final _captures = <int, GalleryPreviewOrigin? Function()>{};
  GalleryPreviewOrigin? _captureAsset(SourceWork work, String assetId) =>
      _current &&
          _work.instanceId == work.instanceId &&
          _work.id == work.id &&
          _work.assets.elementAtOrNull(_page)?['id']?.toString() == assetId
      ? _captures[_page]?.call()
      : null;
  void _openDetails() {
    if (!_current) return;
    if (widget.onDetailFromMedia case final open?) {
      final work = _work;
      open(
        work,
        _page,
        _captures[_page]?.call(),
        (assetId) => _captureAsset(work, assetId),
      );
    } else {
      widget.onDetail();
    }
  }

  bool get _current =>
      mounted &&
      !_invalidated &&
      widget.registry.browseSessionContext(_work.instanceId) == _context &&
      widget.registry.store.metadata(_work.instanceId)?.enabled == true &&
      widget.registry.packages.isEnabled(
        widget.registry.store.metadata(_work.instanceId)!.pluginId,
      ) &&
      !widget.registry.accountNeedsLogin(_work.instanceId);
  int get _count => math.max(_work.pageCount, _work.assets.length);
  bool get _needsOpenHydration =>
      !_work.mediaComplete ||
      _work.assets.length < _count ||
      (jsonMap(_work.data['animation']).isEmpty &&
          _work.mediaItems.any(
            (media) => media.kind == SourceMediaKind.frameAnimation,
          ));
  Object get _storageKey => ('post-page', _work.instanceId, _work.id, _context);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!PrimaryPageScope.canInteract(context)) _cancelOpen();
    if (_initialized) return;
    _initialized = true;
    final saved = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: _storageKey);
    _page = (saved is int ? saved : 0).clamp(0, math.max(0, _count - 1));
    _pages = PageController(initialPage: _page, keepPage: false);
  }

  void _cancelOpen() {
    _openGeneration++;
    _opening = false;
  }

  @override
  void didUpdateWidget(covariant GalleryPostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings['restrictedMask'] !=
        widget.settings['restrictedMask']) {
      _resetPages();
    }
    const equality = DeepCollectionEquality();
    final before = oldWidget.work, after = widget.work;
    if (equality.equals(before.data, after.data)) return;
    final mediaChanged =
        !equality.equals(before.assets, after.assets) ||
        before.pageCount != after.pageCount ||
        before.mediaComplete != after.mediaComplete ||
        before.rating != after.rating ||
        !equality.equals(before.data['animation'], after.data['animation']);
    if (!mediaChanged) {
      // Apply only changed list metadata; retain attachments learned on demand.
      const mediaKeys = {
        'assets',
        'pageCount',
        'mediaComplete',
        'rating',
        'animation',
      };
      final updated = Map<String, dynamic>.of(_work.data);
      for (final key in before.data.keys) {
        if (!mediaKeys.contains(key) && !after.data.containsKey(key)) {
          updated.remove(key);
        }
      }
      for (final entry in after.data.entries) {
        if (!mediaKeys.contains(entry.key) &&
            !equality.equals(before.data[entry.key], entry.value)) {
          updated[entry.key] = entry.value;
        }
      }
      _work = SourceWork.fromJson(after.instanceId, updated);
      return;
    }
    _cancelOpen();
    _detail?.cancel();
    _detail = null;
    _pendingDetail = null;
    _loading = false;
    _error = null;
    _replaceWork(widget.work);
  }

  void _replaceWork(SourceWork work) {
    final ratingChanged = _work.rating != work.rating;
    _work = work;
    final nextPage = _page.clamp(0, math.max(0, _count - 1)).toInt();
    if (ratingChanged || _count > 1) {
      // The rating key or a newly shown mask replaces the media subtree.
      // A fresh controller must start at the selected attachment on reattach.
      _page = nextPage;
      _resetPages();
    } else if (nextPage != _page) {
      _page = nextPage;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.hasClients) _pages.jumpToPage(_page);
      });
    }
  }

  void _resetPages() {
    _stripEpoch++;
    final previous = _pages;
    _pages = PageController(initialPage: _page, keepPage: false);
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
  }

  @override
  void initState() {
    super.initState();
    _changes.addListener(_check);
  }

  void _check() {
    if (!_current && !_invalidated) {
      _invalidated = true;
      _detail?.cancel();
      if (mounted) setState(() {});
    }
  }

  Future<void> _complete() {
    if (!_current) return Future.value();
    final pending = _pendingDetail;
    if (pending != null) return pending;
    final request = _hydrate();
    _pendingDetail = request;
    return request.whenComplete(() {
      if (identical(_pendingDetail, request)) _pendingDetail = null;
    });
  }

  Future<void> _hydrate() async {
    final cancel = _detail = PluginCancellation();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await widget.registry.call(_work.instanceId, 'getWork', {
        'id': _work.id,
      }, cancellation: cancel);
      if (!_current || cancel.isCancelled) return;
      final complete = SourceWork.fromJson(_work.instanceId, raw);
      if (complete.instanceId != _work.instanceId ||
          complete.id != _work.id ||
          !complete.mediaComplete ||
          complete.assets.length <= _page) {
        throw PluginExecutionException(
          ht('hPostMediaUnavailable'),
          code: 'content',
        );
      }
      setState(() => _replaceWork(complete));
    } catch (error) {
      if (_current && !cancel.isCancelled) setState(() => _error = error);
    } finally {
      if (_current && identical(_detail, cancel)) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _openMedia(GalleryPreviewOrigin? Function() capture) async {
    if (!_current || _opening || !PrimaryPageScope.canInteract(context)) {
      return;
    }
    _opening = true;
    final generation = ++_openGeneration;
    final requestedPage = _page;
    try {
      if (_needsOpenHydration) await _complete();
      if (!mounted ||
          !_current ||
          generation != _openGeneration ||
          _page != requestedPage ||
          !PrimaryPageScope.canInteract(context) ||
          _page >= _work.assets.length) {
        return;
      }
      if (_needsOpenHydration) {
        setState(
          () => _error = PluginExecutionException(
            ht('hPostMediaUnavailable'),
            code: 'content',
          ),
        );
        return;
      }
      // The card remains mounted beneath the viewer, keeping page and list state.
      widget.onMediaOpening?.call();
      final work = _work, index = _page;
      final assetId = work.assets[index]['id']?.toString();
      GalleryPreviewOrigin? currentPixels() =>
          mounted && _current && _page == index
          ? (_captures[index] ?? capture)()
          : null;
      await openGalleryViewer(
        context,
        widget.registry,
        work,
        index,
        sequence: widget.sequence,
        origin: currentPixels(),
        returnCapture: () => _page == index && assetId != null
            ? _captureAsset(work, assetId)
            : null,
      );
    } finally {
      if (generation == _openGeneration) _opening = false;
    }
  }

  void _select(
    int index, {
    bool align = false,
    bool refresh = false,
    GalleryVideoContinuation? continuation,
  }) {
    if (!_current || _page == index && !refresh) return;
    _cancelOpen();
    PageStorage.maybeOf(
      context,
    )?.writeState(context, index, identifier: _storageKey);
    setState(() {
      _page = index;
      _continuation = continuation == null
          ? null
          : (
              assetId: SourceMediaItem.fromJson(_work.assets[index]).id,
              playback: continuation,
            );
      if (align) _stripEpoch++;
    });
  }

  void _stripChanged(int index) {
    if (!_current) return;
    _select(index);
    if (index >= _work.assets.length) unawaited(_complete());
  }

  void _videoCompleted(int index, GalleryVideoContinuation continuation) {
    if (!_current || index != _page) return;
    SourcePlaybackSequence? sequence;
    try {
      sequence = _work.playbackSequence;
    } on FormatException {
      return;
    }
    if (sequence?.autoAdvance != true) return;
    final next = continuation.next;
    if (next == null) return;
    final nextIndex = _work.assets.indexWhere(
      (asset) => SourceMediaItem.fromJson(asset).id == next.id,
    );
    if (nextIndex >= 0) {
      _select(nextIndex, align: true, continuation: continuation);
    }
  }

  double _ratioFor(Map<String, dynamic> asset) {
    final width = (asset['width'] as num?)?.toDouble() ?? 0;
    final height = (asset['height'] as num?)?.toDouble() ?? 0;
    return width.isFinite && height.isFinite && width > 0 && height > 0
        ? width / height
        : 1;
  }

  Widget _media(BuildContext context, int index, Size size) {
    if (index >= _work.assets.length) {
      return Center(
        child: IconButton(
          onPressed: _loading ? null : _complete,
          tooltip: ht(_error == null ? 'hPostLoadMedia' : 'hPostRetryMedia'),
          icon: const Icon(Icons.photo_library_outlined),
        ),
      );
    }
    final asset = _work.assets[index];
    final media = SourceMediaItem.fromJson(asset);
    if (galleryVideoAvailable(widget.registry, asset)) {
      return GalleryInlineVideo(
        widget.registry,
        _work,
        asset,
        key: ValueKey(('post-video', _context, media.id)),
        autoPlay: _fullscreenPausedAsset != media.id,
        active: index == _page,
        showPosterPlayControl: false,
        showPosterDuration: false,
        onSelected: () => _select(index),
        continuation: _continuation?.assetId == media.id
            ? _continuation?.playback
            : null,
        onCompleted: (preferences) => _videoCompleted(index, preferences),
        onFullscreenPartReturned: (work, assetId) {
          if (!_current ||
              work.id != _work.id ||
              work.instanceId != _work.instanceId) {
            return;
          }
          final selected = work.assets.indexWhere(
            (asset) => '${asset['id']}' == assetId,
          );
          if (selected < 0) return;
          _work = work;
          _fullscreenPausedAsset = assetId;
          _select(selected, align: true, refresh: true);
        },
      );
    }
    final thumbnail = sourceThumbnailHint(asset);
    return GalleryPreviewAnchor(
      media: Stack(
        fit: StackFit.expand,
        children: [
          if (media.previewSupported || thumbnail != null)
            _PostImage(
              widget.registry,
              _work,
              media.previewSupported
                  ? asset
                  : {...asset, 'thumbnailResource': thumbnail},
              key: ValueKey(
                '${_work.ref.toJson()}/${asset['id']}/${widget.settings['previewQuality']}',
              ),
              quality:
                  !_work.mediaComplete ||
                      !media.previewSupported ||
                      widget.settings['previewQuality'] == 'medium'
                  ? 'thumbnail'
                  : '${widget.settings['previewQuality']}',
              width: (size.width * MediaQuery.devicePixelRatioOf(context))
                  .ceil()
                  .clamp(1, 1600),
              height: (size.height * MediaQuery.devicePixelRatioOf(context))
                  .ceil()
                  .clamp(1, 1600),
            )
          else if (media.kind == SourceMediaKind.video)
            const Center(child: Icon(Icons.image_not_supported_outlined))
          else
            Center(child: Text(media.label)),
          if (media.kind != SourceMediaKind.video &&
              (media.kind != SourceMediaKind.image ||
                  jsonMap(_work.data['animation']).isNotEmpty))
            const Center(child: Icon(Icons.play_circle_outline, size: 48)),
        ],
      ),
      builder: (image, capture) {
        if (index == _page) {
          _captures.clear();
          _captures[index] = capture;
        }
        return Semantics(
          button: true,
          label: ht('hPostOpenMedia'),
          child: WowSpringPress(
            key: ValueKey('post-media:$index'),
            onTap: () {
              _select(index, align: true);
              unawaited(_openMedia(capture));
            },
            onLongPress: () {
              if (_current) widget.onLongPress();
            },
            child: image,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    if (!_current) {
      return widget.unavailable ??
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(ht('hPostContextChanged')),
            ),
          );
    }
    // Hydrating attachments must not insert a longer detail body above the
    // page the user is swiping. Header/text continue to reflect the list record.
    final creator = widget.work.creator;
    final name = '${creator['displayName'] ?? creator['name'] ?? ''}'.trim();
    final title = widget.work.titleIsDescription
        ? ''
        : sourcePlainText('${widget.work.data['title'] ?? ''}').trim();
    final body = sourcePlainText(
      widget.work.descriptionHtml ?? widget.work.description ?? '',
    ).trim();
    final asset =
        _work.assets.elementAtOrNull(_page) ?? widget.work.assets.firstOrNull;
    final activeMedia = asset == null ? null : SourceMediaItem.fromJson(asset);
    final activeVideo = activeMedia?.kind == SourceMediaKind.video;
    final cardData = galleryCardMetadata(
      context,
      widget.work,
      widget.cardFields,
      widget.settings,
      video: activeVideo,
      includeFallbackVideoMetrics: galleryIncludeFallbackVideoMetrics(
        widget.registry.cachedDescription(widget.work.instanceId),
        video: activeVideo,
      ),
      activeMedia: activeMedia,
    );
    final overlaySlots = <CardSnapSlot, List<Widget>>{
      for (final e in cardData.entries) e.key: [...e.value],
    };
    final footerTags = <Widget>[];
    if (_count > 1 &&
        GalleryPreferences.badgeVisible(widget.settings, 'showPageCount')) {
      final target = cardSlot(
        widget.settings,
        'showPageCount',
        CardSnapSlot.topRight,
      );
      if (target == CardSnapSlot.footer) {
        footerTags.add(
          WowStatusBadge(label: '${_count}P', icon: Icons.layers_outlined),
        );
      } else {
        (overlaySlots[target] ??= []).add(
          WowCoverTag(label: '${_count}P', icon: Icons.layers_outlined),
        );
      }
    }
    for (final entry in widget.cardTags.entries) {
      if (!GalleryPreferences.badgeVisible(widget.settings, entry.key)) {
        continue;
      }
      final target = cardSlot(widget.settings, entry.key, CardSnapSlot.footer);
      if (target == CardSnapSlot.footer) {
        footerTags.add(entry.value.footer);
      } else {
        (overlaySlots[target] ??= []).add(entry.value.cover);
      }
    }
    final slotDirections = <CardSnapSlot, CardSlotDirection>{
      for (final slot in const [
        CardSnapSlot.topLeft,
        CardSnapSlot.topRight,
        CardSnapSlot.bottomLeft,
        CardSnapSlot.bottomRight,
      ])
        slot: cardSlotDirection(widget.settings, slot),
    };
    final harmonized =
        widget.settings['cardStyle'] == 'dynamicColor' &&
            widget.dynamicColor != null
        ? harmonizeCardSurface(
            widget.dynamicColor!,
            Theme.of(context).brightness,
            WowDesignTokens.of(context),
          )
        : null;
    final width = (asset?['width'] as num?)?.toDouble() ?? 0;
    final height = (asset?['height'] as num?)?.toDouble() ?? 0;
    final ratio = width > 0 && height > 0 ? width / height : 1.0;
    return GalleryPanel(
      radius: (widget.settings['tileRadius'] as num? ?? 24).toDouble().clamp(
        10.0,
        22.0,
      ),
      backgroundColor: harmonized?.surface,
      borderColor: harmonized?.border,
      animateColorDuration: widget.settings['cardStyle'] == 'dynamicColor'
          ? WowDesignTokens.standardMotion
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _openDetails();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.settings['showMediaBadges'] != false)
                    GalleryRepostContext(widget.work),
                  if (widget.settings['showCreator'] != false &&
                      name.isNotEmpty)
                    Row(
                      children: [
                        if (creator['avatarUrl'] != null ||
                            creator['avatarResource'] != null)
                          InkWell(
                            key: const Key('post-creator-avatar'),
                            onTap: widget.onCreator == null
                                ? null
                                : () {
                                    if (_current) widget.onCreator!();
                                  },
                            child: SizedBox.square(
                              dimension: 48,
                              child: Center(
                                child: SizedBox.square(
                                  dimension: 32,
                                  child: ClipOval(
                                    child: _PostImage(
                                      widget.registry,
                                      _work,
                                      {
                                        'id': 'avatar',
                                        'thumbnailUrl': creator['avatarUrl'],
                                        'thumbnailResource':
                                            creator['avatarResource'],
                                      },
                                      quality: 'thumbnail',
                                      width: 64,
                                      height: 64,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Flexible(
                          child: InkWell(
                            key: const Key('post-creator-name'),
                            onTap: widget.onCreator == null
                                ? null
                                : () {
                                    if (_current) widget.onCreator!();
                                  },
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Align(
                                widthFactor: 1,
                                heightFactor: 1,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textWidthBasis: TextWidthBasis.longestLine,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (widget.settings['showSourceBadge'] != false)
                    widget.sourceBadge,
                  ...?overlaySlots[CardSnapSlot.footer],
                  ...widget.timestamps,
                  if (widget.badges.isNotEmpty || footerTags.isNotEmpty)
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [...widget.badges, ...footerTags],
                    ),
                  if (widget.settings['showTitle'] != false &&
                      (title.isNotEmpty || body.isNotEmpty)) ...[
                    const SizedBox(height: 8),
                    _text(title, body),
                  ],
                ],
              ),
            ),
            if (_count > 0)
              LayoutBuilder(
                builder: (context, constraints) => GalleryRestrictedPreview(
                  widget.registry,
                  _work,
                  key: ValueKey(_work.rating),
                  compact: true,
                  child: GalleryCardView.withOverlays(
                    _count > 1
                        ? GalleryPostMediaStrip(
                            key: ValueKey((
                              _work.instanceId,
                              _work.id,
                              _context,
                              _stripEpoch,
                            )),
                            count: _count,
                            ratios: _work.assets.map(_ratioFor).toList(),
                            initialPage: _page,
                            onPageChanged: _stripChanged,
                            itemBuilder: _media,
                          )
                        : SizedBox(
                            height: constraints.maxWidth / ratio,
                            child: PageView.builder(
                              controller: _pages,
                              itemCount: 1,
                              itemBuilder: (context, _) => _media(
                                context,
                                0,
                                Size(
                                  constraints.maxWidth,
                                  constraints.maxWidth / ratio,
                                ),
                              ),
                            ),
                          ),
                    overlaySlots,
                    directions: slotDirections,
                  ),
                ),
              ),
            if (_count > 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Semantics(
                      liveRegion: true,
                      label: ht('hPostPages', ['${_page + 1}', '$_count']),
                      child: Text('${_page + 1}/$_count'),
                    ),
                    if (_work.assets.length < _count) _detailControl(),
                  ],
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  sourceError(_error!),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final action in widget.actions)
                  IconButton(
                    tooltip: action.label,
                    icon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        action.icon,
                        if (jsonMap(widget.work.data['stats'])[action.countKey]
                            case final Object count) ...[
                          const SizedBox(width: 4),
                          Text(HostStrings.value(count)),
                        ],
                      ],
                    ),
                    isSelected: action.selected,
                    onPressed: action.enabled
                        ? () {
                            if (_current) widget.onAction(action.value!);
                          }
                        : null,
                  ),
                // A count supplied with the post is independent of permission
                // to open its thread. Do not turn it into an enabled action.
                for (final (key, icon, label) in [
                  if (!widget.actions.any((a) => a.countKey == 'replies'))
                    ('replies', Icons.chat_bubble_outline, ht('hReply250')),
                  ('views', Icons.bar_chart_outlined, ht('hBrowse323')),
                ])
                  if (jsonMap(widget.work.data['stats'])[key]
                      case final Object count)
                    Tooltip(
                      message: label,
                      child: Semantics(
                        label: '$label ${HostStrings.value(count)}',
                        excludeSemantics: true,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(icon),
                              const SizedBox(width: 4),
                              Text(HostStrings.value(count)),
                            ],
                          ),
                        ),
                      ),
                    ),
                IconButton(
                  tooltip: ht('hWorkMenu689'),
                  onPressed: widget.onMore,
                  icon: const Icon(Icons.more_horiz),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _text(String title, String body) => LayoutBuilder(
    builder: (context, constraints) {
      final titleStyle = Theme.of(context).textTheme.titleMedium!;
      final bodyStyle = DefaultTextStyle.of(context).style;
      bool overflow(String value, TextStyle style, int lines) {
        if (value.length > 4000) return true;
        final painter = TextPainter(
          text: TextSpan(text: value, style: style),
          maxLines: lines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        );
        try {
          painter.layout(maxWidth: constraints.maxWidth);
          return painter.didExceedMaxLines;
        } finally {
          painter.dispose();
        }
      }

      final hasTitle = title.isNotEmpty && title != body;
      final expandable =
          hasTitle && overflow(title, titleStyle, 2) ||
          overflow(body, bodyStyle, 4);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: _openDetails,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hasTitle)
                  Text(
                    title,
                    maxLines: _expanded ? null : 2,
                    overflow: _expanded ? null : TextOverflow.ellipsis,
                    style: titleStyle,
                  ),
                if (body.isNotEmpty)
                  if (widget.work.descriptionHtml case final String html)
                    GalleryRichText(
                      html,
                      baseUrl: widget.work.pageUrl,
                      registry: widget.registry,
                      reference: widget.work.ref,
                      selectable: false,
                      onTap: _openDetails,
                      maxLines: _expanded ? null : 4,
                      overflow: _expanded ? null : TextOverflow.ellipsis,
                      linkColor: Colors.blue,
                      underlineLinks: false,
                    )
                  else
                    Text(
                      body,
                      maxLines: _expanded ? null : 4,
                      overflow: _expanded ? null : TextOverflow.ellipsis,
                    ),
              ],
            ),
          ),
          if (expandable)
            TextButton(
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Text(ht(_expanded ? 'hPostCollapse' : 'hPostExpand')),
            ),
        ],
      );
    },
  );

  Widget _detailControl() => _loading
      ? Padding(
          padding: const EdgeInsets.all(12),
          child: Semantics(
            label: ht('hPostLoadingMedia'),
            child: const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        )
      : TextButton(
          onPressed: _complete,
          child: Text(
            ht(_error == null ? 'hPostLoadMedia' : 'hPostRetryMedia'),
          ),
        );

  @override
  void dispose() {
    _detail?.cancel();
    _changes.removeListener(_check);
    if (_initialized) _pages.dispose();
    super.dispose();
  }
}

/// A lazy page owns its read/decode subscription. Disposing an offscreen page
/// cancels it, even when a non-cooperative source completes its future later.
class _PostImage extends StatefulWidget {
  const _PostImage(
    this.registry,
    this.work,
    this.asset, {
    super.key,
    required this.quality,
    required this.width,
    required this.height,
    this.fit = BoxFit.contain,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final Map<String, dynamic> asset;
  final String quality;
  final int width, height;
  final BoxFit fit;
  @override
  State<_PostImage> createState() => _PostImageState();
}

class _PostImageState extends State<_PostImage> {
  final _cancel = CancelToken();
  @override
  Widget build(BuildContext context) => SourceImage(
    registry: widget.registry,
    ref: AssetRef(
      widget.work.ref,
      '${widget.asset['id']}',
      quality: widget.quality,
    ),
    asset: widget.asset,
    acceptedWork: widget.work,
    cancellation: _cancel,
    cacheWidth: widget.width,
    cacheHeight: widget.height,
    firstFrameOnly: true,
    fit: widget.fit,
  );
  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }
}
