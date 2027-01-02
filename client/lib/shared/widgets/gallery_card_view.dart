import '../../core/design_tokens.dart';
import '../../core/gallery_card_slots.dart';
import 'gallery_card_color.dart';
import 'gallery_density.dart';
import 'gallery_panels.dart';
import '../../core/theme.dart';
import 'motion/wow_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'gallery_scroll_restore.dart';
import 'wow_components.dart';

/// Natural-ratio media already fits its frame; cropping applies to fixed frames.
BoxFit galleryCardMediaFit(bool fixed, BoxFit requested) =>
    fixed ? requested : BoxFit.cover;

typedef GalleryCardTagWidgets = ({Widget cover, Widget footer});

/// Presentation only: callers supply media, labels and already-resolved states.
/// No registry, providers, requests or mutations are needed by the preview.
class GalleryCardView extends StatelessWidget {
  const GalleryCardView({
    required this.settings,
    required this.media,
    required this.title,
    required this.pageCount,
    this.creatorName,
    this.sourceBadge,
    this.repost,
    this.badgeColor,
    this.dynamicColor,
    this.enableBlur = true,
    this.cardData = const {},
    this.cardTags = const {},
    this.listTrailing,
    this.listFooter,
    this.timestamps = const [],
    this.localStates = const [],
    this.statuses = const [],
    this.onTap,
    this.onLongPress,
    this.onCreatorTap,
    super.key,
  });
  final Map<String, dynamic> settings;
  final Widget media;
  final String title;
  final int pageCount;
  final String? creatorName;
  final Widget? sourceBadge, repost;
  final Color? badgeColor;
  final Color? dynamicColor;
  final bool enableBlur;
  final Map<CardSnapSlot, List<Widget>> cardData;
  final Map<String, GalleryCardTagWidgets> cardTags;
  final Widget? listTrailing, listFooter;
  final List<Widget> timestamps, localStates, statuses;
  final VoidCallback? onTap, onLongPress, onCreatorTap;

