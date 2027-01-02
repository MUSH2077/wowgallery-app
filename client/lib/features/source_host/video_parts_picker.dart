import '../../shared/widgets/wow_containers.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/gallery_panels.dart';
import 'gallery_declarative_layouts.dart' show formatMediaDuration;
import 'source_widgets.dart';

/// Adaptive multi-part video selector (Proposal A):
/// - Header with current progress (`Px / N`) and an "All N >" drawer trigger.
/// - 2–4 parts render as a balanced 2-column card grid with no dead trailing gap.
/// - 5+ parts render as a horizontal row of 2-line info cards that auto-scroll
///   to keep the active part visible.
/// - Tapping "All >" opens a bottom sheet beneath the player with List/Grid
///   view switching without interrupting playback.
class VideoPartsPicker extends StatefulWidget {
  const VideoPartsPicker({
    super.key,
    required this.work,
    required this.parts,
    required this.selected,
    required this.onSelect,
    this.offlineAssetIds = const <String>{},
  });

  final SourceWork work;
  final List<int> parts;
  final int selected;
  final ValueChanged<String> onSelect;
  final Set<String> offlineAssetIds;

  @override
  State<VideoPartsPicker> createState() => _VideoPartsPickerState();
}

class _VideoPartsPickerState extends State<VideoPartsPicker> {
  static const double _cardWidth = 152.0;
  static const double _cardGap = 8.0;

  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: _targetOffsetFor(widget.selected),
  );

  int _selectedOrder(int assetIndex) {
    final pos = widget.parts.indexOf(assetIndex);
    return pos < 0 ? 0 : pos;
  }

  double _targetOffsetFor(int assetIndex) {
    final pos = _selectedOrder(assetIndex);
    if (pos <= 0) return 0;
    return (pos * (_cardWidth + _cardGap) - 24).clamp(0.0, double.infinity);
  }

  @override
  void didUpdateWidget(covariant VideoPartsPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected ||
        oldWidget.work.id != widget.work.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
    }
  }

  void _scrollToSelected() {
    if (!mounted || widget.parts.length < 5 || !_scroll.hasClients) return;
    final position = _scroll.position;
    final target = _targetOffsetFor(
      widget.selected,
    ).clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((position.pixels - target).abs() < 4) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      unawaited(
        _scroll.animateTo(
          target,
          duration: WowDesignTokens.standardMotion,
          curve: WowDesignTokens.emphasizedDecelerate,
        ),
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String _partId(int assetIndex) =>
      SourceMediaItem.fromJson(widget.work.assets[assetIndex]).id;

  String _partTitle(int assetIndex) {
    final raw = widget.work.assets[assetIndex]['title'];
    return raw is String ? sourcePlainText(raw).trim() : '';
  }

  String _partDuration(int assetIndex) =>
      formatMediaDuration(widget.work.assets[assetIndex]['durationMs'] as num?);

  Future<void> _showAllParts() async {
    final picked = await showWowActionSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 0.66,
        child: SafeArea(
          top: false,
          child: _AllVideoPartsSheet(
            work: widget.work,
            parts: widget.parts,
            selected: widget.selected,
            offlineAssetIds: widget.offlineAssetIds,
          ),
        ),
      ),
    );
    if (!mounted || picked == null) return;
    final currentId = _partId(widget.selected);
    if (picked != currentId) {
      widget.onSelect(picked);
    }
  }

  Widget _buildPartCard(
    BuildContext context,
    int order, {
    required bool compactGrid,
  }) {
    final assetIndex = widget.parts[order];
    final id = _partId(assetIndex);
    final isSelected = assetIndex == widget.selected;
    final isOffline = widget.offlineAssetIds.contains(id);
    final title = _partTitle(assetIndex);
    final duration = _partDuration(assetIndex);
    final number = 'P${HostStrings.number(order + 1)}';
    final displayTitle = title.isEmpty ? number : title;
    final tooltipText = title.isEmpty ? number : '$number $title';

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final cardWidth = _cardWidth * (1 + (textScale - 1).clamp(0.0, 1.0) * 0.45);

    final bgColor = isSelected
        ? scheme.primaryContainer.withValues(alpha: 0.52)
        : scheme.surfaceContainerLow;
    final borderColor = isSelected
        ? scheme.primary
        : tokens.border.withValues(alpha: 0.65);

    return Tooltip(
      message: tooltipText,
      child: Semantics(
        key: ValueKey(('detail-video-part', id)),
        button: true,
        selected: isSelected,
        label: tooltipText,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              if (!isSelected) widget.onSelect(id);
            },
            borderRadius: BorderRadius.circular(12),
            child: AnimatedContainer(
              duration: reduceMotion
                  ? Duration.zero
                  : WowDesignTokens.fastMotion,
              curve: WowDesignTokens.standardEasing,
              constraints: BoxConstraints(
                minHeight: compactGrid ? 64 : 68,
                minWidth: compactGrid ? 0 : cardWidth,
                maxWidth: compactGrid ? double.infinity : cardWidth,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: borderColor,
                  width: isSelected ? 1.25 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (isSelected) ...[
                        Icon(
                          Icons.equalizer_rounded,
                          size: 14,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          number,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: isSelected ? scheme.primary : tokens.muted,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (isOffline) ...[
                        Icon(
                          Icons.offline_pin_rounded,
                          size: 13,
                          color: tokens.success,
                        ),
                        if (duration.isNotEmpty) const SizedBox(width: 4),
                      ],
                      if (duration.isNotEmpty)
                        Flexible(
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: Text(
                              duration,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: isSelected
                                    ? scheme.primary.withValues(alpha: 0.85)
                                    : tokens.muted,
                                fontSize: 10.5,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    displayTitle,
                    maxLines: textScale > 1.5 && !compactGrid ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: isSelected ? scheme.primary : scheme.onSurface,
                      fontWeight: isSelected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGridStrip(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < widget.parts.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: 8));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _buildPartCard(context, i, compactGrid: true)),
              const SizedBox(width: 8),
              if (i + 1 < widget.parts.length)
                Expanded(
                  child: _buildPartCard(context, i + 1, compactGrid: true),
                )
              else
                const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(mainAxisSize: MainAxisSize.min, children: rows),
    );
  }

  Widget _buildHorizontalStrip(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final cardWidth = _cardWidth * (1 + (textScale - 1).clamp(0.0, 1.0) * 0.45);
    final stripHeight = 84 + (textScale - 1).clamp(0.0, 1.5) * 48;
    return SizedBox(
      height: stripHeight,
      child: ListView.separated(
        key: PageStorageKey((
          'detail-parts',
          widget.work.instanceId,
          widget.work.id,
        )),
        controller: _scroll,
        primary: false,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        scrollDirection: Axis.horizontal,
        itemCount: widget.parts.length,
        separatorBuilder: (_, __) => const SizedBox(width: _cardGap),
        itemBuilder: (context, index) => SizedBox(
          width: cardWidth,
          child: _buildPartCard(context, index, compactGrid: false),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final activeOrder = _selectedOrder(widget.selected) + 1;
    final total = widget.parts.length;

    return Semantics(
      label: ht('hVideoParts'),
      container: true,
      explicitChildNodes: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: GalleryPanel(
          radius: WowDesignTokens.cardRadius,
          backgroundColor: tokens.surface,
          borderColor: tokens.border.withValues(alpha: 0.65),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.video_library_outlined,
                          size: 15,
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          ht('hVideoParts'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer.withValues(
                            alpha: 0.45,
                          ),
                          borderRadius: BorderRadius.circular(
                            WowDesignTokens.pillRadius,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          child: Text(
                            'P${HostStrings.number(activeOrder)} / ${HostStrings.number(total)}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        key: const ValueKey('detail-parts-show-all'),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          tapTargetSize: MaterialTapTargetSize.padded,
                          backgroundColor: tokens.subtle,
                          shape: const StadiumBorder(),
                        ),
                        onPressed: _showAllParts,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              isZh
                                  ? '全部 ${HostStrings.number(total)}'
                                  : 'All ${HostStrings.number(total)}',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: tokens.text,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 17,
                              color: tokens.muted,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (total <= 4)
                  _buildGridStrip(context)
                else
                  _buildHorizontalStrip(context),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AllVideoPartsSheet extends StatefulWidget {
  const _AllVideoPartsSheet({
    required this.work,
    required this.parts,
    required this.selected,
    required this.offlineAssetIds,
  });

  final SourceWork work;
  final List<int> parts;
  final int selected;
  final Set<String> offlineAssetIds;

  @override
  State<_AllVideoPartsSheet> createState() => _AllVideoPartsSheetState();
}

class _AllVideoPartsSheetState extends State<_AllVideoPartsSheet> {
  bool _gridMode = false;

  String _partId(int assetIndex) =>
      SourceMediaItem.fromJson(widget.work.assets[assetIndex]).id;

  String _partTitle(int assetIndex) {
    final raw = widget.work.assets[assetIndex]['title'];
    return raw is String ? sourcePlainText(raw).trim() : '';
  }

  String _partDuration(int assetIndex) =>
      formatMediaDuration(widget.work.assets[assetIndex]['durationMs'] as num?);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Text(
                      ht('hVideoParts'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      HostStrings.number(widget.parts.length),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: tokens.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('detail-parts-sheet-list-mode'),
                tooltip: isZh ? '列表视图' : 'List view',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                isSelected: !_gridMode,
                icon: Icon(
                  Icons.view_list_rounded,
                  color: !_gridMode ? scheme.primary : tokens.muted,
                ),
                onPressed: () => setState(() => _gridMode = false),
              ),
              IconButton(
                key: const ValueKey('detail-parts-sheet-grid-mode'),
                tooltip: isZh ? '网格视图' : 'Grid view',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                isSelected: _gridMode,
                icon: Icon(
                  Icons.grid_view_rounded,
                  color: _gridMode ? scheme.primary : tokens.muted,
                ),
                onPressed: () => setState(() => _gridMode = true),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _gridMode ? _buildGrid(context) : _buildList(context)),
      ],
    );
  }

  Widget _buildList(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    return ListView.separated(
      key: const ValueKey('detail-parts-sheet-list'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
      itemCount: widget.parts.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (itemContext, index) {
        final assetIndex = widget.parts[index];
        final id = _partId(assetIndex);
        final isSelected = assetIndex == widget.selected;
        final isOffline = widget.offlineAssetIds.contains(id);
        final title = _partTitle(assetIndex);
        final duration = _partDuration(assetIndex);
        final number = 'P${HostStrings.number(index + 1)}';
        return Material(
          key: ValueKey(('detail-video-part-sheet-item', id)),
          color: isSelected
              ? scheme.primaryContainer.withValues(alpha: 0.42)
              : tokens.subtle.withValues(alpha: 0.55),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
            side: BorderSide(
              color: isSelected
                  ? scheme.primary.withValues(alpha: 0.72)
                  : tokens.border.withValues(alpha: 0.55),
              width: isSelected ? 1.2 : 0.6,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => Navigator.of(itemContext).pop(id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    constraints: const BoxConstraints(
                      minWidth: 38,
                      minHeight: 32,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? scheme.primary.withValues(alpha: 0.16)
                          : tokens.surface,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: isSelected
                            ? scheme.primary.withValues(alpha: 0.5)
                            : tokens.border.withValues(alpha: 0.6),
                        width: 0.6,
                      ),
                    ),
                    child: isSelected
                        ? Icon(
                            Icons.equalizer_rounded,
                            size: 16,
                            color: scheme.primary,
                          )
                        : Text(
                            number,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: tokens.muted,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title.isEmpty ? number : title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: isSelected ? scheme.primary : tokens.text,
                        fontWeight: isSelected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (isOffline || duration.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isOffline) ...[
                          Icon(
                            Icons.offline_pin_rounded,
                            size: 16,
                            color: tokens.success,
                          ),
                          if (duration.isNotEmpty) const SizedBox(width: 6),
                        ],
                        if (duration.isNotEmpty)
                          Text(
                            duration,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildGrid(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 520
            ? 5
            : (textScale > 1.5 ? 3 : 4);
        final ratio = (1.45 / (1 + (textScale - 1).clamp(0.0, 1.0) * 0.4))
            .clamp(1.0, 1.5);
        return GridView.builder(
          key: const ValueKey('detail-parts-sheet-grid'),
          padding: const EdgeInsets.all(12),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: ratio,
          ),
          itemCount: widget.parts.length,
          itemBuilder: (itemContext, index) {
            final assetIndex = widget.parts[index];
            final id = _partId(assetIndex);
            final isSelected = assetIndex == widget.selected;
            final isOffline = widget.offlineAssetIds.contains(id);
            final title = _partTitle(assetIndex);
            final number = 'P${HostStrings.number(index + 1)}';
            return Tooltip(
              message: title.isEmpty ? number : '$number $title',
              child: Material(
                key: ValueKey(('detail-video-part-sheet-grid-item', id)),
                color: isSelected
                    ? scheme.primaryContainer.withValues(alpha: 0.6)
                    : scheme.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(
                    color: isSelected
                        ? scheme.primary
                        : tokens.border.withValues(alpha: 0.65),
                    width: isSelected ? 1.25 : 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(itemContext).pop(id),
                  child: Stack(
                    children: [
                      Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isSelected) ...[
                              Icon(
                                Icons.equalizer_rounded,
                                size: 14,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 2),
                            ],
                            Text(
                              number,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: isSelected
                                    ? scheme.primary
                                    : scheme.onSurface,
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isOffline)
                        Positioned(
                          right: 4,
                          top: 4,
                          child: Icon(
                            Icons.offline_pin_rounded,
                            size: 11,
                            color: tokens.success,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
