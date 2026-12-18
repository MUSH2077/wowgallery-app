import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_deck_motion.dart';
import '../source_host/gallery_preview_origin.dart';
import '../source_host/source_widgets.dart' show SourceImage;
import 'wallpaper_local_media.dart';

class WallpaperPendingDeck extends StatefulWidget {
  const WallpaperPendingDeck({
    super.key,
    required this.selection,
    required this.pending,
    required this.enabled,
    required this.importing,
    required this.handoff,
    this.capsuleOrigin,
    this.addedCounts = const {},
    this.compact = false,
    required this.onAdd,
  });

  final List<WallpaperLocalMedia> selection;
  final List<int> pending;
  final bool enabled;
  final int? importing;
  final GalleryMediaHandoff? handoff;
  final Rect? capsuleOrigin;
  final Map<int, int> addedCounts;
  final bool compact;
  final ValueChanged<int> onAdd;

  static const _width = 144.0;
  static const _height = 152.0;
  static const _compactWidth = 82.0;
  static const _compactHeight = 82.0;

  @override
  State<WallpaperPendingDeck> createState() => _WallpaperPendingDeckState();
}

class _WallpaperPendingDeckState extends State<WallpaperPendingDeck>
    with SingleTickerProviderStateMixin {
  static const _spacing = WowDesignTokens.space8;
  static const _padding = WowDesignTokens.space12;

  double get _width => widget.compact
      ? WallpaperPendingDeck._compactWidth
      : WallpaperPendingDeck._width;
  double get _height => widget.compact
      ? WallpaperPendingDeck._compactHeight
      : WallpaperPendingDeck._height;

  late final _deal =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 560),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) setState(() {});
      });
  final _deckKey = GlobalKey();
  Rect? _capsuleInDeck;
  bool _queuedDeal = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _queuedDeal = true;
      _deal.value = 1;
    } else if (!_queuedDeal) {
      _queuedDeal = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _deal.isCompleted) return;
        final box = _deckKey.currentContext?.findRenderObject();
        if (widget.capsuleOrigin case final origin?
            when box is RenderBox && box.attached && box.hasSize) {
          _capsuleInDeck = Rect.fromPoints(
            box.globalToLocal(origin.topLeft),
            box.globalToLocal(origin.bottomRight),
          );
        }
        _deal.forward();
      });
    }
  }

  @override
  void dispose() {
    _deal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final count = widget.selection.length.clamp(1, 3);
    final ltr = Directionality.of(context) == TextDirection.ltr;
    final titleHeight = widget.compact
        ? 0.0
        : MediaQuery.textScalerOf(context).scale(14) + 12;
    final cardHeight = _height + titleHeight;
    final padding = widget.compact ? WowDesignTokens.space8 : _padding;
    return SizedBox(
      key: _deckKey,
      height: cardHeight + 2 * padding,
      child: LayoutBuilder(
        builder: (context, constraints) => ListView.separated(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          physics: _deal.isCompleted
              ? null
              : const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.symmetric(
            horizontal: WowDesignTokens.space16,
            vertical: padding,
          ),
          itemCount: widget.pending.length,
          separatorBuilder: (_, _) => const SizedBox(width: _spacing),
          itemBuilder: (context, position) {
            final index = widget.pending[position];
            final media = widget.selection[index];
            final artwork = index == 0 ? widget.handoff : null;
            final title = media.work.title.isEmpty
                ? ht('hWallpaperQueueUntitled')
                : media.work.title;
            final addedCount = widget.addedCounts[index] ?? 0;
            final card = _PendingCard(
              title: title,
              width: _width,
              imageHeight: _height,
              titleHeight: titleHeight,
              media: media,
              handoff: artwork,
              flightTarget: true,
              addedCount: addedCount,
              onAdd: widget.enabled ? () => widget.onAdd(index) : null,
            );
            final draggable = LongPressDraggable<int>(
              data: index,
              maxSimultaneousDrags: widget.enabled ? 1 : 0,
              rootOverlay: true,
              hapticFeedbackOnStart: false,
              onDragStarted: HapticFeedback.mediumImpact,
              feedback: Material(
                type: MaterialType.transparency,
                child: Transform.scale(
                  alignment: Alignment.topLeft,
                  scale: reduced ? 1 : 1.08,
                  child: _PendingCard(
                    title: title,
                    width: _width,
                    imageHeight: _height,
                    titleHeight: titleHeight,
                    media: media,
                    handoff: artwork,
                    flightTarget: false,
                    lifted: true,
                    addedCount: addedCount,
                  ),
                ),
              ),
              childWhenDragging: IgnorePointer(
                child: Opacity(opacity: .45, child: card),
              ),
              child: Opacity(
                opacity: widget.importing == index ? .38 : 1,
                child: card,
              ),
            );
            return KeyedSubtree(
              key: ValueKey('wallpaper-pending-$index'),
              child:
                  reduced ||
                      _deal.isCompleted ||
                      index >= count ||
                      artwork != null
                  ? draggable
                  : AnimatedBuilder(
                      animation: _deal,
                      child: draggable,
                      builder: (_, child) {
                        if (widget.capsuleOrigin != null &&
                            _deal.value == 0 &&
                            _capsuleInDeck == null) {
                          return SizedBox(width: _width);
                        }
                        final distance = position * (_width + _spacing);
                        final left = ltr
                            ? WowDesignTokens.space16 + distance
                            : constraints.maxWidth -
                                  WowDesignTokens.space16 -
                                  _width -
                                  distance;
                        final bounds = Rect.fromLTWH(0, 0, _width, cardHeight);
                        final anchor =
                            _capsuleInDeck?.shift(Offset(-left, -padding)) ??
                            Rect.fromCenter(
                              center:
                                  bounds.center -
                                  Offset(ltr ? distance : -distance, 0),
                              width: kCapsuleCardSize,
                              height: kCapsuleCardSize,
                            );
                        final pose = computeDeckDealPose(
                          masterT: _deal.value,
                          closing: false,
                          singleQuickMode: false,
                          depth: count - index - 1,
                          pageDelta: 0,
                          visibleCapsuleCount: count,
                          capsuleAnchorRect: anchor,
                          settledPreviewRect: bounds,
                          settledScale: 1,
                          settledAngle: 0,
                          settledOpacity: 1,
                        );
                        return IgnorePointer(
                          child: Transform.translate(
                            offset: pose.rect.center - bounds.center,
                            child: Transform.rotate(
                              angle: pose.angle,
                              child: Transform.scale(
                                scaleX: pose.rect.width / _width * pose.scale,
                                scaleY:
                                    pose.rect.height / cardHeight * pose.scale,
                                child: child,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _PendingCard extends StatelessWidget {
  const _PendingCard({
    required this.title,
    required this.width,
    required this.imageHeight,
    required this.titleHeight,
    required this.media,
    required this.handoff,
    required this.flightTarget,
    this.lifted = false,
    this.addedCount = 0,
    this.onAdd,
  });

  final String title;
  final double width;
  final double imageHeight;
  final double titleHeight;
  final WallpaperLocalMedia media;
  final GalleryMediaHandoff? handoff;
  final bool flightTarget, lifted;
  final int addedCount;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final icon = Icon(
      media.video ? Icons.movie_outlined : Icons.image_outlined,
      size: 20,
    );
    final handoff = this.handoff;
    return RepaintBoundary(
      child: SizedBox(
        width: width,
        height: imageHeight + titleHeight,
        child: Material(
          elevation: lifted ? 16 : 0,
          color: lifted
              ? colors.secondaryContainer
              : colors.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
            side: lifted
                ? BorderSide(color: colors.primary, width: 2.5)
                : BorderSide(color: colors.outlineVariant, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onAdd,
            child: Column(
              children: [
                SizedBox(
                  height: imageHeight,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (handoff != null)
                        if (flightTarget)
                          handoff.frame(context, fit: BoxFit.cover)
                        else
                          RawImage(
                            image: handoff.origin.image,
                            fit: BoxFit.cover,
                          )
                      else if (media.hasDeviceIdentity)
                        _LocalPendingArtwork(
                          key: ObjectKey(media),
                          media: media,
                          width: width,
                          fallback: icon,
                        )
                      else
                        Center(child: icon),
                      if (media.video)
                        const Positioned(
                          left: 6,
                          top: 6,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Color(0xAA000000),
                              borderRadius: BorderRadius.all(
                                Radius.circular(6),
                              ),
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(3),
                              child: Icon(
                                Icons.videocam_rounded,
                                size: 12,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        right: 5,
                        bottom: 5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: addedCount > 0
                                ? colors.primary
                                : const Color(0xB8000000),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            addedCount > 0 ? '×$addedCount' : '+',
                            style: TextStyle(
                              color: addedCount > 0
                                  ? colors.onPrimary
                                  : Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (titleHeight > 0)
                  SizedBox(
                    height: titleHeight,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LocalPendingArtwork extends StatefulWidget {
  const _LocalPendingArtwork({
    super.key,
    required this.media,
    required this.width,
    required this.fallback,
  });

  final WallpaperLocalMedia media;
  final double width;
  final Widget fallback;

  @override
  State<_LocalPendingArtwork> createState() => _LocalPendingArtworkState();
}

class _LocalPendingArtworkState extends State<_LocalPendingArtwork> {
  late final _allowed = widget.media.allowsDeviceThumbnail();

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final fallback = Center(child: widget.fallback);
    return FutureBuilder<bool>(
      future: _allowed,
      builder: (context, access) => access.data != true
          ? fallback
          : SourceImage(
              registry: media.registry,
              ref: AssetRef(media.work.ref, media.ref.id, quality: 'thumbnail'),
              fit: BoxFit.cover,
              cacheWidth:
                  (widget.width * MediaQuery.devicePixelRatioOf(context))
                      .ceil(),
              loadingPlaceholder: fallback,
              failure: fallback,
            ),
    );
  }
}