  Widget? _creator(
    BuildContext context, {
    bool hideCreator = false,
    bool hideSource = false,
  }) {
    final creator =
        !hideCreator && settings['showCreator'] != false && creatorName != null;
    final source =
        !hideSource &&
        settings['showSourceBadge'] != false &&
        sourceBadge != null;
    if (!creator && !source) return null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (repost != null && settings['showMediaBadges'] != false) repost!,
          LayoutBuilder(
            builder: (context, constraints) => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (creator)
                  Expanded(
                    child: InkWell(
                      onTap: onCreatorTap,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Row(
                          children: [
                            const Icon(Icons.person_outline, size: 16),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                creatorName!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  const Spacer(),
                if (source) ...[
                  if (creator) const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: creator
                          ? constraints.maxWidth * .45
                          : constraints.maxWidth,
                    ),
                    child: sourceBadge!,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Widget withOverlays(
    Widget media,
    Map<CardSnapSlot, List<Widget>> slots, {
    Map<CardSnapSlot, CardSlotDirection> directions = const {},
  }) {
    if (!slots.keys.any((key) => key != CardSnapSlot.footer)) return media;
    Widget corner(CardSnapSlot slot, bool trailing) {
      final vertical =
          (directions[slot] ?? CardSlotDirection.horizontal) ==
          CardSlotDirection.vertical;
      final children = slots[slot]!;
      return Flexible(
        child: vertical
            ? Column(
                key: ValueKey('card-slot:${slot.name}'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: trailing
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0) const SizedBox(height: 3),
                    children[i],
                  ],
                ],
              )
            : FittedBox(
                fit: BoxFit.scaleDown,
                alignment: trailing
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Row(
                  key: ValueKey('card-slot:${slot.name}'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < children.length; i++) ...[
                      if (i > 0) const SizedBox(width: 3),
                      children[i],
                    ],
                  ],
                ),
              ),
      );
    }

    return Stack(
      children: [
        media,
        for (final (top, left, right) in const [
          (true, CardSnapSlot.topLeft, CardSnapSlot.topRight),
          (false, CardSnapSlot.bottomLeft, CardSnapSlot.bottomRight),
        ])
          if (slots.containsKey(left) || slots.containsKey(right))
            Positioned(
              left: 6,
              right: 6,
              top: top ? 6 : null,
              bottom: top ? null : 6,
              child: Row(
                mainAxisAlignment:
                    slots.containsKey(left) && slots.containsKey(right)
                    ? MainAxisAlignment.spaceBetween
                    : slots.containsKey(left)
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.end,
                crossAxisAlignment: top
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.end,
                children: [
                  if (slots.containsKey(left)) corner(left, false),
                  if (slots.containsKey(left) && slots.containsKey(right))
                    const SizedBox(width: 4),
                  if (slots.containsKey(right)) corner(right, true),
                ],
              ),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = settings['layout'];
    final effectiveBadgeColor =
        badgeColor ?? Theme.of(context).colorScheme.primary;
    final slots = <CardSnapSlot, List<Widget>>{
      for (final e in cardData.entries) e.key: [...e.value],
    };
    final compact = mode == 'list' || mode == 'post';
    final isImage = mode == 'image';
    bool badgeAllowed(String key) =>
        settings['showMediaBadges'] != false && settings[key] != false;
    bool move(
      String key,
      Widget child, {
      CardSnapSlot fallback = CardSnapSlot.footer,
    }) {
      final target = cardSlot(settings, key, fallback);
      if (target == CardSnapSlot.footer) return false;
      (slots[target] ??= []).add(child);
      return true;
    }

    Widget chip(String text) => WowCoverTag(label: text, tabular: false);
    final showTitle =
        settings['showTitle'] != false &&
        title.trim().isNotEmpty &&
        !move('showTitle', chip(title));
    final movedCreator =
        settings['showCreator'] != false &&
        creatorName != null &&
        move(
          'showCreator',
          GestureDetector(onTap: onCreatorTap, child: chip(creatorName!)),
        );
    final movedSource =
        settings['showSourceBadge'] != false &&
        sourceBadge != null &&
        move('showSourceBadge', sourceBadge!);
    final creator = _creator(
      context,
      hideCreator: movedCreator,
      hideSource: movedSource,
    );
    final movedTime =
        this.timestamps.isNotEmpty &&
        move(
          'showTime',
          DefaultTextStyle.merge(
            style: const TextStyle(
              color: Colors.white,
              shadows: [Shadow(color: Colors.black, blurRadius: 5)],
            ),
            child: Wrap(children: this.timestamps),
          ),
        );
    final timestamps = [
      ...?slots[CardSnapSlot.footer],
      if (!movedTime) ...this.timestamps,
    ];
    final localStates = this.localStates;
    final footerTags = <Widget>[];
    final pages = pageCount > 1 && badgeAllowed('showPageCount')
        ? (
            cover: WowCoverTag(
              label: '${pageCount}P',
              icon: Icons.layers_outlined,
              accentColor: effectiveBadgeColor,
            ),
            footer: WowStatusBadge(
              label: '${pageCount}P',
              icon: Icons.layers_outlined,
              color: effectiveBadgeColor,
            ),
          )
        : null;
    if (localStates.isNotEmpty) {
      final target = cardSlot(
        settings,
        'showLocalStatus',
        compact ? CardSnapSlot.footer : CardSnapSlot.topLeft,
      );
      if (target == CardSnapSlot.footer) {
        if (!isImage) {
          footerTags.add(
            Wrap(spacing: 4, runSpacing: 4, children: localStates),
          );
        }
      } else {
        (slots[target] ??= []).addAll(localStates);
      }
    }
    if (pages != null) {
      final target = cardSlot(settings, 'showPageCount', CardSnapSlot.topRight);
      if (target == CardSnapSlot.footer) {
        if (!isImage) footerTags.add(pages.footer);
      } else {
        (slots[target] ??= []).add(pages.cover);
      }
    }
    for (final entry in cardTags.entries) {
      if (!badgeAllowed(entry.key)) continue;
      final target = cardSlot(settings, entry.key, CardSnapSlot.footer);
      if (target == CardSnapSlot.footer) {
        if (!isImage) footerTags.add(entry.value.footer);
      } else {
        (slots[target] ??= []).add(entry.value.cover);
      }
    }
    final combinedStatuses = [...footerTags, ...statuses];
    final slotDirections = <CardSnapSlot, CardSlotDirection>{
      for (final slot in const [
        CardSnapSlot.topLeft,
        CardSnapSlot.topRight,
        CardSnapSlot.bottomLeft,
        CardSnapSlot.bottomRight,
      ])
        slot: cardSlotDirection(settings, slot),
    };
    // An overlay Stack loosens its non-positioned child. Keep the list
    // frame tight so fixed artwork cannot fall back to its square ratio.
    final media = withOverlays(
      mode == 'list' ? SizedBox.expand(child: this.media) : this.media,
      slots,
      directions: slotDirections,
    );
    Widget wrapBadgeTheme(Widget child) =>
        WowBadgeColorScope(color: effectiveBadgeColor, child: child);
    final tileRadius = (settings['tileRadius'] as num? ?? 24).toDouble();
    final harmonized =
        settings['cardStyle'] == 'dynamicColor' && dynamicColor != null
        ? harmonizeCardSurface(
            dynamicColor!,
            Theme.of(context).brightness,
            WowDesignTokens.of(context),
          )
        : null;
    if (mode == 'post') {
      return wrapBadgeTheme(
        GalleryPanel(
          radius: tileRadius.clamp(10.0, 22.0),
          backgroundColor: harmonized?.surface,
          borderColor: harmonized?.border,
          animateColorDuration: settings['cardStyle'] == 'dynamicColor'
              ? WowDesignTokens.standardMotion
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (creator != null) creator,
                    ...timestamps,
                    if (showTitle)
                      Text(title, maxLines: 4, overflow: TextOverflow.ellipsis),
                    if (combinedStatuses.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: combinedStatuses,
                        ),
                      ),
                  ],
                ),
              ),
              media,
              if (pageCount > 1 && badgeAllowed('showPageCount'))
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text('1/$pageCount'),
                ),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Icon(Icons.more_horiz),
              ),
            ],
          ),
        ),
      );
    }
    if (mode == 'list') {
      // A measured row also accommodates 2x text without ListTile's fixed
      // leading/trailing allocations squeezing the author or source badge.
      final listRadius = tileRadius.clamp(8.0, 20.0);
      return wrapBadgeTheme(
        GalleryPanel(
          radius: listRadius,
          backgroundColor: harmonized?.surface,
          borderColor: harmonized?.border,
          animateColorDuration: settings['cardStyle'] == 'dynamicColor'
              ? WowDesignTokens.standardMotion
              : null,
          child: WowSpringPress(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // Leave space for the download row's two trailing controls.
                      final width =
                          constraints.maxWidth -
                          (listTrailing == null ? 0 : 96);
                      final coverWidth = (width * .44).clamp(0.0, 220.0);
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            key: const ValueKey('gallery-list-cover'),
                            width: coverWidth,
                            height: coverWidth * 9 / 16,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(
                                (listRadius - 4).clamp(6.0, 14.0),
                              ),
                              child: media,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (showTitle)
                                  Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (creator != null) creator,
                                ...timestamps,
                                if (combinedStatuses.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Wrap(
                                      spacing: 4,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: combinedStatuses,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          ?listTrailing,
                        ],
                      );
                    },
                  ),
                ),
                ?listFooter,
              ],
            ),
          ),
        ),
      );
    }
    if (mode == 'image') {
      return wrapBadgeTheme(
        WowSpringPress(onTap: onTap, onLongPress: onLongPress, child: media),
      );
    }
    return wrapBadgeTheme(
      GalleryWorkCard(
        radius: tileRadius,
        cardStyle: '${settings['cardStyle'] ?? 'standard'}',
        dynamicColor: dynamicColor,
        enableBlur: enableBlur,
        media: media,
        title: showTitle ? title : '',
        onTap: onTap,
        onLongPress: onLongPress,
        creator: creator,
        statuses: combinedStatuses,
        metadata: timestamps,
      ),
    );
  }
}

