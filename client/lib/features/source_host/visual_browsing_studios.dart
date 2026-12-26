import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/images/app_icon.dart';

const String _kCardSlotMapPrefKey = 'wowgallery_declarative_card_slots_v1';

enum CardSnapSlot { topLeft, topRight, bottomLeft, bottomRight, footer }

class _CardComponentSpec {
  const _CardComponentSpec({
    required this.prefKey,
    required this.zhLabel,
    required this.enLabel,
    required this.icon,
    required this.defaultSlot,
    this.defaultEnabled = true,
  });

  final String prefKey;
  final String zhLabel;
  final String enLabel;
  final IconData icon;
  final CardSnapSlot defaultSlot;
  final bool defaultEnabled;

  String label(bool isZh) => isZh ? zhLabel : enLabel;
}

const List<_CardComponentSpec> _kCardComponents = [
  _CardComponentSpec(
    prefKey: 'showTitle',
    zhLabel: '作品标题',
    enLabel: 'Title',
    icon: Icons.title_rounded,
    defaultSlot: CardSnapSlot.footer,
    defaultEnabled: true,
  ),
  _CardComponentSpec(
    prefKey: 'showCreator',
    zhLabel: '作者名',
    enLabel: 'Creator',
    icon: Icons.person_outline_rounded,
    defaultSlot: CardSnapSlot.footer,
    defaultEnabled: true,
  ),
  _CardComponentSpec(
    prefKey: 'showSourceBadge',
    zhLabel: '来源角标',
    enLabel: 'Source',
    icon: Icons.layers_outlined,
    defaultSlot: CardSnapSlot.topLeft,
    defaultEnabled: true,
  ),
  _CardComponentSpec(
    prefKey: 'showMediaBadges',
    zhLabel: '媒体/AI 标',
    enLabel: 'Media/AI',
    icon: Icons.auto_awesome_outlined,
    defaultSlot: CardSnapSlot.topRight,
    defaultEnabled: true,
  ),
  _CardComponentSpec(
    prefKey: 'showLocalStatus',
    zhLabel: '本地状态',
    enLabel: 'Status',
    icon: Icons.star_outline_rounded,
    defaultSlot: CardSnapSlot.bottomLeft,
    defaultEnabled: true,
  ),
  _CardComponentSpec(
    prefKey: 'showTime',
    zhLabel: '发布时间',
    enLabel: 'Date',
    icon: Icons.schedule_rounded,
    defaultSlot: CardSnapSlot.bottomRight,
    defaultEnabled: false,
  ),
  _CardComponentSpec(
    prefKey: 'restrictedMask',
    zhLabel: '敏感遮罩',
    enLabel: 'R-18 Mask',
    icon: Icons.visibility_off_outlined,
    defaultSlot: CardSnapSlot.topRight,
    defaultEnabled: false,
  ),
];

/// Experimental Visual Declarative Card & Feed Studio:
/// - Visual layout preset cards
/// - Interactive card preview with long-press-to-resize (scales card width)
/// - Long-press any placed UI element to remove it from the card
/// - Drag components from the bottom palette (or between slots) to snap onto
///   any of the 5 declarative slots (topLeft / topRight / bottomLeft / bottomRight / footer)
class VisualCardFeedStudio extends StatefulWidget {
  const VisualCardFeedStudio({
    required this.values,
    required this.preferences,
    required this.onChanged,
    this.onPreviewWidth,
    super.key,
  });

  final Map<String, dynamic> values;
  final SharedPreferences preferences;
  final Future<void> Function(String key, dynamic value) onChanged;
  final ValueChanged<int>? onPreviewWidth;

  @override
  State<VisualCardFeedStudio> createState() => _VisualCardFeedStudioState();
}

class _VisualCardFeedStudioState extends State<VisualCardFeedStudio> {
  late final Map<String, CardSnapSlot> _slots = _loadSlots();
  bool _resizingCard = false;
  bool _draggingElement = false;
  String? _pendingDeleteKey;
  double? _draftWidth;

