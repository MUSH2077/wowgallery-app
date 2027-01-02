import '../../shared/widgets/gallery_density.dart';
import '../../core/mood_presets.dart';
import '../../core/haptics.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/gallery_card_color.dart';
import '../../shared/widgets/gallery_card_view.dart';
import '../../shared/widgets/gallery_source_label.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_motion_kit.dart';
import '../../shared/widgets/wow_toast.dart';
import 'gallery_card_preview.dart';
import 'settings_location.dart';
import 'gallery_card_fields.dart';
import '../../plugins/gallery_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Stage 1: Full-page Browsing Experience Editor.
/// Opens directly into a live interactive sample feed where the user can:
/// - Switch overall feed layout, density, cover fit, and columns live
/// - Pinch anywhere on the feed to resize card width smoothly
/// - Double-tap ANY sample card to smoothly fly into Stage 2 ([CardCanvasEditorScreen])
///   with a symmetric bidirectional Hero + scale/fade transition.
class BrowsingExperienceEditorScreen extends StatefulWidget {
  const BrowsingExperienceEditorScreen(
    this.registry, {
    this.instanceId,
    this.description,
    super.key,
  });

  final SourceRegistry registry;
  final String? instanceId;
  final SourceDescription? description;

  @override
  State<BrowsingExperienceEditorScreen> createState() =>
      _BrowsingExperienceEditorScreenState();
}