typedef GalleryCardBuilder = Widget Function(BuildContext, int, bool fixed);

/// Uses the same layout priority and narrow-screen limit for real and sample cards.
class GalleryCardSliver extends StatefulWidget {
  /// Capture the mounted sliver rather than an individual card which can be
  /// recycled while another page is fetching the next batch of works.
  static ValueChanged<Object>? returnAnchor(BuildContext context) {
    final state = context.findAncestorStateOfType<_GalleryCardSliverState>();
    return state?._returnTo;
  }

  const GalleryCardSliver({
    required this.settings,
    required this.itemCount,
    required this.cardBuilder,
    this.itemKey,
    this.preserveOnReorder = false,
    super.key,
  }) : sliverBuilder = null;
  const GalleryCardSliver.custom({
    required this.settings,
    required this.itemCount,
    required this.itemKey,
    required this.sliverBuilder,
    required this.preserveOnReorder,
    super.key,
  }) : cardBuilder = null;
  final Map<String, dynamic> settings;
  final int itemCount;
  final GalleryCardBuilder? cardBuilder;
  final bool preserveOnReorder;
  final Widget Function(
    BuildContext context,
    Widget Function(Object identity, Widget child) wrap,
  )?
  sliverBuilder;
  final Object Function(int)? itemKey;
  @override
  State<GalleryCardSliver> createState() => _GalleryCardSliverState();
}