  Map<String, CardSnapSlot> _loadSlots() {
    final map = <String, CardSnapSlot>{
      for (final c in _kCardComponents) c.prefKey: c.defaultSlot,
    };
    final raw = widget.preferences.getString(_kCardSlotMapPrefKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final slot = CardSnapSlot.values
                .where((s) => s.name == entry.value)
                .firstOrNull;
            if (slot != null) map['${entry.key}'] = slot;
          }
        }
      } catch (_) {}
    }
    return map;
  }

  Future<void> _saveSlots() async {
    final encoded = jsonEncode({
      for (final entry in _slots.entries) entry.key: entry.value.name,
    });
    await widget.preferences.setString(_kCardSlotMapPrefKey, encoded);
  }

  bool _isEnabled(_CardComponentSpec spec) {
    final raw = widget.values[spec.prefKey];
    if (raw is bool) return raw;
    return spec.defaultEnabled;
  }

  double get _currentCardWidth {
    if (_draftWidth != null) return _draftWidth!;
    final raw = (widget.values['columnWidth'] as num?)?.toDouble() ?? 0;
    if (raw > 0) return raw.clamp(120.0, 320.0);
    return switch (widget.values['densityPortrait']) {
      'compact' => 150.0,
      'comfortable' => 240.0,
      _ => 190.0,
    };
  }

  Future<void> _snapComponentToSlot(String prefKey, CardSnapSlot slot) async {
    HapticFeedback.selectionClick();
    setState(() {
      _slots[prefKey] = slot;
      _pendingDeleteKey = null;
      _draggingElement = false;
    });
    await _saveSlots();
    final spec = _kCardComponents.firstWhere((c) => c.prefKey == prefKey);
    if (!_isEnabled(spec)) {
      await widget.onChanged(prefKey, true);
    }
  }

  Future<void> _removeComponent(String prefKey) async {
    HapticFeedback.lightImpact();
    setState(() => _pendingDeleteKey = null);
    await widget.onChanged(prefKey, false);
  }

  @override
  Widget build(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final layout = '${widget.values['layout'] ?? 'masonry'}';
    final cardWidth = _currentCardWidth;
    final visualWidth = (cardWidth * 0.92).clamp(132.0, 272.0);
    final coverContain = widget.values['coverFit'] == 'contain';

    final layouts = [
      ('masonry', isZh ? '瀑布流' : 'Masonry', Icons.dashboard_outlined),
      ('grid', isZh ? '网格' : 'Grid', Icons.grid_view_outlined),
      ('image', isZh ? '纯图' : 'Images', Icons.photo_library_outlined),
      ('list', isZh ? '列表' : 'List', Icons.view_agenda_outlined),
      ('post', isZh ? '帖子流' : 'Feed', Icons.article_outlined),
      ('timeline', isZh ? '时间线' : 'Timeline', Icons.view_timeline_outlined),
    ];

    List<_CardComponentSpec> placedIn(CardSnapSlot slot) => [
      for (final spec in _kCardComponents)
        if (_isEnabled(spec) && _slots[spec.prefKey] == slot) spec,
    ];

    return Container(
      key: const ValueKey('declarative-card-studio'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: tokens.border.withValues(alpha: 0.65),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header + quick instructions
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(
              children: [
                Icon(
                  Icons.auto_fix_high_rounded,
                  size: 18,
                  color: tokens.accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isZh
                            ? '可视化卡片声明式画布（实验）'
                            : 'Visual Declarative Card Studio',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        isZh
                            ? '长按卡片缩放大小 · 长按元素删除 · 从底部拖入组件磁吸排布'
                            : 'Long-press card to resize · Long-press element to delete · Drag to snap',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_resizingCard)
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () => setState(() => _resizingCard = false),
                    child: Text(isZh ? '完成' : 'Done'),
                  ),
              ],
            ),
          ),

          // Visual Layout Selector Strip
          SizedBox(
            height: 62,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              itemCount: layouts.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                final (id, label, icon) = layouts[idx];
                final active = layout == id;
                return InkWell(
                  key: ValueKey('studio-layout:$id'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    widget.onChanged('layout', id);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: active
                          ? tokens.accent.withValues(alpha: 0.16)
                          : theme.colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: active
                            ? tokens.accent
                            : tokens.border.withValues(alpha: 0.5),
                        width: active ? 1.4 : 0.7,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          icon,
                          size: 18,
                          color: active ? tokens.accent : tokens.muted,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: active ? tokens.accent : null,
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

          // Interactive Card Canvas Stage
          LayoutBuilder(
            builder: (context, stageConstraints) {
              final maxCardW = (stageConstraints.maxWidth - 56).clamp(
                110.0,
                272.0,
              );
              final clampedVisualWidth = visualWidth.clamp(110.0, maxCardW);
              return GestureDetector(
                onTap: () {
                  if (_pendingDeleteKey != null) {
                    setState(() => _pendingDeleteKey = null);
                  }
                },
                child: Container(
                  margin: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                  padding: const EdgeInsets.symmetric(
                    vertical: 14,
                    horizontal: 10,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: _resizingCard || _draggingElement
                          ? tokens.accent.withValues(alpha: 0.75)
                          : tokens.border.withValues(alpha: 0.45),
                      width: _resizingCard || _draggingElement ? 1.4 : 0.7,
                    ),
                  ),
                  child: Column(
                    children: [
                      Center(
                        child: GestureDetector(
                          key: const ValueKey('studio-card-canvas'),
                          onLongPress: () {
                            HapticFeedback.mediumImpact();
                            setState(() {
                              _resizingCard = !_resizingCard;
                              _pendingDeleteKey = null;
                            });
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            width: clampedVisualWidth,
                            decoration: BoxDecoration(
                              color: tokens.surface,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: _resizingCard
                                    ? tokens.accent
                                    : tokens.border.withValues(alpha: 0.7),
                                width: _resizingCard ? 2.0 : 0.8,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.18),
                                  blurRadius: 14,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Cover area with 4 corner magnetic snap slots
                                AspectRatio(
                                  aspectRatio: layout == 'grid'
                                      ? 1.0
                                      : layout == 'list'
                                      ? 1.65
                                      : 0.88,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      ColoredBox(
                                        color: theme
                                            .colorScheme
                                            .surfaceContainerHighest,
                                        child: Image.asset(
                                          galleryAppIconAsset,
                                          cacheWidth: 256,
                                          fit: coverContain
                                              ? BoxFit.contain
                                              : BoxFit.cover,
                                          errorBuilder: (_, _, _) =>
                                              const Center(
                                                child: Icon(
                                                  Icons.image_outlined,
                                                ),
                                              ),
                                        ),
                                      ),
                                      if (_isEnabled(
                                        _kCardComponents.last,
                                      )) // sensitive mask preview
                                        ColoredBox(
                                          color: Colors.black.withValues(
                                            alpha: 0.48,
                                          ),
                                          child: Center(
                                            child: Icon(
                                              Icons.visibility_off_rounded,
                                              color: Colors.white.withValues(
                                                alpha: 0.85,
                                              ),
                                              size: 24,
                                            ),
                                          ),
                                        ),
                                      // 4 Corner Snap Slots
                                      Positioned(
                                        left: 6,
                                        top: 6,
                                        child: _buildSnapSlot(
                                          context,
                                          CardSnapSlot.topLeft,
                                          isZh ? '左上' : 'TL',
                                          placedIn(CardSnapSlot.topLeft),
                                        ),
                                      ),
                                      Positioned(
                                        right: 6,
                                        top: 6,
                                        child: _buildSnapSlot(
                                          context,
                                          CardSnapSlot.topRight,
                                          isZh ? '右上' : 'TR',
                                          placedIn(CardSnapSlot.topRight),
                                        ),
                                      ),
                                      Positioned(
                                        left: 6,
                                        bottom: 6,
                                        child: _buildSnapSlot(
                                          context,
                                          CardSnapSlot.bottomLeft,
                                          isZh ? '左下' : 'BL',
                                          placedIn(CardSnapSlot.bottomLeft),
                                        ),
                                      ),
                                      Positioned(
                                        right: 6,
                                        bottom: 6,
                                        child: _buildSnapSlot(
                                          context,
                                          CardSnapSlot.bottomRight,
                                          isZh ? '右下' : 'BR',
                                          placedIn(CardSnapSlot.bottomRight),
                                        ),
                                      ),
                                      if (_resizingCard)
                                        Positioned(
                                          right: 4,
                                          bottom: 4,
                                          child: GestureDetector(
                                            onHorizontalDragUpdate: (d) {
                                              final next =
                                                  (_currentCardWidth +
                                                          d.delta.dx)
                                                      .clamp(120.0, 320.0);
                                              setState(
                                                () => _draftWidth = next,
                                              );
                                              widget.onPreviewWidth?.call(
                                                next.round(),
                                              );
                                            },
                                            onHorizontalDragEnd: (_) {
                                              if (_draftWidth != null) {
                                                final commit = _draftWidth!
                                                    .round();
                                                setState(
                                                  () => _draftWidth = null,
                                                );
                                                widget.onChanged(
                                                  'columnWidth',
                                                  commit,
                                                );
                                              }
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.all(5),
                                              decoration: BoxDecoration(
                                                color: tokens.accent,
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                Icons.open_in_full_rounded,
                                                size: 14,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                // Footer Snap Slot
                                if (layout != 'image' ||
                                    _draggingElement ||
                                    placedIn(CardSnapSlot.footer).isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: _buildSnapSlot(
                                      context,
                                      CardSnapSlot.footer,
                                      isZh ? '底部信息槽位' : 'Footer slot',
                                      placedIn(CardSnapSlot.footer),
                                      isFooter: true,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_resizingCard) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Icon(
                              Icons.aspect_ratio_rounded,
                              size: 16,
                              color: tokens.accent,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              isZh
                                  ? '卡片目标宽度：${cardWidth.round()} dp'
                                  : 'Card width: ${cardWidth.round()} dp',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: tokens.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () {
                                setState(() => _draftWidth = null);
                                widget.onChanged('columnWidth', 0);
                              },
                              child: Text(isZh ? '恢复自动' : 'Auto'),
                            ),
                          ],
                        ),
                        Slider(
                          min: 120,
                          max: 320,
                          divisions: 20,
                          value: cardWidth.clamp(120, 320),
                          onChanged: (v) {
                            setState(() => _draftWidth = v);
                            widget.onPreviewWidth?.call(v.round());
                          },
                          onChangeEnd: (v) {
                            setState(() => _draftWidth = null);
                            widget.onChanged('columnWidth', v.round());
                          },
                        ),
                      ],
                      if (_pendingDeleteKey != null) ...[
                        const SizedBox(height: 10),
                        Builder(
                          builder: (context) {
                            final spec = _kCardComponents.firstWhere(
                              (c) => c.prefKey == _pendingDeleteKey,
                            );
                            return Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                FilledButton.icon(
                                  key: ValueKey(
                                    'studio-confirm-delete:${spec.prefKey}',
                                  ),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: tokens.danger,
                                    foregroundColor: Colors.white,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 16,
                                  ),
                                  label: Text(
                                    isZh
                                        ? '移除「${spec.label(true)}」'
                                        : 'Remove ${spec.label(false)}',
                                  ),
                                  onPressed: () =>
                                      _removeComponent(spec.prefKey),
                                ),
                                const SizedBox(width: 8),
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _pendingDeleteKey = null),
                                  child: Text(ht('hCancel393')),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),

          // Bottom Draggable UI Component Palette
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
            child: Text(
              isZh
                  ? '可选 UI 组件库（拖动到上方预览框吸附）'
                  : 'UI Component Library (Drag to snap)',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: tokens.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          SizedBox(
            key: const ValueKey('declarative-component-palette'),
            height: 56,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
              itemCount: _kCardComponents.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                final spec = _kCardComponents[idx];
                final placed = _isEnabled(spec);
                final pill = Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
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
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        placed ? Icons.check_circle_rounded : spec.icon,
                        size: 15,
                        color: placed ? tokens.accent : tokens.muted,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        spec.label(isZh),
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: placed ? tokens.accent : null,
                        ),
                      ),
                    ],
                  ),
                );
                return Draggable<String>(
                  key: ValueKey('palette-item:${spec.prefKey}'),
                  data: spec.prefKey,
                  onDragStarted: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _draggingElement = true;
                      _pendingDeleteKey = null;
                    });
                  },
                  onDragEnd: (_) {
                    if (mounted) setState(() => _draggingElement = false);
                  },
                  feedback: Material(
                    color: Colors.transparent,
                    child: Transform.scale(scale: 1.06, child: pill),
                  ),
                  childWhenDragging: Opacity(opacity: 0.4, child: pill),
                  child: GestureDetector(
                    onTap: () => widget.onChanged(spec.prefKey, !placed),
                    child: pill,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSnapSlot(
    BuildContext context,
    CardSnapSlot slot,
    String hint,
    List<_CardComponentSpec> items, {
    bool isFooter = false,
  }) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);

    return DragTarget<String>(
      key: ValueKey('snap-slot:${slot.name}'),
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (details) =>
          _snapComponentToSlot(details.data, slot),
      builder: (context, candidates, _) {
        final hovered = candidates.isNotEmpty;
        final showPlaceholder = _draggingElement || hovered;
        if (items.isEmpty && !showPlaceholder) {
          return const SizedBox.shrink();
        }
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          constraints: BoxConstraints(
            minWidth: isFooter ? double.infinity : 46,
            minHeight: isFooter ? 34 : 24,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: hovered ? 6 : 4,
            vertical: hovered ? 4 : 2,
          ),
          decoration: BoxDecoration(
            color: hovered
                ? tokens.accent.withValues(alpha: 0.32)
                : showPlaceholder
                ? Colors.black.withValues(alpha: 0.42)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: showPlaceholder
                ? Border.all(
                    color: hovered
                        ? tokens.accent
                        : Colors.white.withValues(alpha: 0.45),
                    width: hovered ? 1.5 : 0.9,
                  )
                : null,
          ),
          child: items.isEmpty
              ? Center(
                  child: Text(
                    hint,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              : Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final spec in items)
                      _buildPlacedElementChip(
                        context,
                        spec,
                        isZh,
                        isFooter: isFooter,
                      ),
                  ],
                ),
        );
      },
    );
  }

  Widget _buildPlacedElementChip(
    BuildContext context,
    _CardComponentSpec spec,
    bool isZh, {
    required bool isFooter,
  }) {
    final tokens = WowDesignTokens.of(context);
    final selectedForDelete = _pendingDeleteKey == spec.prefKey;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: selectedForDelete
            ? tokens.danger
            : isFooter
            ? tokens.accent.withValues(alpha: 0.14)
            : const Color(0xCC121418),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: selectedForDelete
              ? Colors.white
              : isFooter
              ? tokens.accent.withValues(alpha: 0.45)
              : Colors.white.withValues(alpha: 0.25),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            selectedForDelete ? Icons.close_rounded : spec.icon,
            size: 11,
            color: selectedForDelete
                ? Colors.white
                : isFooter
                ? tokens.accent
                : Colors.white,
          ),
          const SizedBox(width: 3),
          Text(
            spec.label(isZh),
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: selectedForDelete
                  ? Colors.white
                  : isFooter
                  ? Theme.of(context).colorScheme.onSurface
                  : Colors.white,
            ),
          ),
        ],
      ),
    );
    return Draggable<String>(
      key: ValueKey('placed-el:${spec.prefKey}'),
      data: spec.prefKey,
      onDragStarted: () => setState(() {
        _draggingElement = true;
        _pendingDeleteKey = null;
      }),
      onDragEnd: (_) {
        if (mounted) setState(() => _draggingElement = false);
      },
      feedback: Material(
        color: Colors.transparent,
        child: Transform.scale(scale: 1.08, child: chip),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: chip),
      child: GestureDetector(
        onLongPress: () {
          HapticFeedback.mediumImpact();
          setState(() => _pendingDeleteKey = spec.prefKey);
        },
        child: chip,
      ),
    );
  }
}

/// Real-time visual preview header for Image Browsing settings.
class VisualImageBrowsingPreview extends StatelessWidget {
  const VisualImageBrowsingPreview({required this.values, super.key});

  final Map<String, dynamic> values;

  @override
  Widget build(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final blackBg = values['readerBackground'] != 'theme';
    final showPage = values['readerPageNumber'] != false;
    final doubleTap = values['readerDoubleTap'] != false;
    final scaleText = '${values['readerDoubleTapScale'] ?? '2.0'}×';
    final directSave = values['longPressSaveDirect'] == true;
    final quality = switch ('${values['fullscreenQuality'] ?? 'large'}') {
      'original' => isZh ? '原图' : 'Original',
      'medium' => isZh ? '标准' : 'Standard',
      _ => isZh ? '高清' : 'HD',
    };

    return Container(
      key: const ValueKey('visual-image-preview'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      height: 124,
      decoration: BoxDecoration(
        color: blackBg ? const Color(0xFF0A0B0E) : tokens.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tokens.border.withValues(alpha: 0.7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset(
                galleryAppIconAsset,
                width: 72,
                height: 72,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Icon(
                  Icons.photo_outlined,
                  color: Colors.white54,
                  size: 36,
                ),
              ),
            ),
          ),
          if (showPage)
            Positioned(
              top: 10,
              right: 12,
              child: _PreviewBadge(label: '1 / 8'),
            ),
          Positioned(
            top: 10,
            left: 12,
            child: _PreviewBadge(label: quality, accent: tokens.accent),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 10,
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _PreviewBadge(
                  label: doubleTap
                      ? (isZh ? '双击放大 $scaleText' : 'Double-tap $scaleText')
                      : (isZh ? '双击缩放已关' : 'Double-tap off'),
                ),
                _PreviewBadge(
                  label: directSave
                      ? (isZh ? '长按直接保存' : 'Hold saves directly')
                      : (isZh ? '长按弹出菜单' : 'Hold opens menu'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Real-time visual preview header for Manga Browsing settings.
class VisualMangaBrowsingPreview extends StatelessWidget {
  const VisualMangaBrowsingPreview({required this.values, super.key});

  final Map<String, dynamic> values;

  @override
  Widget build(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final mode = '${values['readerMode'] ?? 'ltr'}';
    final tapZones = values['readerTapZones'] == true;
    final volumeKeys = values['readerVolumeKeys'] == true;
    final keepAwake = values['readerKeepScreenOn'] == true;
    final modeLabel = switch (mode) {
      'rtl' => isZh ? '← 右到左翻页' : '← RTL Paging',
      'vertical' => isZh ? '↓ 纵向分页' : '↓ Vertical Pages',
      'continuous' => isZh ? '⇣ 连续条漫' : '⇣ Webtoon Strip',
      _ => isZh ? '左到右翻页 →' : 'LTR Paging →',
    };

    return Container(
      key: const ValueKey('visual-manga-preview'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      height: 158,
      decoration: BoxDecoration(
        color: const Color(0xFF101319),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tokens.border.withValues(alpha: 0.7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Simulated manga panels
          Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                    ),
                    child: Center(
                      child: Text(
                        mode == 'rtl' ? 'P2' : 'P1',
                        style: const TextStyle(
                          color: Colors.white60,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: tokens.accent.withValues(alpha: 0.55),
                      ),
                    ),
                    child: Center(
                      child: Text(
                        mode == 'rtl' ? 'P1' : 'P2',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (tapZones)
            Row(
              children: [
                Expanded(
                  child: Container(
                    color: tokens.accent.withValues(alpha: 0.18),
                    alignment: Alignment.center,
                    child: Text(
                      isZh ? '上一页' : 'Prev',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      isZh ? '控栏' : 'Menu',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Container(
                    color: tokens.accent.withValues(alpha: 0.18),
                    alignment: Alignment.center,
                    child: Text(
                      isZh ? '下一页' : 'Next',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          Positioned(
            top: 10,
            left: 12,
            child: _PreviewBadge(label: modeLabel, accent: tokens.accent),
          ),
          Positioned(
            left: 12,
            bottom: 10,
            child: Wrap(
              spacing: 6,
              children: [
                if (volumeKeys)
                  _PreviewBadge(label: isZh ? '音量键翻页' : 'Vol keys'),
                if (keepAwake) _PreviewBadge(label: isZh ? '常亮' : 'Keep awake'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Real-time visual preview header for Video Browsing settings.
class VisualVideoBrowsingPreview extends StatelessWidget {
  const VisualVideoBrowsingPreview({
    required this.values,
    required this.previewMode,
    super.key,
  });

  final Map<String, dynamic> values;
  final String previewMode;

  @override
  Widget build(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final muted = values['muted'] == true;
    final speed = (values['speed'] as num? ?? 1.0).toDouble();
    final vertical = values['verticalFeed'] == true;
    final subBg = values['subtitleBackground'] == true;

    return Container(
      key: const ValueKey('visual-video-preview'),
      margin: const EdgeInsets.only(bottom: 14),
      height: 152,
      decoration: BoxDecoration(
        color: const Color(0xFF0C0F14),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tokens.border.withValues(alpha: 0.7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: vertical ? 72 : 176,
              height: 112,
              decoration: BoxDecoration(
                color: tokens.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: tokens.accent.withValues(alpha: 0.55),
                ),
              ),
              child: const Center(
                child: Icon(
                  Icons.play_circle_fill_rounded,
                  color: Colors.white,
                  size: 38,
                ),
              ),
            ),
          ),
          Positioned(
            top: 10,
            left: 12,
            child: _PreviewBadge(
              label: previewMode == 'playback'
                  ? (isZh ? '长按动态预览' : 'Hold live preview')
                  : (isZh ? '长按静态封面' : 'Hold cover preview'),
              accent: tokens.accent,
            ),
          ),
          Positioned(
            top: 10,
            right: 12,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PreviewBadge(
                  label:
                      '${speed.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}×',
                ),
                const SizedBox(width: 6),
                _PreviewBadge(
                  label: muted
                      ? (isZh ? '静音' : 'Muted')
                      : (isZh ? '有声' : 'Audio'),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 10,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: subBg
                      ? Colors.black.withValues(alpha: 0.72)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isZh ? '字幕样式预览 · Subtitle Preview' : 'Subtitle Preview',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    shadows: [Shadow(color: Colors.black, blurRadius: 4)],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewBadge extends StatelessWidget {
  const _PreviewBadge({required this.label, this.accent});

  final String label;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: accent != null
            ? accent!.withValues(alpha: 0.25)
            : const Color(0xB8000000),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: accent != null
              ? accent!.withValues(alpha: 0.75)
              : Colors.white.withValues(alpha: 0.22),
          width: 0.8,
        ),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