class _BrowsingExperienceEditorScreenState
    extends State<BrowsingExperienceEditorScreen> {
  double? _pinchBaseWidth;
  double? _draftWidth;
  bool _pinching = false;

  bool get _defaults => widget.instanceId == null;

  Map<String, dynamic> get _committed => _defaults
      ? widget.registry.gallery.defaultDisplay
      : widget.registry.gallery.display(widget.instanceId!);

  Future<void> _change(String key, dynamic value) => _changeAll({key: value});
  Future<void> _changeAll(Map<String, dynamic> values) async {
    try {
      final gallery = widget.registry.gallery;
      if (_defaults) {
        await gallery.changeDefaults(values);
      } else {
        await gallery.changeDisplay(widget.instanceId!, values);
      }
    } catch (_) {
      if (mounted) {
        showWowToast(
          context,
          ht('hCouldNotSaveDisplaySettingsTryAgain539'),
          tone: WowToastTone.error,
        );
      }
    }
  }

  double _effectiveWidth(Map<String, dynamic> values) =>
      _draftWidth ??
      galleryCardWidth(
        values,
        landscape: MediaQuery.orientationOf(context) == Orientation.landscape,
      );

  Future<void> _openCardCanvas(int sampleIndex) async {
    WowHaptics.selectionClick();
    final reduced = MediaQuery.disableAnimationsOf(context);
    await Navigator.of(context).push<void>(
      wowBidirectionalRoute<void>(
        reducedMotion: reduced,
        useScale: true,
        builder: (_) => CardCanvasEditorScreen(
          registry: widget.registry,
          instanceId: widget.instanceId,
          description: widget.description,
          sampleIndex: sampleIndex,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.registry.gallery,
      builder: (context, _) {
        final values = <String, dynamic>{
          ..._committed,
          if (_draftWidth != null) ...{
            'columnWidth': _draftWidth!.round(),
            MediaQuery.orientationOf(context) == Orientation.landscape
                    ? 'columnsLandscape'
                    : 'columnsPortrait':
                0,
          },
        };
        final description =
            widget.description ??
            (_defaults
                ? null
                : widget.registry.cachedDescription(widget.instanceId!));
        final fields = galleryCardFields(description);
        final video = _defaults || galleryVideoCardSource(description);
        final layout = '${values['layout'] ?? 'masonry'}';
        final densityKey =
            MediaQuery.orientationOf(context) == Orientation.landscape
            ? 'densityLandscape'
            : 'densityPortrait';
        final columnsKey =
            MediaQuery.orientationOf(context) == Orientation.landscape
            ? 'columnsLandscape'
            : 'columnsPortrait';
        final density = '${values[densityKey] ?? 'balanced'}';
        final columns = (values[columnsKey] as num? ?? 0).toInt();
        final coverContain = values['coverFit'] == 'contain';
        final widthNow = _effectiveWidth(values);

        final layouts = [
          ('masonry', isZh ? '瀑布流' : 'Masonry', Icons.dashboard_outlined),
          ('grid', isZh ? '网格' : 'Grid', Icons.grid_view_outlined),
          ('image', isZh ? '纯图' : 'Images', Icons.photo_library_outlined),
          ('list', isZh ? '列表' : 'List', Icons.view_agenda_outlined),
          ('post', isZh ? '帖子流' : 'Feed', Icons.article_outlined),
          ('timeline', isZh ? '时间线' : 'Timeline', Icons.view_timeline_outlined),
        ];

        return Scaffold(
          appBar: AppBar(
            title: Text(isZh ? '浏览体验编辑' : 'Browsing Studio'),
            actions: [
              if (!_defaults)
                IconButton(
                  tooltip: ht('hBrowseResetGroup'),
                  icon: const Icon(Icons.restore_rounded),
                  onPressed: () => widget.registry.gallery
                      .resetDisplayKeys(widget.instanceId!, const {
                        'layout',
                        'densityPortrait',
                        'densityLandscape',
                        'columnsPortrait',
                        'columnsLandscape',
                        'columnWidth',
                        'spacingDp',
                        'tileRadius',
                        'cardPalette',
                        'cardStyle',
                        'coverFit',
                        'showTitle',
                        'showCreator',
                        'showMediaBadges',
                        'showPageCount',
                        'showRatingBadge',
                        'showAiBadge',
                        'showAnimationBadge',
                        'showSeriesBadge',
                        'showSourceBadge',
                        'showLocalStatus',
                        'showTime',
                        'restrictedMask',
                        'cardSlots',
                        'cardSlotDirections',
                        'cardFields',
                      }),
                ),
            ],
          ),
          body: Column(
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Row(
                  spacing: 8,
                  children: [
                    for (final mood in moods)
                      ChoiceChip(
                        key: ValueKey('mood-${mood.nameEn}'),
                        selected: mood.matches(values),
                        showCheckmark: false,
                        label: Text(isZh ? mood.nameZh : mood.nameEn),
                        onSelected: (_) => _changeAll(mood.values),
                      ),
                  ],
                ),
              ),
              // Subtle gesture guidance bar
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 7,
                ),
                color: colors.surfaceContainerLow,
                child: Row(
                  children: [
                    Icon(
                      Icons.touch_app_outlined,
                      size: 15,
                      color: tokens.accent,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        isZh
                            ? '双指捏合缩放列表 · 双击任意卡片进入卡片编辑画布'
                            : 'Pinch feed to resize · Double-tap any card to edit card UI',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Live Interactive Sample Browsing Feed
              Expanded(
                child: GestureDetector(
                  key: const ValueKey('browsing-experience-feed'),
                  onScaleStart: (details) {
                    if (details.pointerCount >= 2) {
                      _pinchBaseWidth = widthNow;
                      setState(() => _pinching = true);
                    }
                  },
                  onScaleUpdate: (details) {
                    if (!_pinching || _pinchBaseWidth == null) return;
                    final next = scaledGalleryWidth(
                      _pinchBaseWidth!,
                      details.scale,
                    );
                    setState(() => _draftWidth = next);
                  },
                  onScaleEnd: (_) {
                    if (!_pinching) return;
                    final commit = _draftWidth?.round();
                    setState(() {
                      _pinching = false;
                      _pinchBaseWidth = null;
                      _draftWidth = null;
                    });
                    if (commit != null) {
                      unawaited(
                        _changeAll({'columnWidth': commit, columnsKey: 0}),
                      );
                    }
                  },
                  child: Stack(
                    children: [
                      CustomScrollView(
                        slivers: [
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
                            sliver: GalleryCardSliver(
                              settings: values,
                              itemCount: galleryCardSamples.length,
                              itemKey: (i) => i,
                              cardBuilder: (context, index, fixed) {
                                final sample = galleryCardSamples[index];
                                return Hero(
                                  tag: 'browsing-card-hero:$index',
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: GestureDetector(
                                      key: ValueKey('experience-card:$index'),
                                      onDoubleTap: () => _openCardCanvas(index),
                                      child: GalleryCardView(
                                        settings: values,
                                        dynamicColor:
                                            values['cardStyle'] ==
                                                'dynamicColor'
                                            ? _SampleArtworkPoster.seedColor(
                                                index,
                                              )
                                            : null,
                                        cardData: galleryCardMetadata(
                                          context,
                                          null,
                                          fields,
                                          values,
                                          video:
                                              video &&
                                              (_defaults ? index.isOdd : true),
                                          includeFallbackVideoMetrics:
                                              _defaults ||
                                              galleryIncludeFallbackVideoMetrics(
                                                description,
                                                video: video,
                                              ),
                                        ),
                                        badgeColor: colors.primary,
                                        media: AspectRatio(
                                          aspectRatio: fixed ? 1 : sample.ratio,
                                          child: _SampleArtworkPoster(
                                            index: index,
                                            contain: coverContain,
                                          ),
                                        ),
                                        title: ht(
                                          index.isEven
                                              ? 'hCardPreviewLongTitle'
                                              : 'hCardPreviewShortTitle',
                                          [index + 1],
                                        ),
                                        creatorName: ht(
                                          index % 3 == 0
                                              ? 'hCardPreviewLongCreator'
                                              : 'hCardPreviewCreator',
                                        ),
                                        sourceBadge: GallerySourceLabel(
                                          ht('hCardPreviewSource'),
                                          foreground: colors.primary,
                                          background: colors.primaryContainer,
                                        ),
                                        pageCount: sample.pages,
                                        timestamps: [
                                          if (values['showTime'] == true &&
                                              !fields.any(
                                                (f) => f.dataKey == 'postedAt',
                                              ))
                                            Text(
                                              HostStrings.dateValue(
                                                '2026-01-${(index + 1).toString().padLeft(2, '0')}T12:00:00Z',
                                              ),
                                              style: theme.textTheme.labelSmall,
                                            ),
                                        ],
                                        localStates: [
                                          if (values['showLocalStatus'] !=
                                              false) ...[
                                            if (sample.imported)
                                              const WowCardStatusIcon(
                                                Icons.photo_library,
                                              ),
                                            if (sample.starred)
                                              const WowCardStatusIcon(
                                                Icons.star,
                                              ),
                                            if (sample.saved)
                                              const WowCardStatusIcon(
                                                Icons.download_done,
                                              ),
                                          ],
                                        ],
                                        cardTags: {
                                          if (sample.ai)
                                            'showAiBadge': (
                                              cover: const WowCoverTag(
                                                label: 'AI',
                                              ),
                                              footer: const WowStatusBadge(
                                                label: 'AI',
                                              ),
                                            ),
                                          if (index.isOdd)
                                            'showRatingBadge': (
                                              cover: const WowCoverTag(
                                                label: 'R18',
                                              ),
                                              footer: const WowStatusBadge(
                                                label: 'R18',
                                              ),
                                            ),
                                          if (index == 2)
                                            'showAnimationBadge': (
                                              cover: WowCoverTag(
                                                label: ht('hAnimation179'),
                                              ),
                                              footer: WowStatusBadge(
                                                label: ht('hAnimation179'),
                                              ),
                                            ),
                                          if (index == 0)
                                            'showSeriesBadge': (
                                              cover: WowCoverTag(
                                                label: ht('hSeries522'),
                                                icon: Icons
                                                    .collections_bookmark_outlined,
                                                accentColor: colors.primary,
                                              ),
                                              footer: WowStatusBadge(
                                                label: ht('hSeries522'),
                                                icon: Icons
                                                    .collections_bookmark_outlined,
                                                color: colors.primary,
                                              ),
                                            ),
                                        },
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                      if (_pinching)
                        Positioned(
                          top: 12,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xD814171E),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: tokens.accent.withValues(alpha: 0.7),
                                ),
                              ),
                              child: Text(
                                isZh
                                    ? '卡片宽度 ${widthNow.round()} dp'
                                    : 'Card width ${widthNow.round()} dp',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // Compact Bottom Overall Feed Controls Dock
              Container(
                decoration: BoxDecoration(
                  color: tokens.surface,
                  border: Border(
                    top: BorderSide(
                      color: tokens.border.withValues(alpha: 0.6),
                      width: 0.7,
                    ),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Row 1: Visual Layout Mode Strip
                      SettingAnchor(
                        'gallery:layout',
                        child: SizedBox(
                          height: 60,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                            itemCount: layouts.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 8),
                            itemBuilder: (context, idx) {
                              final (id, label, icon) = layouts[idx];
                              final active = layout == id;
                              return InkWell(
                                key: ValueKey('feed-layout:$id'),
                                borderRadius: BorderRadius.circular(12),
                                onTap: () {
                                  WowHaptics.selectionClick();
                                  unawaited(_change('layout', id));
                                },
                                child: AnimatedContainer(
                                  duration: WowDesignTokens.fastMotion,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: active
                                        ? tokens.accent.withValues(alpha: 0.16)
                                        : colors.surfaceContainerHighest
                                              .withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: active
                                          ? tokens.accent
                                          : tokens.border.withValues(
                                              alpha: 0.5,
                                            ),
                                      width: active ? 1.4 : 0.7,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        icon,
                                        size: 16,
                                        color: active
                                            ? tokens.accent
                                            : tokens.muted,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        label,
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: active
                                                  ? tokens.accent
                                                  : null,
                                              fontWeight: active
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      // Row 2: Density, Columns, Cover Fit pills
                      SizedBox(
                        height: 46,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                          children: [
                            for (final item in [
                              ('compact', ht('hCompact285')),
                              ('balanced', ht('hBalanced292')),
                              ('comfortable', ht('hRelaxed299')),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(item.$2),
                                  selected: density == item.$1 && columns == 0,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) {
                                    WowHaptics.selectionClick();
                                    unawaited(_change(columnsKey, 0));
                                    unawaited(_change('columnWidth', 0));
                                    unawaited(_change(densityKey, item.$1));
                                  },
                                ),
                              ),
                            const VerticalDivider(
                              width: 14,
                              indent: 6,
                              endIndent: 6,
                            ),
                            for (final col in const [2, 3, 4])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(isZh ? '$col 列' : '${col}c'),
                                  selected: columns == col,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) {
                                    WowHaptics.selectionClick();
                                    unawaited(
                                      _change(
                                        columnsKey,
                                        columns == col ? 0 : col,
                                      ),
                                    );
                                  },
                                ),
                              ),
                            const VerticalDivider(
                              width: 14,
                              indent: 6,
                              endIndent: 6,
                            ),
                            ChoiceChip(
                              label: Text(
                                coverContain
                                    ? ht('hBrowseCoverContain')
                                    : ht('hBrowseCoverCrop'),
                              ),
                              selected: coverContain,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) {
                                WowHaptics.selectionClick();
                                unawaited(
                                  _change(
                                    'coverFit',
                                    coverContain ? 'cover' : 'contain',
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ElementShatterEntry {
  const _ElementShatterEntry({required this.id, required this.slot});
  final String id;
  final CardSnapSlot slot;
}

/// Stage 2: Direct-Manipulation Card Canvas Editor.
/// Entered via smooth Hero zoom when double-tapping any card in Stage 1:
/// - Pinch directly on the card to scale its width (like zooming an image)
/// - Long-press any placed UI element -> launcher jiggle mode with top-right `×`
///   delete button -> confirmation dialog -> 2D shatter disintegration animation
/// - Drag elements directly across the card (or from the bottom UI Component Library)
///   to magnetically snap onto any of the 5 declarative slots.
class CardCanvasEditorScreen extends StatefulWidget {
  const CardCanvasEditorScreen({
    required this.registry,
    required this.sampleIndex,
    this.instanceId,
    this.description,
    super.key,
  });

  final SourceRegistry registry;
  final String? instanceId;
  final SourceDescription? description;
  final int sampleIndex;

  @override
  State<CardCanvasEditorScreen> createState() => _CardCanvasEditorScreenState();
}

class _CardCanvasEditorScreenState extends State<CardCanvasEditorScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _jiggleCtrl = AnimationController(
    vsync: this,
    duration: WowDesignTokens.standardMotion,
  );

  bool _editElements = false;
  bool _draggingElement = false;
  bool _pinchingCard = false;
  double? _pinchStartWidth;
  double? _draftWidth;
  final List<_ElementShatterEntry> _shatters = [];

  bool get _defaults => widget.instanceId == null;
  Map<String, dynamic> get _values => _defaults
      ? widget.registry.gallery.defaultDisplay
      : widget.registry.gallery.display(widget.instanceId!);

  @override
  void dispose() {
    _jiggleCtrl.dispose();
    super.dispose();
  }

  List<GalleryCardComponent> get _components {
    final description =
        widget.description ??
        (_defaults
            ? null
            : widget.registry.cachedDescription(widget.instanceId!));
    return galleryCardAllComponents(
      description,
      video: _defaults || galleryVideoCardSource(description),
    );
  }

  Future<void> _edit(String key, bool enabled, {CardSnapSlot? slot}) async {
    try {
      await widget.registry.gallery.editCardComponent(
        widget.instanceId,
        key,
        enabled,
        slot: slot,
      );
    } catch (_) {
      if (mounted) {
        showWowToast(
          context,
          ht('hCouldNotSaveDisplaySettingsTryAgain539'),
          tone: WowToastTone.error,
        );
      }
    }
  }

  Future<void> _change(String key, dynamic value) async {
    try {
      if (_defaults) {
        await widget.registry.gallery.setDefaultDisplay(key, value);
      } else {
        await widget.registry.gallery.setDisplay(
          widget.instanceId!,
          key,
          value,
        );
      }
    } catch (_) {
      if (mounted) {
        showWowToast(
          context,
          ht('hCouldNotSaveDisplaySettingsTryAgain539'),
          tone: WowToastTone.error,
        );
      }
    }
  }

  double _currentCardWidth() => _draftWidth ?? galleryCardWidth(_values);

  void _enterEditMode() {
    if (_editElements) return;
    WowHaptics.mediumImpact();
    setState(() => _editElements = true);
    if (!MediaQuery.disableAnimationsOf(context)) {
      unawaited(_jiggleCtrl.repeat());
    }
  }

  void _exitEditMode() {
    if (!_editElements) return;
    _jiggleCtrl.stop();
    setState(() => _editElements = false);
  }

  Future<void> _toggleSlotDirection(
    CardSnapSlot slot,
    CardSlotDirection current,
  ) async {
    WowHaptics.selectionClick();
    final next = current == CardSlotDirection.vertical
        ? CardSlotDirection.horizontal
        : CardSlotDirection.vertical;
    try {
      await widget.registry.gallery.setCardSlotDirection(
        widget.instanceId,
        slot,
        next,
      );
    } catch (_) {
      if (mounted) {
        showWowToast(
          context,
          ht('hCouldNotSaveDisplaySettingsTryAgain539'),
          tone: WowToastTone.error,
        );
      }
    }
  }

  String _shortSlotLabel(CardSnapSlot slot, bool isZh) => switch (slot) {
    CardSnapSlot.topLeft => isZh ? '左上' : 'TL',
    CardSnapSlot.topRight => isZh ? '右上' : 'TR',
    CardSnapSlot.bottomLeft => isZh ? '左下' : 'BL',
    CardSnapSlot.bottomRight => isZh ? '右下' : 'BR',
    CardSnapSlot.footer => isZh ? '底栏' : 'Foot',
  };

  Future<void> _snapToSlot(String prefKey, CardSnapSlot slot) async {
    WowHaptics.selectionClick();
    setState(() => _draggingElement = false);
    await _edit(prefKey, true, slot: slot);
  }

  Future<void> _deleteElementWithShatter(
    GalleryCardComponent spec,
    CardSnapSlot slot,
  ) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final confirmed = await showWowConfirmDialog(
      context: context,
      title: isZh
          ? '移除「${spec.label(true)}」？'
          : 'Remove "${spec.label(false)}"?',
      message: isZh
          ? '移除后该组件将回到下方可选 UI 库，随时可再次拖回卡片。'
          : 'The element returns to the component library below and can be dragged back anytime.',
      confirmLabel: isZh ? '确认移除' : 'Remove',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    WowHaptics.heavyImpact();
    final burstId = '${spec.prefKey}:${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _shatters.add(_ElementShatterEntry(id: burstId, slot: slot));
    });
    await _edit(spec.prefKey, false);
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);

    return ListenableBuilder(
      listenable: widget.registry.gallery,
      builder: (context, _) {
        final values = _values;
        final layout = '${values['layout'] ?? 'masonry'}';
        final cardStyle = '${values['cardStyle'] ?? 'standard'}';
        final tileRadius = (values['tileRadius'] as num? ?? 24).toDouble();
        final isImageOnly = layout == 'image' || layout == 'timeline';
        final isList = layout == 'list';
        final isPost = layout == 'post';
        final harmonized = cardStyle == 'dynamicColor'
            ? harmonizeCardSurface(
                _SampleArtworkPoster.seedColor(widget.sampleIndex),
                theme.brightness,
                tokens,
              )
            : null;
        final isFrosted = cardStyle == 'frostedOverlay' && !isList && !isPost;
        final coverContain = values['coverFit'] == 'contain';
        final widthDp = _currentCardWidth();
        final sample =
            galleryCardSamples[widget.sampleIndex % galleryCardSamples.length];
        final canvasLayouts = [
          ('masonry', isZh ? '瀑布流' : 'Masonry', Icons.dashboard_outlined),
          ('grid', isZh ? '网格' : 'Grid', Icons.grid_view_outlined),
          ('image', isZh ? '纯图' : 'Images', Icons.photo_library_outlined),
          ('list', isZh ? '列表' : 'List', Icons.view_agenda_outlined),
          ('post', isZh ? '帖子流' : 'Feed', Icons.article_outlined),
          ('timeline', isZh ? '时间线' : 'Timeline', Icons.view_timeline_outlined),
        ];
        final canvasStyles = [
          ('standard', isZh ? '经典' : 'Standard'),
          ('dynamicColor', isZh ? '动态取色' : 'Dynamic'),
          ('frostedOverlay', isZh ? '毛玻璃' : 'Frosted'),
        ];

        final components = _components;
        List<GalleryCardComponent> placedIn(CardSnapSlot slot) => [
          for (final spec in components)
            if (spec.enabled(values) && spec.slot(values) == slot) spec,
        ];
        final showFooter =
            !isImageOnly ||
            _draggingElement ||
            placedIn(CardSnapSlot.footer).isNotEmpty;
        final footerWidget = _buildSnapSlot(
          context,
          CardSnapSlot.footer,
          isZh ? '底栏信息吸附槽' : 'Footer Slot',
          placedIn(CardSnapSlot.footer),
          isFooter: true,
          frosted: isFrosted,
          direction: CardSlotDirection.horizontal,
          trailing: false,
        );
        Widget buildEdgeRow({
          required bool top,
          required CardSnapSlot left,
          required CardSnapSlot right,
        }) {
          final showLeft =
              placedIn(left).isNotEmpty ||
              _draggingElement ||
              _shatters.any((s) => s.slot == left);
          final showRight =
              placedIn(right).isNotEmpty ||
              _draggingElement ||
              _shatters.any((s) => s.slot == right);
          if (!showLeft && !showRight) return const SizedBox.shrink();
          return Row(
            crossAxisAlignment: top
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.end,
            mainAxisAlignment: showLeft && showRight
                ? MainAxisAlignment.spaceBetween
                : showLeft
                ? MainAxisAlignment.start
                : MainAxisAlignment.end,
            children: [
              if (showLeft)
                Flexible(
                  child: _buildSnapSlot(
                    context,
                    left,
                    top
                        ? (isZh ? '左上吸附' : 'Top-Left')
                        : (isZh ? '左下吸附' : 'Bottom-Left'),
                    placedIn(left),
                    direction: cardSlotDirection(values, left),
                    trailing: false,
                  ),
                ),
              if (showLeft && showRight) const SizedBox(width: 6),
              if (showRight)
                Flexible(
                  child: _buildSnapSlot(
                    context,
                    right,
                    top
                        ? (isZh ? '右上吸附' : 'Top-Right')
                        : (isZh ? '右下吸附' : 'Bottom-Right'),
                    placedIn(right),
                    direction: cardSlotDirection(values, right),
                    trailing: true,
                  ),
                ),
            ],
          );
        }

        Widget buildCoverCanvas({required double aspectRatio}) => AspectRatio(
          aspectRatio: aspectRatio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _SampleArtworkPoster(
                index: widget.sampleIndex,
                contain: coverContain,
              ),
              if (values['restrictedMask'] == true)
                ColoredBox(
                  color: Colors.black.withValues(alpha: 0.45),
                  child: const Center(
                    child: Icon(
                      Icons.visibility_off_rounded,
                      color: Colors.white70,
                      size: 28,
                    ),
                  ),
                ),
              Positioned(
                left: 8,
                right: 8,
                top: 8,
                child: buildEdgeRow(
                  top: true,
                  left: CardSnapSlot.topLeft,
                  right: CardSnapSlot.topRight,
                ),
              ),
              Positioned(
                left: 8,
                right: 8,
                bottom: isFrosted && showFooter ? 56 : 8,
                child: buildEdgeRow(
                  top: false,
                  left: CardSnapSlot.bottomLeft,
                  right: CardSnapSlot.bottomRight,
                ),
              ),
              if (isFrosted && showFooter)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      border: Border(
                        top: BorderSide(
                          color: Colors.white.withValues(alpha: 0.22),
                          width: 0.5,
                        ),
                      ),
                    ),
                    child: footerWidget,
                  ),
                ),
            ],
          ),
        );

        return Scaffold(
          backgroundColor: tokens.canvas,
          appBar: AppBar(
            title: Text(isZh ? '卡片编辑画布' : 'Card Canvas Editor'),
            actions: [
              if (_editElements)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: FilledButton.tonal(
                    key: const ValueKey('card-canvas-edit-done'),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _exitEditMode,
                    child: Text(isZh ? '完成' : 'Done'),
                  ),
                ),
              IconButton(
                tooltip: isZh ? '恢复自动宽度' : 'Reset auto width',
                icon: const Icon(Icons.fit_screen_outlined),
                onPressed: () {
                  WowHaptics.lightImpact();
                  setState(() => _draftWidth = null);
                  unawaited(_change('columnWidth', 0));
                },
              ),
            ],
          ),
          body: Column(
            children: [
              // Interactive Canvas Area — pinch directly on card to scale!
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final maxCardW = (constraints.maxWidth - 36).clamp(
                      220.0,
                      360.0,
                    );
                    final renderedWidth = (widthDp * 1.25).clamp(
                      220.0,
                      maxCardW,
                    );
                    return GestureDetector(
                      key: const ValueKey('card-canvas-pinch-stage'),
                      behavior: HitTestBehavior.opaque,
                      onTap: _editElements ? _exitEditMode : null,
                      onScaleStart: (details) {
                        if (details.pointerCount >= 2) {
                          _pinchStartWidth = widthDp;
                          setState(() => _pinchingCard = true);
                        }
                      },
                      onScaleUpdate: (details) {
                        if (!_pinchingCard || _pinchStartWidth == null) return;
                        var next = scaledGalleryWidth(
                          _pinchStartWidth!,
                          details.scale,
                        );
                        // Gentle magnetic snap at key density widths
                        for (final snap in const [120.0, 190.0, 320.0]) {
                          if ((next - snap).abs() < 4.5) {
                            next = snap;
                            break;
                          }
                        }
                        setState(() => _draftWidth = next);
                      },
                      onScaleEnd: (_) {
                        if (!_pinchingCard) return;
                        final commit = _draftWidth?.round();
                        setState(() {
                          _pinchingCard = false;
                          _pinchStartWidth = null;
                          _draftWidth = null;
                        });
                        if (commit != null) {
                          unawaited(_change('columnWidth', commit));
                        }
                      },
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // Top live gesture hint / pinch scale readout
                          Positioned(
                            top: 12,
                            left: 16,
                            right: 16,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: _pinchingCard
                                      ? tokens.accent.withValues(alpha: 0.22)
                                      : tokens.surface.withValues(alpha: 0.85),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: _pinchingCard
                                        ? tokens.accent
                                        : tokens.border.withValues(alpha: 0.6),
                                  ),
                                ),
                                child: Text(
                                  _pinchingCard
                                      ? (isZh
                                            ? '双指缩放卡片宽度：${widthDp.round()} dp'
                                            : 'Card width: ${widthDp.round()} dp')
                                      : _editElements
                                      ? (isZh
                                            ? '点右上角 × 粉碎移除 · 拖动元素到槽位吸附'
                                            : 'Tap × to shatter-remove · Drag to snap')
                                      : (isZh
                                            ? '在卡片上双指缩放大小 · 长按元素编辑删除 · 底部拖入吸附'
                                            : 'Pinch card to scale · Long-press element to edit · Drag from below'),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: _pinchingCard
                                        ? tokens.accent
                                        : tokens.muted,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // The Hero Card itself!
                          Padding(
                            padding: const EdgeInsets.only(top: 40, bottom: 8),
                            child: SingleChildScrollView(
                              clipBehavior: Clip.none,
                              child: Hero(
                                tag: 'browsing-card-hero:${widget.sampleIndex}',
                                flightShuttleBuilder:
                                    (
                                      flightContext,
                                      animation,
                                      flightDirection,
                                      fromHeroContext,
                                      toHeroContext,
                                    ) {
                                      final shuttleHero =
                                          (flightDirection ==
                                                      HeroFlightDirection.push
                                                  ? toHeroContext.widget
                                                  : fromHeroContext.widget)
                                              as Hero;
                                      return ClipRRect(
                                        borderRadius: BorderRadius.circular(
                                          tileRadius,
                                        ),
                                        child: FittedBox(
                                          fit: BoxFit.contain,
                                          child: Material(
                                            type: MaterialType.transparency,
                                            child: SizedBox(
                                              width: renderedWidth,
                                              child: shuttleHero.child,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                child: Material(
                                  type: MaterialType.transparency,
                                  child: AnimatedContainer(
                                    key: const ValueKey(
                                      'card-canvas-hero-card',
                                    ),
                                    duration: _pinchingCard
                                        ? Duration.zero
                                        : WowDesignTokens.fastMotion,
                                    curve: WowDesignTokens.outQuintEnter,
                                    width: isList || isPost
                                        ? maxCardW
                                        : renderedWidth,
                                    decoration: BoxDecoration(
                                      color:
                                          harmonized?.surface ?? tokens.surface,
                                      borderRadius: BorderRadius.circular(
                                        isList
                                            ? tileRadius.clamp(8.0, 20.0)
                                            : isPost
                                            ? tileRadius.clamp(10.0, 22.0)
                                            : tileRadius,
                                      ),
                                      border: Border.all(
                                        color: _pinchingCard || _draggingElement
                                            ? tokens.accent
                                            : harmonized?.border ??
                                                  tokens.border.withValues(
                                                    alpha: 0.75,
                                                  ),
                                        width: _pinchingCard || _draggingElement
                                            ? 2.0
                                            : 0.9,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: 0.28,
                                          ),
                                          blurRadius: 24,
                                          offset: const Offset(0, 10),
                                        ),
                                      ],
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: isList
                                        ? Padding(
                                            padding: const EdgeInsets.all(10),
                                            child: Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                SizedBox(
                                                  width: (maxCardW * 0.42)
                                                      .clamp(112.0, 168.0),
                                                  child: ClipRRect(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          (tileRadius.clamp(
                                                                    8.0,
                                                                    20.0,
                                                                  ) -
                                                                  4)
                                                              .clamp(6.0, 14.0),
                                                        ),
                                                    child: buildCoverCanvas(
                                                      aspectRatio: 16 / 9,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(child: footerWidget),
                                              ],
                                            ),
                                          )
                                        : isPost
                                        ? Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              Padding(
                                                padding: const EdgeInsets.all(
                                                  10,
                                                ),
                                                child: footerWidget,
                                              ),
                                              buildCoverCanvas(
                                                aspectRatio: sample.ratio.clamp(
                                                  0.85,
                                                  1.6,
                                                ),
                                              ),
                                              Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 8,
                                                    ),
                                                child: Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment
                                                          .spaceBetween,
                                                  children: [
                                                    Icon(
                                                      Icons
                                                          .chat_bubble_outline_rounded,
                                                      size: 16,
                                                      color: tokens.muted,
                                                    ),
                                                    Icon(
                                                      Icons.repeat_rounded,
                                                      size: 17,
                                                      color: tokens.muted,
                                                    ),
                                                    Icon(
                                                      Icons
                                                          .favorite_border_rounded,
                                                      size: 16,
                                                      color: tokens.muted,
                                                    ),
                                                    Icon(
                                                      Icons.more_horiz_rounded,
                                                      size: 18,
                                                      color: tokens.muted,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          )
                                        : Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              buildCoverCanvas(
                                                aspectRatio:
                                                    layout == 'grid' ||
                                                        layout == 'timeline'
                                                    ? 1.0
                                                    : sample.ratio.clamp(
                                                        0.75,
                                                        1.45,
                                                      ),
                                              ),
                                              if (!isFrosted && showFooter)
                                                Padding(
                                                  padding: const EdgeInsets.all(
                                                    10,
                                                  ),
                                                  child: isImageOnly
                                                      ? Column(
                                                          crossAxisAlignment:
                                                              CrossAxisAlignment
                                                                  .stretch,
                                                          children: [
                                                            Text(
                                                              isZh
                                                                  ? '纯图/时间线仅展示封面角标'
                                                                  : 'Image & timeline show cover slots only',
                                                              style: theme
                                                                  .textTheme
                                                                  .labelSmall
                                                                  ?.copyWith(
                                                                    color: tokens
                                                                        .muted,
                                                                  ),
                                                            ),
                                                            const SizedBox(
                                                              height: 4,
                                                            ),
                                                            footerWidget,
                                                          ],
                                                        )
                                                      : footerWidget,
                                                ),
                                            ],
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),

              // Bottom Draggable UI Component Library
              Container(
                decoration: BoxDecoration(
                  color: tokens.surface,
                  border: Border(
                    top: BorderSide(
                      color: tokens.border.withValues(alpha: 0.65),
                      width: 0.7,
                    ),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Live layout & card style selector inside Stage 2 Canvas
                      SizedBox(
                        height: 46,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
                          children: [
                            for (final item in canvasLayouts)
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  end: 6,
                                ),
                                child: ChoiceChip(
                                  key: ValueKey('canvas-layout:${item.$1}'),
                                  selected: layout == item.$1,
                                  showCheckmark: false,
                                  avatar: Icon(item.$3, size: 15),
                                  label: Text(item.$2),
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) {
                                    WowHaptics.selectionClick();
                                    unawaited(_change('layout', item.$1));
                                  },
                                ),
                              ),
                            const VerticalDivider(
                              width: 14,
                              indent: 6,
                              endIndent: 6,
                            ),
                            for (final st in canvasStyles)
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  end: 6,
                                ),
                                child: ChoiceChip(
                                  key: ValueKey('canvas-style:${st.$1}'),
                                  selected: cardStyle == st.$1,
                                  showCheckmark: false,
                                  label: Text(st.$2),
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) {
                                    WowHaptics.selectionClick();
                                    unawaited(_change('cardStyle', st.$1));
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                        child: Text(
                          isZh ? '吸附堆叠方向' : 'Snap Stacking Direction',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tokens.muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                        child: Row(
                          children: [
                            for (final slot in const [
                              CardSnapSlot.topLeft,
                              CardSnapSlot.topRight,
                              CardSnapSlot.bottomLeft,
                              CardSnapSlot.bottomRight,
                            ])
                              Builder(
                                builder: (context) {
                                  final dir = cardSlotDirection(values, slot);
                                  final isVertical =
                                      dir == CardSlotDirection.vertical;
                                  final occupied = placedIn(slot).isNotEmpty;
                                  final active = occupied || isVertical;
                                  return Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                      end: 8,
                                    ),
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        minHeight: 48,
                                      ),
                                      child: Center(
                                        child: Material(
                                          color: active
                                              ? tokens.accent.withValues(
                                                  alpha: isVertical
                                                      ? 0.18
                                                      : 0.10,
                                                )
                                              : theme
                                                    .colorScheme
                                                    .surfaceContainerHighest,
                                          shape: StadiumBorder(
                                            side: BorderSide(
                                              color: isVertical
                                                  ? tokens.accent.withValues(
                                                      alpha: 0.65,
                                                    )
                                                  : occupied
                                                  ? tokens.accent.withValues(
                                                      alpha: 0.35,
                                                    )
                                                  : tokens.border,
                                              width: isVertical ? 1.0 : 0.8,
                                            ),
                                          ),
                                          child: InkWell(
                                            key: ValueKey(
                                              'canvas-slot-dir:${slot.name}',
                                            ),
                                            customBorder: const StadiumBorder(),
                                            onTap: () => unawaited(
                                              _toggleSlotDirection(slot, dir),
                                            ),
                                            child: ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                minHeight: 36,
                                              ),
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 11,
                                                      vertical: 6,
                                                    ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      isVertical
                                                          ? Icons
                                                                .swap_vert_rounded
                                                          : Icons
                                                                .swap_horiz_rounded,
                                                      size: 15,
                                                      color: active
                                                          ? tokens.accent
                                                          : tokens.muted,
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      '${_shortSlotLabel(slot, isZh)} · ${isVertical ? (isZh ? '纵向' : 'V') : (isZh ? '横向' : 'H')}',
                                                      style: theme
                                                          .textTheme
                                                          .labelSmall
                                                          ?.copyWith(
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color: isVertical
                                                                ? tokens.accent
                                                                : null,
                                                          ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                        child: Text(
                          isZh
                              ? '可选 UI 组件库（拖动组件到卡片任意槽位吸附）'
                              : 'UI Component Library (Drag onto any card slot)',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tokens.muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      SizedBox(
                        key: const ValueKey('card-canvas-palette'),
                        height: 60,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                          itemCount: components.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, idx) {
                            final spec = components[idx];
                            final placed = spec.enabled(values);
                            final pill = Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: placed
                                    ? tokens.accent.withValues(alpha: 0.14)
                                    : theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: placed
                                      ? tokens.accent.withValues(alpha: 0.55)
                                      : tokens.border,
                                  width: 0.9,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    placed
                                        ? Icons.check_circle_rounded
                                        : spec.icon,
                                    size: 16,
                                    color: placed
                                        ? tokens.accent
                                        : tokens.muted,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    spec.label(isZh),
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.w600,
                                          color: placed ? tokens.accent : null,
                                        ),
                                  ),
                                  if (placed) ...[
                                    const SizedBox(width: 5),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: tokens.accent.withValues(
                                          alpha: 0.18,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                      child: Text(
                                        _shortSlotLabel(
                                          spec.slot(values),
                                          isZh,
                                        ),
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: tokens.accent,
                                            ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                            return Draggable<String>(
                              // Horizontal drags scroll long plugin palettes. Upward
                              // drags can still move freely to any drop target.
                              affinity: Axis.vertical,
                              key: ValueKey('canvas-palette:${spec.prefKey}'),
                              data: spec.prefKey,
                              onDragStarted: () {
                                WowHaptics.selectionClick();
                                setState(() => _draggingElement = true);
                              },
                              onDragEnd: (_) {
                                if (mounted) {
                                  setState(() => _draggingElement = false);
                                }
                              },
                              feedback: Material(
                                color: Colors.transparent,
                                child: Transform.scale(
                                  scale: 1.08,
                                  child: pill,
                                ),
                              ),
                              childWhenDragging: Opacity(
                                opacity: 0.35,
                                child: pill,
                              ),
                              child: GestureDetector(
                                onTap: () {
                                  WowHaptics.selectionClick();
                                  if (placed) {
                                    unawaited(
                                      _deleteElementWithShatter(
                                        spec,
                                        spec.slot(values),
                                      ),
                                    );
                                  } else {
                                    unawaited(
                                      _snapToSlot(
                                        spec.prefKey,
                                        spec.slot(values),
                                      ),
                                    );
                                  }
                                },
                                child: pill,
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSnapSlot(
    BuildContext context,
    CardSnapSlot slot,
    String hint,
    List<GalleryCardComponent> items, {
    bool isFooter = false,
    bool frosted = false,
    CardSlotDirection direction = CardSlotDirection.horizontal,
    bool trailing = false,
  }) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final slotShatters = _shatters.where((s) => s.slot == slot).toList();
    final isVertical = !isFooter && direction == CardSlotDirection.vertical;
    final placeholderText = isFooter
        ? hint
        : '$hint · ${isVertical ? (isZh ? '纵向' : 'V') : (isZh ? '横向' : 'H')}';

    return DragTarget<String>(
      key: ValueKey('canvas-slot:${slot.name}'),
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (details) => _snapToSlot(details.data, slot),
      builder: (context, candidates, _) {
        final hovered = candidates.isNotEmpty;
        final showPlaceholder = _draggingElement || hovered;
        if (items.isEmpty && !showPlaceholder && slotShatters.isEmpty) {
          return const SizedBox.shrink();
        }
        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            AnimatedContainer(
              duration: WowDesignTokens.fastMotion,
              constraints: BoxConstraints(
                minWidth: isFooter ? double.infinity : 54,
                minHeight: isFooter ? 38 : 28,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: hovered ? 8 : 4,
                vertical: hovered ? 6 : 3,
              ),
              decoration: BoxDecoration(
                color: hovered
                    ? tokens.accent.withValues(alpha: 0.34)
                    : showPlaceholder
                    ? Colors.black.withValues(alpha: 0.48)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: showPlaceholder
                    ? Border.all(
                        color: hovered
                            ? tokens.accent
                            : Colors.white.withValues(alpha: 0.5),
                        width: hovered ? 1.6 : 0.9,
                      )
                    : null,
              ),
              child: items.isEmpty
                  ? Center(
                      child: Text(
                        placeholderText,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  : isVertical
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: trailing
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < items.length; i++) ...[
                          if (i > 0) const SizedBox(height: 6),
                          _buildPlacedChip(
                            context,
                            items[i],
                            slot,
                            isZh,
                            phase: i * 0.8,
                            isFooter: isFooter,
                            frosted: frosted,
                          ),
                        ],
                      ],
                    )
                  : isFooter
                  ? Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: trailing
                          ? WrapAlignment.end
                          : WrapAlignment.start,
                      children: [
                        for (var i = 0; i < items.length; i++)
                          _buildPlacedChip(
                            context,
                            items[i],
                            slot,
                            isZh,
                            phase: i * 0.8,
                            isFooter: isFooter,
                            frosted: frosted,
                          ),
                      ],
                    )
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: trailing
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < items.length; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            _buildPlacedChip(
                              context,
                              items[i],
                              slot,
                              isZh,
                              phase: i * 0.8,
                              isFooter: isFooter,
                              frosted: frosted,
                              unboundedWidth: true,
                            ),
                          ],
                        ],
                      ),
                    ),
            ),
            for (final burst in slotShatters)
              WowShatterBurst(
                key: ValueKey('el-shatter:${burst.id}'),
                color: tokens.accent,
                size: 64,
                onCompleted: () {
                  if (mounted) {
                    setState(
                      () => _shatters.removeWhere((b) => b.id == burst.id),
                    );
                  }
                },
              ),
          ],
        );
      },
    );
  }

  Widget _buildPlacedChip(
    BuildContext context,
    GalleryCardComponent spec,
    CardSnapSlot slot,
    bool isZh, {
    required double phase,
    required bool isFooter,
    bool frosted = false,
    bool unboundedWidth = false,
  }) {
    final tokens = WowDesignTokens.of(context);
    final useLightText = !isFooter || frosted;
    final labelText = Text(
      spec.label(isZh),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: useLightText
            ? Colors.white
            : Theme.of(context).colorScheme.onSurface,
      ),
    );
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isFooter && !frosted
            ? tokens.accent.withValues(alpha: 0.16)
            : const Color(0xD812151C),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isFooter && !frosted
              ? tokens.accent.withValues(alpha: 0.5)
              : Colors.white.withValues(alpha: 0.22),
          width: 0.7,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            spec.icon,
            size: 12,
            color: isFooter && !frosted ? tokens.accent : Colors.white,
          ),
          const SizedBox(width: 4),
          if (unboundedWidth)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 112),
              child: labelText,
            )
          else
            Flexible(child: labelText),
        ],
      ),
    );

    final wrapped = WowJiggleDeleteBadge(
      editing: _editElements,
      jiggleAnimation: _jiggleCtrl,
      phase: phase,
      badgeOffset: const Offset(6, -6),
      deleteKey: ValueKey('canvas-delete:${spec.prefKey}'),
      onDelete: () => unawaited(_deleteElementWithShatter(spec, slot)),
      child: pill,
    );

    final feedbackPill = Material(
      color: Colors.transparent,
      child: Transform.scale(
        scale: 1.12,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: tokens.accent.withValues(alpha: 0.38),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: pill,
        ),
      ),
    );

    if (!_editElements) {
      return LongPressDraggable<String>(
        hapticFeedbackOnStart: false,
        key: ValueKey('canvas-el:${spec.prefKey}'),
        delay: const Duration(milliseconds: 350),
        data: spec.prefKey,
        onDragStarted: () {
          _enterEditMode();
          setState(() => _draggingElement = true);
        },
        onDragEnd: (_) {
          if (mounted) setState(() => _draggingElement = false);
        },
        feedback: feedbackPill,
        childWhenDragging: Opacity(opacity: 0.28, child: pill),
        child: wrapped,
      );
    }

    return Draggable<String>(
      key: ValueKey('canvas-el:${spec.prefKey}'),
      data: spec.prefKey,
      onDragStarted: () {
        WowHaptics.selectionClick();
        setState(() => _draggingElement = true);
      },
      onDragEnd: (_) {
        if (mounted) setState(() => _draggingElement = false);
      },
      feedback: feedbackPill,
      childWhenDragging: Opacity(opacity: 0.28, child: pill),
      child: wrapped,
    );
  }
}

/// Rich procedural editorial sample poster used in Stage 1 & Stage 2 previews
/// so sample cards look like real artworks without shipping extra image assets.
class _SampleArtworkPoster extends StatelessWidget {
  const _SampleArtworkPoster({required this.index, required this.contain});

  final int index;
  final bool contain;

  static Color seedColor(int index) => _palettes[index % _palettes.length][1];

  static const _palettes = [
    [Color(0xFF283655), Color(0xFF4D648D), Color(0xFFD0E1F9)],
    [Color(0xFF3E206D), Color(0xFF916DD5), Color(0xFFF0D9FF)],
    [Color(0xFF1B4332), Color(0xFF40916C), Color(0xFFB7E4C7)],
    [Color(0xFF5C2018), Color(0xFFBC4639), Color(0xFFF3D250)],
    [Color(0xFF14213D), Color(0xFFE5989B), Color(0xFFFFB4A2)],
    [Color(0xFF1D3557), Color(0xFF457B9D), Color(0xFFA8DADC)],
  ];

  @override
  Widget build(BuildContext context) {
    final palette = _palettes[index % _palettes.length];
    final canvas = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette[0], palette[1]],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: -24,
            top: -18,
            child: Container(
              width: 112,
              height: 112,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: palette[2].withValues(alpha: 0.26),
              ),
            ),
          ),
          Positioned(
            left: -26,
            bottom: -24,
            child: Container(
              width: 132,
              height: 92,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(48),
                color: Colors.black.withValues(alpha: 0.18),
              ),
            ),
          ),
          Center(
            child: Icon(
              Icons.auto_awesome_outlined,
              size: 28,
              color: palette[2].withValues(alpha: 0.55),
            ),
          ),
        ],
      ),
    );

    if (!contain) return canvas;
    return ColoredBox(
      color: const Color(0xFF10131A),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: ClipRRect(borderRadius: BorderRadius.circular(8), child: canvas),
      ),
    );
  }
}