class _GalleryCardSliverState extends State<GalleryCardSliver> {
  final _keys = <Object, GlobalKey>{};
  Object? _anchor;
  Object? _lastAnchor;
  double _anchorY = 0, _sliverOffset = 0;
  double? _restoreOffset;
  int _attempts = 0;
  bool _pending = false;
  Map<String, dynamic> get settings => widget.settings;
  int get itemCount => widget.itemCount;
  Object _identity(int i) => widget.itemKey?.call(i) ?? i;
  Widget _wrap(Object identity, Widget child) {
    final layout = settings['layout'];
    final flipRadius = switch (layout) {
      'list' || 'post' => WowDesignTokens.controlRadius,
      'image' => 0.0,
      _ => (settings['tileRadius'] as num? ?? 24).toDouble(),
    };
    return KeyedSubtree(
      key: _keys.putIfAbsent(identity, GlobalKey.new),
      child: widget.itemKey == null || widget.sliverBuilder != null
          ? child
          : WowFlipItem(id: identity, radius: flipRadius, child: child),
    );
  }

  Widget cardBuilder(BuildContext context, int index, bool fixed) =>
      _wrap(_identity(index), widget.cardBuilder!(context, index, fixed));

  Rect? _rect(Object identity) {
    final box = _keys[identity]?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  int? _pinchedColumns;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final columns = GalleryDensity.maybeOf(context)?.columns;
    if (columns == _pinchedColumns) return;
    _pinchedColumns = columns;
    if (_keys.isEmpty || _sliverOffset < 1) return;
    final viewport = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return;
    final center = viewport.localToGlobal(viewport.size.center(Offset.zero));
    var best = double.infinity;
    for (final id in _keys.keys) {
      final rect = _rect(id);
      if (rect == null) continue;
      final distance = (rect.center - center).distanceSquared;
      if (distance < best) {
        _anchor = _lastAnchor = id;
        _anchorY = rect.top;
        best = distance;
      }
    }
    if (best.isFinite) {
      _attempts = 0;
      _scheduleRestore();
    }
  }

  @override
  void didUpdateWidget(GalleryCardSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    final layoutChanged = oldWidget.settings['layout'] != settings['layout'];
    if (!layoutChanged && (!widget.preserveOnReorder || _sliverOffset < 32)) {
      return;
    }
    final viewport = Scrollable.maybeOf(context)?.context.findRenderObject();
    final top = viewport is RenderBox
        ? viewport.localToGlobal(Offset.zero).dy
        : 0.0;
    final bottom = viewport is RenderBox
        ? top + viewport.size.height
        : MediaQuery.sizeOf(context).height;
    final entries = <(Object, Rect)>[];
    for (var i = 0; i < oldWidget.itemCount; i++) {
      final id = oldWidget.itemKey?.call(i) ?? i;
      final rect = _rect(id);
      if (rect != null && rect.bottom > top && rect.top < bottom) {
        entries.add((id, rect));
      }
    }
    if (entries.isEmpty) return;
    entries.sort((a, b) => a.$2.top.compareTo(b.$2.top));
    final chosen =
        entries.where((entry) => entry.$1 == _lastAnchor).firstOrNull ??
        entries.first;
    if (!layoutChanged) {
      final oldKey = oldWidget.itemKey;
      final newIndex = List.generate(itemCount, _identity).indexOf(chosen.$1);
      if (newIndex < 0 ||
          (newIndex < oldWidget.itemCount &&
              oldKey?.call(newIndex) == chosen.$1)) {
        return;
      }
    }
    _anchor = _lastAnchor = chosen.$1;
    _anchorY = layoutChanged
        ? chosen.$2.top.clamp(top, bottom - 48)
        : chosen.$2.top;
    _attempts = 0;
    _scheduleRestore();
  }

  void _returnTo(Object identity) {
    if (!mounted || !List.generate(itemCount, _identity).contains(identity)) {
      return;
    }
    final size = MediaQuery.sizeOf(context);
    final rect = _rect(identity);
    if (rect != null && rect.top > 80 && rect.bottom < size.height - 90) return;
    _anchor = _lastAnchor = identity;
    _anchorY = (size.height * .24).clamp(80, 300);
    _attempts = 0;
    _scheduleRestore();
  }

  void _scheduleRestore() {
    if (_pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (!mounted || _anchor == null || ++_attempts > 20) return;
      final position = Scrollable.maybeOf(context)?.position;
      if (position == null || position.isScrollingNotifier.value) {
        _anchor = null;
        return;
      }
      final target = _rect(_anchor!);
      double delta;
      if (target != null) {
        delta = target.top - _anchorY;
        if (delta.abs() < 1) {
          _anchor = null;
          return;
        }
      } else {
        final index = List.generate(itemCount, _identity).indexOf(_anchor!);
        if (index < 0) {
          _anchor = null;
          return;
        }
        final mountedCards = <(int, Rect)>[];
        for (var i = 0; i < itemCount; i++) {
          final rect = _rect(_identity(i));
          if (rect != null) mountedCards.add((i, rect));
        }
        if (mountedCards.isEmpty) return;
        mountedCards.sort(
          (a, b) => (a.$1 - index).abs().compareTo((b.$1 - index).abs()),
        );
        final nearest = mountedCards.first;
        final average =
            mountedCards.map((v) => v.$2.height).reduce((a, b) => a + b) /
            mountedCards.length;
        final columns =
            settings['layout'] == 'post' || settings['layout'] == 'list'
            ? 1
            : (MediaQuery.sizeOf(context).width / 190).ceil().clamp(1, 8);
        delta = (index - nearest.$1) * average / columns;
      }
      final next = (position.pixels + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((next - position.pixels).abs() < .5) {
        _anchor = null;
        return;
      }
      // A layout correction avoids user-scroll notifications and pagination
      // callbacks. It changes presentation without replaying the source query.
      setState(() => _restoreOffset = _sliverOffset + next - position.pixels);
      _scheduleRestore();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_keys.length > itemCount + 64) {
      final current = List.generate(itemCount, _identity).toSet();
      _keys.removeWhere((id, _) => !current.contains(id));
    }
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final densityKey = landscape ? 'densityLandscape' : 'densityPortrait';
    final gap = galleryEffectiveSpacing(settings, landscape: landscape);
    final dense = compactCards(settings);
    final extent = galleryCardWidth(settings, landscape: landscape);
    final requested =
        _pinchedColumns ??
        (settings[landscape ? 'columnsLandscape' : 'columnsPortrait'] as num? ??
                0)
            .toInt();
    final isCompactDensity =
        settings[densityKey] == 'compact' &&
        requested == 0 &&
        (settings['columnWidth'] as num? ?? 0) <= 0;
    int? cachedColumns;
    double? cachedGap;
    Widget? cachedSliver;
    final sliver = SliverLayoutBuilder(
      builder: (context, constraints) {
        _sliverOffset = constraints.scrollOffset;
        final columns = galleryColumns(
          constraints.crossAxisExtent,
          extent,
          requested,
          dense: dense,
          compact: isCompactDensity,
          resized:
              _pinchedColumns != null ||
              (settings['columnWidth'] as num? ?? 0) > 0 && requested > 0,
        );
        // Scroll offsets change the constraints every frame. Reuse the child
        // while columns stay the same; render objects still receive new sizes.
        // A parent rebuild resets this cache for new items/settings/callbacks.
        if (cachedColumns == columns && cachedGap == gap) return cachedSliver!;
        final mode = settings['layout'];
        final Widget child;
        if (widget.sliverBuilder case final build?) {
          child = build(context, _wrap);
        } else if (mode == 'list' || mode == 'post') {
          child = SliverList.builder(
            itemCount: itemCount,
            itemBuilder: (context, index) => cardBuilder(context, index, true),
          );
        } else if (mode == 'grid') {
          final rows = (itemCount / columns).ceil();
          child = SliverList.builder(
            itemCount: rows,
            itemBuilder: (context, row) => Padding(
              padding: EdgeInsets.only(bottom: row + 1 < rows ? gap : 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) SizedBox(width: gap),
                    Expanded(
                      child: row * columns + column < itemCount
                          ? cardBuilder(context, row * columns + column, true)
                          : const SizedBox(),
                    ),
                  ],
                ],
              ),
            ),
          );
        } else {
          child = SliverMasonryGrid.count(
            crossAxisCount: columns,
            mainAxisSpacing: gap,
            crossAxisSpacing: gap,
            childCount: itemCount,
            itemBuilder: (context, index) => cardBuilder(context, index, false),
          );
        }
        cachedColumns = columns;
        cachedGap = gap;
        return cachedSliver = SliverMainAxisGroup(
          slivers: [
            if (_restoreOffset != null) GalleryScrollRestore(_restoreOffset!),
            SliverPadding(
              key: const ValueKey('gallery-cards'),
              padding: EdgeInsets.all(gap),
              sliver: child,
            ),
          ],
        );
      },
    );
    final palette = switch (settings['cardPalette']) {
      'paper' => _paper,
      'darkroom' => _darkroom,
      _ => null,
    };
    final styled = Theme(
      data: palette ?? Theme.of(context),
      child: DecoratedSliver(
        decoration: BoxDecoration(color: palette?.scaffoldBackgroundColor),
        sliver: sliver,
      ),
    );
    if (widget.itemKey == null || widget.sliverBuilder != null) return styled;
    return FlipLayoutSwitcher(
      mode: switch (settings['layout']) {
        'list' || 'post' => FlipViewMode.list,
        'grid' => FlipViewMode.grid,
        _ => FlipViewMode.masonry,
      },
      itemKeys: Iterable<int>.generate(itemCount).map(_identity),
      child: styled,
    );
  }

  static final _paper = buildPaperTheme();
  static final _darkroom = buildDarkroomTheme();
}
