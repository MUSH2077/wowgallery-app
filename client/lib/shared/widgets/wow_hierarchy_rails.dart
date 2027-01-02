import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/design_tokens.dart';
import '../../core/haptics.dart';
import 'motion/wow_motion.dart';
import 'wow_motion_kit.dart';

/// Immutable descriptor for one item inside [WowEditorialTabStrip],
/// [WowSubScopeRail], [WowIntegratedScopeHeader], or [WowSegmentedPillBar].
@immutable
class WowScopeItem {
  const WowScopeItem({
    required this.id,
    required this.label,
    this.icon,
    this.badgeText,
    this.semanticLabel,
    this.removable = false,
    this.itemKey,
  });

  final String id;
  final String label;
  final IconData? icon;
  final String? badgeText;
  final String? semanticLabel;
  final bool removable;
  final Key? itemKey;
}

class _RailDragPayload {
  const _RailDragPayload(this.scopeToken, this.itemId);
  final Object scopeToken;
  final String itemId;
}

void _playRailShatterOverlay(
  BuildContext context,
  GlobalKey? itemKey,
  Color color,
) {
  if (MediaQuery.disableAnimationsOf(context)) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final ctx = itemKey?.currentContext;
  if (overlay == null || ctx == null) return;
  final box = ctx.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize || !box.attached) return;
  final center = box.localToGlobal(box.size.center(Offset.zero));
  const burstSize = 64.0;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => Positioned(
      left: center.dx - burstSize / 2,
      top: center.dy - burstSize / 2,
      child: WowShatterBurst(
        color: color,
        size: burstSize,
        onCompleted: () {
          if (entry.mounted) entry.remove();
        },
      ),
    ),
  );
  overlay.insert(entry);
}

class _RailDoneButton extends StatelessWidget {
  const _RailDoneButton({
    required this.label,
    required this.onPressed,
    this.compact = false,
    super.key,
  });

  final String label;
  final VoidCallback onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      child: WowSpringPress(
        pressedScale: 0.94,
        onTap: () {
          unawaited(WowHaptics.selectionClick());
          onPressed();
        },
        child: Container(
          constraints: BoxConstraints(
            minHeight: compact ? 30 : 34,
            minWidth: 48,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
            border: Border.all(
              color: scheme.primary.withValues(alpha: 0.45),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.check_rounded,
                size: compact ? 14 : 15,
                color: scheme.primary,
              ),
              const SizedBox(width: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: compact ? 12 : 12.5,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _buildRailDragFeedback(
  BuildContext context,
  WowScopeItem item,
  WowDesignTokens tokens,
  ColorScheme scheme,
) => Material(
  type: MaterialType.transparency,
  child: Container(
    constraints: const BoxConstraints(minHeight: 34),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(
      color: tokens.raised,
      borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
      border: Border.all(color: scheme.primary, width: 1.2),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.22),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ],
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (item.icon != null) ...[
          Icon(item.icon, size: 14, color: scheme.primary),
          const SizedBox(width: 4),
        ],
        Text(
          item.label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: tokens.text,
          ),
        ),
      ],
    ),
  ),
);

/// Sleek extensible `+` button anchored to hierarchy rails so users can
/// restore or add hidden/declarative partitions without ever being locked out.
///
/// When [inline] is `true`, it sits tightly right after the last item in a
/// horizontal rail instead of floating across empty space at the far edge.
class WowRailAddButton extends StatelessWidget {
  const WowRailAddButton({
    required this.onPressed,
    this.tooltip,
    this.badgeCount = 0,
    this.compact = false,
    this.inline = false,
    super.key,
  });

  final VoidCallback? onPressed;
  final String? tooltip;
  final int badgeCount;
  final bool compact;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final visualSize = inline ? 26.0 : (compact ? 28.0 : 32.0);
    final enabled = onPressed != null;

    Widget button = Container(
      width: visualSize,
      height: visualSize,
      decoration: BoxDecoration(
        color: inline ? tokens.subtle.withValues(alpha: 0.72) : tokens.subtle,
        shape: BoxShape.circle,
        border: Border.all(
          color: tokens.border.withValues(alpha: 0.55),
          width: 0.5,
        ),
      ),
      child: Icon(
        Icons.add_rounded,
        size: inline ? 15 : (compact ? 16 : 18),
        color: enabled ? tokens.muted : tokens.muted.withValues(alpha: 0.4),
      ),
    );

    if (badgeCount > 0) {
      button = Stack(
        clipBehavior: Clip.none,
        children: [
          button,
          Positioned(
            right: -2,
            top: -2,
            child: Container(
              constraints: const BoxConstraints(minWidth: 13, minHeight: 13),
              padding: const EdgeInsets.symmetric(horizontal: 2.5),
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
                border: Border.all(color: tokens.surface, width: 1.1),
              ),
              alignment: Alignment.center,
              child: Text(
                badgeCount > 9 ? '9+' : '$badgeCount',
                style: TextStyle(
                  fontSize: 8.5,
                  height: 1.0,
                  fontWeight: FontWeight.w700,
                  color: scheme.onPrimary,
                ),
              ),
            ),
          ),
        ],
      );
    }

    final hitBox = ConstrainedBox(
      constraints: inline
          ? const BoxConstraints(minWidth: 36, minHeight: 38)
          : const BoxConstraints(minWidth: 44, minHeight: 44),
      child: Center(child: button),
    );

    final interactive = WowSpringPress(
      enabled: enabled,
      pressedScale: 0.90,
      onTap: onPressed == null
          ? null
          : () {
              unawaited(WowHaptics.selectionClick());
              onPressed!();
            },
      child: hitBox,
    );

    final semantics = Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      child: interactive,
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: semantics);
    }
    return semantics;
  }
}

/// Shared 2D spring-driven sliding indicator state for hierarchy rails.
/// Uses pure 2D geometry (`left`, `width`) and honors
/// `MediaQuery.disableAnimationsOf(context)`.
mixin _SlidingRailThumbState<T extends StatefulWidget>
    on State<T>, TickerProviderStateMixin<T> {
  final GlobalKey trackKey = GlobalKey();
  final Map<String, GlobalKey> itemKeys = {};
  final ScrollController scrollController = ScrollController();

  late final AnimationController thumbLeft = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );
  late final AnimationController thumbWidth = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );

  bool hasMeasuredThumb = false;
  bool isOverflowing = false;
  double trackWidth = 0;
  final Map<String, ({double left, double width})> itemRects = {};

  void syncOverflow() {
    final overflowing =
        scrollController.hasClients &&
        scrollController.position.maxScrollExtent > 0.5;
    if (overflowing != isOverflowing && mounted) {
      setState(() => isOverflowing = overflowing);
    }
  }

  List<WowScopeItem> get railItems;
  String? get railSelectedId;
  bool get railAllowStretch => false;

  void syncItemKeys() {
    final activeIds = {for (final item in railItems) item.id};
    itemKeys.removeWhere((id, _) => !activeIds.contains(id));
    for (final item in railItems) {
      itemKeys.putIfAbsent(item.id, GlobalKey.new);
    }
  }

  void scheduleThumbMeasure({
    bool snap = false,
    bool scrollToSelected = false,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _measureAndMoveThumb(snap: snap, scrollToSelected: scrollToSelected);
    });
  }

  void _measureAndMoveThumb({
    required bool snap,
    required bool scrollToSelected,
  }) {
    final trackCtx = trackKey.currentContext;
    if (trackCtx == null) return;
    final trackBox = trackCtx.findRenderObject() as RenderBox?;
    if (trackBox == null || !trackBox.hasSize || !trackBox.attached) return;

    trackWidth = trackBox.size.width;
    syncOverflow();
    itemRects.clear();
    for (final item in railItems) {
      final ctx = itemKeys[item.id]?.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) continue;
      final topLeft = box.localToGlobal(Offset.zero, ancestor: trackBox);
      itemRects[item.id] = (left: topLeft.dx, width: box.size.width);
    }

    final selectedId = railSelectedId;
    final target = selectedId == null ? null : itemRects[selectedId];
    if (target == null) {
      if (hasMeasuredThumb) {
        setState(() => hasMeasuredThumb = false);
      }
      return;
    }

    final reduced = MediaQuery.disableAnimationsOf(context);
    if (!hasMeasuredThumb || snap || reduced) {
      thumbLeft.stop();
      thumbWidth.stop();
      thumbLeft.value = target.left;
      thumbWidth.value = target.width;
      if (!hasMeasuredThumb && mounted) {
        setState(() => hasMeasuredThumb = true);
      }
    } else {
      const spring = SpringDescription(
        mass: 1.0,
        stiffness: 500.0,
        damping: 48.0,
      );
      thumbLeft.animateWith(
        SpringSimulation(spring, thumbLeft.value, target.left, 0.0),
      );
      thumbWidth.animateWith(
        SpringSimulation(spring, thumbWidth.value, target.width, 0.0),
      );
    }

    if (scrollToSelected && selectedId != null) {
      final selectedCtx = itemKeys[selectedId]?.currentContext;
      if (selectedCtx != null && selectedCtx.mounted) {
        Scrollable.ensureVisible(
          selectedCtx,
          alignment: 0.5,
          duration: reduced ? Duration.zero : WowDesignTokens.fastMotion,
          curve: WowDesignTokens.outQuintEnter,
        );
      }
    }
  }

  /// Resolves the item ID at a horizontal coordinate local to the track.
  String? itemIdAtTrackX(double localX) {
    if (railItems.isEmpty || itemRects.isEmpty) return null;
    for (final item in railItems) {
      final rect = itemRects[item.id];
      if (rect == null) continue;
      if (localX >= rect.left && localX <= rect.left + rect.width) {
        return item.id;
      }
    }
    String? bestId;
    double bestDist = double.infinity;
    for (final item in railItems) {
      final rect = itemRects[item.id];
      if (rect == null) continue;
      final center = rect.left + rect.width / 2;
      final dist = (localX - center).abs();
      if (dist < bestDist) {
        bestDist = dist;
        bestId = item.id;
      }
    }
    return bestId;
  }

  /// Computes a clamped pure-2D thumb rectangle with subtle velocity stretch.
  ({double left, double width}) resolvedThumbRect(BuildContext context) {
    final rawLeft = thumbLeft.value;
    final rawWidth = math.max(0.0, thumbWidth.value);
    if (!railAllowStretch ||
        MediaQuery.disableAnimationsOf(context) ||
        trackWidth <= 0) {
      final clampedLeft = trackWidth > 0
          ? rawLeft.clamp(0.0, math.max(0.0, trackWidth - rawWidth)).toDouble()
          : rawLeft;
      return (left: clampedLeft, width: rawWidth);
    }
    final velocity = thumbLeft.velocity.abs();
    final stretchFraction = (velocity / 6000.0).clamp(0.0, 0.04);
    final extra = rawWidth * stretchFraction;
    final stretchedWidth = math.min(trackWidth, rawWidth + extra);
    final centeredLeft = rawLeft - (stretchedWidth - rawWidth) / 2;
    final clampedLeft = centeredLeft
        .clamp(0.0, math.max(0.0, trackWidth - stretchedWidth))
        .toDouble();
    return (left: clampedLeft, width: stretchedWidth);
  }

  @override
  void dispose() {
    thumbLeft.dispose();
    thumbWidth.dispose();
    scrollController.dispose();
    super.dispose();
  }
}

/// Zero-waste flush-left editorial typographic tab strip:
/// - Zero boxed container, zero dead centered whitespace.
/// - Pure-2D spring baseline bar that glides and subtly stretches under the
///   active label.
/// - Supports horizontal scrubbing across tabs, optional inline trailing `+`,
///   and `editing` / `jiggleAnimation` delete hooks for declarative editing.
class WowEditorialTabStrip extends StatefulWidget {
  const WowEditorialTabStrip({
    required this.items,
    required this.selectedId,
    required this.onSelected,
    this.compact = false,
    this.inline = false,
    this.onAdd,
    this.addTooltip,
    this.addButtonKey,
    this.addBadgeCount = 0,
    this.editing = false,
    this.jiggleAnimation,
    this.onItemLongPress,
    this.onRemoveItem,
    this.onEditingChanged,
    this.onReorderItem,
    this.minVisibleItems = 1,
    this.doneLabel,
    this.doneButtonKey,
    this.shatterOnRemove = true,
    this.dragScopeToken,
    this.enableStretch = true,
    this.padding,
    super.key,
  });

  final List<WowScopeItem> items;
  final String? selectedId;
  final ValueChanged<String> onSelected;
  final bool compact;

  /// When `true`, shrinks-wraps horizontally so it can share a single row
  /// inside [WowIntegratedScopeHeader] beside a divider and sub-scope rail.
  final bool inline;
  final VoidCallback? onAdd;
  final String? addTooltip;
  final Key? addButtonKey;
  final int addBadgeCount;
  final bool editing;
  final Animation<double>? jiggleAnimation;
  final ValueChanged<String>? onItemLongPress;
  final ValueChanged<String>? onRemoveItem;
  final ValueChanged<bool>? onEditingChanged;
  final void Function(int oldIndex, int newIndex)? onReorderItem;
  final int minVisibleItems;
  final String? doneLabel;
  final Key? doneButtonKey;
  final bool shatterOnRemove;
  final Object? dragScopeToken;
  final bool enableStretch;
  final EdgeInsetsGeometry? padding;

  @override
  State<WowEditorialTabStrip> createState() => _WowEditorialTabStripState();
}

class _WowEditorialTabStripState extends State<WowEditorialTabStrip>
    with
        TickerProviderStateMixin,
        _SlidingRailThumbState<WowEditorialTabStrip> {
  String? _lastScrubbedId;
  bool _selfEditing = false;
  String? _activeLongPressDragId;
  AnimationController? _ownedJiggleCtrl;
  final Object _defaultDragScopeToken = Object();

  bool get _isEditing => widget.editing || _selfEditing;
  bool get _canDirectEdit =>
      widget.onReorderItem != null || widget.onRemoveItem != null;
  Object get _dragScope => widget.dragScopeToken ?? _defaultDragScopeToken;

  Animation<double> _effectiveJiggle() {
    if (widget.jiggleAnimation != null) return widget.jiggleAnimation!;
    final ctrl = _ownedJiggleCtrl ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    return ctrl;
  }

  void _syncJiggleState() {
    if (widget.jiggleAnimation != null) return;
    final reduced = mounted && MediaQuery.disableAnimationsOf(context);
    if (_isEditing && !reduced) {
      final ctrl = _ownedJiggleCtrl ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 260),
      );
      if (!ctrl.isAnimating) ctrl.repeat();
    } else {
      _ownedJiggleCtrl?.stop();
    }
  }

  void _enterEditMode() {
    if (!_canDirectEdit || _isEditing) return;
    unawaited(WowHaptics.heavyImpact());
    setState(() => _selfEditing = true);
    _syncJiggleState();
    widget.onEditingChanged?.call(true);
    scheduleThumbMeasure(snap: true);
  }

  void _exitEditMode() {
    if (!_selfEditing && !widget.editing) return;
    if (_selfEditing) {
      setState(() => _selfEditing = false);
    }
    _syncJiggleState();
    widget.onEditingChanged?.call(false);
    scheduleThumbMeasure(snap: true);
  }

  @override
  List<WowScopeItem> get railItems => widget.items;

  @override
  String? get railSelectedId => widget.selectedId;

  @override
  bool get railAllowStretch => widget.enableStretch;

  @override
  void initState() {
    super.initState();
    syncItemKeys();
    scheduleThumbMeasure(snap: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncJiggleState();
  }

  @override
  void didUpdateWidget(WowEditorialTabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds = oldWidget.items.map((e) => '${e.id}:${e.label}').join('|');
    final newIds = widget.items.map((e) => '${e.id}:${e.label}').join('|');
    syncItemKeys();
    if (oldWidget.editing != widget.editing) {
      _syncJiggleState();
    }
    if (oldWidget.compact != widget.compact ||
        oldWidget.inline != widget.inline) {
      scheduleThumbMeasure(
        snap: true,
        scrollToSelected: oldWidget.selectedId != widget.selectedId,
      );
    } else if (oldIds != newIds || oldWidget.editing != widget.editing) {
      scheduleThumbMeasure(
        snap: oldWidget.selectedId == null || widget.selectedId == null,
        scrollToSelected: oldWidget.selectedId != widget.selectedId,
      );
    } else if (oldWidget.selectedId != widget.selectedId) {
      scheduleThumbMeasure(scrollToSelected: true);
    }
  }

  @override
  void dispose() {
    _ownedJiggleCtrl?.dispose();
    super.dispose();
  }

  void _selectFromScrub(Offset globalPosition) {
    final trackCtx = trackKey.currentContext;
    if (trackCtx == null) return;
    final box = trackCtx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return;
    final local = box.globalToLocal(globalPosition);
    final hitId = itemIdAtTrackX(local.dx);
    if (hitId != null && hitId != _lastScrubbedId) {
      _lastScrubbedId = hitId;
      if (hitId != widget.selectedId) {
        unawaited(WowHaptics.selectionClick());
        widget.onSelected(hitId);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty && widget.onAdd == null) {
      return const SizedBox.shrink();
    }
    final tokens = WowDesignTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final isEditing = _isEditing;
    final showDoneButton =
        isEditing &&
        (_selfEditing || (widget.editing && widget.onEditingChanged != null));
    final selectedSize = widget.compact ? 14.5 : 15.5;
    final unselectedSize = widget.compact ? 13.5 : 14.5;
    final textScale =
        MediaQuery.textScalerOf(context).scale(selectedSize) / selectedSize;
    final itemHeight = widget.compact
        ? math.max(34.0, 20.0 + 14.0 * textScale.clamp(1.0, 2.0))
        : math.max(36.0, 22.0 + 14.0 * textScale.clamp(1.0, 2.0));

    final enableScrub = !isEditing && (widget.inline || !isOverflowing);
    final strip = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: !enableScrub
          ? null
          : (details) {
              _lastScrubbedId = widget.selectedId;
              _selectFromScrub(details.globalPosition);
            },
      onHorizontalDragUpdate: !enableScrub
          ? null
          : (details) {
              _selectFromScrub(details.globalPosition);
            },
      onHorizontalDragEnd: !enableScrub ? null : (_) => _lastScrubbedId = null,
      onHorizontalDragCancel: !enableScrub
          ? null
          : () => _lastScrubbedId = null,
      child: Stack(
        key: trackKey,
        clipBehavior: Clip.none,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (var i = 0; i < widget.items.length; i++) ...[
                if (i > 0) SizedBox(width: widget.compact ? 2 : 4),
                _buildItem(
                  context,
                  widget.items[i],
                  index: i,
                  tokens: tokens,
                  scheme: scheme,
                  selectedSize: selectedSize,
                  unselectedSize: unselectedSize,
                  itemHeight: itemHeight,
                  reduced: reduced,
                  isEditing: isEditing,
                ),
              ],
              if (widget.onAdd != null) ...[
                const SizedBox(width: 2),
                WowRailAddButton(
                  key: widget.addButtonKey,
                  onPressed: widget.onAdd,
                  tooltip: widget.addTooltip,
                  badgeCount: widget.addBadgeCount,
                  inline: true,
                ),
              ],
              if (showDoneButton) ...[
                const SizedBox(width: 6),
                _RailDoneButton(
                  key: widget.doneButtonKey,
                  label: widget.doneLabel ?? '完成',
                  compact: widget.compact,
                  onPressed: _exitEditMode,
                ),
              ],
            ],
          ),
          if (hasMeasuredThumb && !isEditing)
            AnimatedBuilder(
              animation: Listenable.merge([thumbLeft, thumbWidth]),
              builder: (context, _) {
                final rect = resolvedThumbRect(context);
                if (rect.width <= 0) return const SizedBox.shrink();
                final barWidth = (rect.width - 16.0)
                    .clamp(math.min(16.0, rect.width), 28.0)
                    .toDouble();
                final barLeft = rect.left + (rect.width - barWidth) / 2;
                return Positioned(
                  left: barLeft,
                  bottom: 2,
                  width: barWidth,
                  height: 2.5,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(
                        WowDesignTokens.pillRadius,
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );

    final effectivePadding =
        widget.padding ??
        (widget.inline
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: WowDesignTokens.space12));

    if (widget.inline) {
      return Padding(padding: effectivePadding, child: strip);
    }

    return Padding(
      padding: effectivePadding,
      child: Align(
        alignment: Alignment.centerLeft,
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            syncOverflow();
            return false;
          },
          child: SingleChildScrollView(
            controller: scrollController,
            scrollDirection: Axis.horizontal,
            physics: isEditing ? const NeverScrollableScrollPhysics() : null,
            clipBehavior: Clip.none,
            padding: EdgeInsets.only(top: isEditing ? 6 : 0),
            child: strip,
          ),
        ),
      ),
    );
  }

  Widget _buildItem(
    BuildContext context,
    WowScopeItem item, {
    required int index,
    required WowDesignTokens tokens,
    required ColorScheme scheme,
    required double selectedSize,
    required double unselectedSize,
    required double itemHeight,
    required bool reduced,
    required bool isEditing,
  }) {
    final selected = item.id == widget.selectedId;
    final fg = selected ? tokens.text : tokens.muted;
    final textStyle = TextStyle(
      fontSize: selected ? selectedSize : unselectedSize,
      color: fg,
      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
      letterSpacing: -0.15,
      height: 1.15,
    );

    Widget content = Container(
      key: itemKeys[item.id],
      constraints: BoxConstraints(minHeight: itemHeight),
      padding: EdgeInsets.symmetric(horizontal: widget.compact ? 8 : 10),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item.icon != null) ...[
            Icon(item.icon, size: 15, color: fg),
            const SizedBox(width: 4),
          ],
          AnimatedDefaultTextStyle(
            duration: reduced ? Duration.zero : WowDesignTokens.fastMotion,
            style: textStyle,
            child: Text(
              item.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (item.badgeText != null && item.badgeText!.isNotEmpty) ...[
            const SizedBox(width: 4),
            Text(
              item.badgeText!,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: fg.withValues(alpha: 0.68),
              ),
            ),
          ],
        ],
      ),
    );

    final canRemove =
        isEditing &&
        item.removable &&
        widget.onRemoveItem != null &&
        widget.items.length > widget.minVisibleItems;

    if (isEditing) {
      content = WowJiggleDeleteBadge(
        editing: true,
        jiggleAnimation: _effectiveJiggle(),
        phase: index * 0.9,
        deleteKey: canRemove ? ValueKey('rail-delete:${item.id}') : null,
        deleteLabel: item.label,
        onDelete: canRemove
            ? () {
                unawaited(WowHaptics.mediumImpact());
                if (widget.shatterOnRemove) {
                  _playRailShatterOverlay(
                    context,
                    itemKeys[item.id],
                    tokens.danger,
                  );
                }
                widget.onRemoveItem!(item.id);
              }
            : null,
        child: content,
      );
    }

    final handleLongPress = widget.onItemLongPress != null
        ? () => widget.onItemLongPress!(item.id)
        : (_canDirectEdit && !isEditing ? _enterEditMode : null);

    Widget interactive = Semantics(
      selected: selected,
      button: true,
      label: item.semanticLabel ?? item.label,
      child: WowSpringPress(
        key: item.itemKey,
        pressedScale: 0.95,
        onTap: () {
          if (isEditing) return;
          if (!selected) {
            unawaited(WowHaptics.selectionClick());
            widget.onSelected(item.id);
          }
        },
        onLongPress: handleLongPress,
        child: content,
      ),
    );

    if (widget.onReorderItem != null && widget.items.length > 1) {
      final baseInteractive = interactive;
      final payload = _RailDragPayload(_dragScope, item.id);
      final feedback = _buildRailDragFeedback(context, item, tokens, scheme);
      final draggingChild = Opacity(opacity: 0.28, child: baseInteractive);
      interactive = DragTarget<_RailDragPayload>(
        onWillAcceptWithDetails: (details) =>
            details.data.scopeToken == _dragScope &&
            details.data.itemId != item.id,
        onAcceptWithDetails: (details) {
          final oldIndex = widget.items.indexWhere(
            (e) => e.id == details.data.itemId,
          );
          final newIndex = widget.items.indexWhere((e) => e.id == item.id);
          if (oldIndex < 0 || newIndex < 0 || oldIndex == newIndex) return;
          unawaited(WowHaptics.selectionClick());
          widget.onReorderItem!(oldIndex, newIndex);
        },
        builder: (context, candidateData, _) {
          final targeted = candidateData.isNotEmpty;
          Widget child = targeted
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(
                      WowDesignTokens.pillRadius,
                    ),
                    border: Border.all(color: scheme.primary, width: 1.0),
                  ),
                  child: baseInteractive,
                )
              : baseInteractive;
          // Keep LongPressDraggable mounted while its own initial press-and-hold
          // gesture is active so Flutter never disposes the live RenderPointerListener.
          // Once released in edit mode, switch to immediate Draggable for effortless
          // slide-to-reorder.
          if (isEditing && _activeLongPressDragId != item.id) {
            return Draggable<_RailDragPayload>(
              key: ValueKey('rail-imm-drag:${item.id}'),
              data: payload,
              feedback: feedback,
              childWhenDragging: draggingChild,
              child: child,
            );
          }
          return LongPressDraggable<_RailDragPayload>(
            key: ValueKey('rail-drag:${item.id}'),
            data: payload,
            feedback: feedback,
            childWhenDragging: draggingChild,
            onDragStarted: () {
              _activeLongPressDragId = item.id;
              if (isEditing) return;
              if (widget.onItemLongPress != null) {
                widget.onItemLongPress!(item.id);
              } else {
                _enterEditMode();
              }
            },
            onDragEnd: (_) {
              if (_activeLongPressDragId == item.id && mounted) {
                setState(() => _activeLongPressDragId = null);
              }
            },
            onDraggableCanceled: (_, _) {
              if (_activeLongPressDragId == item.id && mounted) {
                setState(() => _activeLongPressDragId = null);
              }
            },
            onDragCompleted: () {
              if (_activeLongPressDragId == item.id && mounted) {
                setState(() => _activeLongPressDragId = null);
              }
            },
            child: child,
          );
        },
      );
    }

    return interactive;
  }
}

/// Canonical L2 Sub-Scope & Inline Quick Filter fluid rail:
/// - Borderless, low-chrome horizontal rail with a soft theme-tinted sliding
///   highlight pill.
/// - Optional `+` button sits inline immediately after the last item so there
///   is no wasted gap across the screen.
class WowSubScopeRail extends StatefulWidget {
  const WowSubScopeRail({
    required this.items,
    required this.selectedId,
    required this.onSelected,
    this.compact = false,
    this.enabled = true,
    this.onAdd,
    this.addTooltip,
    this.addButtonKey,
    this.addBadgeCount = 0,
    this.trailing,
    this.editing = false,
    this.jiggleAnimation,
    this.onItemLongPress,
    this.onRemoveItem,
    this.onEditingChanged,
    this.onReorderItem,
    this.minVisibleItems = 1,
    this.doneLabel,
    this.doneButtonKey,
    this.shatterOnRemove = true,
    this.dragScopeToken,
    this.enableStretch = true,
    this.padding,
    super.key,
  });

  final List<WowScopeItem> items;
  final String? selectedId;
  final ValueChanged<String> onSelected;
  final bool compact;
  final bool enabled;
  final VoidCallback? onAdd;
  final String? addTooltip;
  final Key? addButtonKey;
  final int addBadgeCount;
  final Widget? trailing;
  final bool editing;
  final Animation<double>? jiggleAnimation;
  final ValueChanged<String>? onItemLongPress;
  final ValueChanged<String>? onRemoveItem;
  final ValueChanged<bool>? onEditingChanged;
  final void Function(int oldIndex, int newIndex)? onReorderItem;
  final int minVisibleItems;
  final String? doneLabel;
  final Key? doneButtonKey;
  final bool shatterOnRemove;
  final Object? dragScopeToken;
  final bool enableStretch;
  final EdgeInsetsGeometry? padding;

  @override
  State<WowSubScopeRail> createState() => _WowSubScopeRailState();
}

class _WowSubScopeRailState extends State<WowSubScopeRail>
    with TickerProviderStateMixin, _SlidingRailThumbState<WowSubScopeRail> {
  bool _selfEditing = false;
  String? _activeLongPressDragId;
  AnimationController? _ownedJiggleCtrl;
  final Object _defaultDragScopeToken = Object();

  bool get _isEditing => widget.editing || _selfEditing;
  bool get _canDirectEdit =>
      widget.onReorderItem != null || widget.onRemoveItem != null;
  Object get _dragScope => widget.dragScopeToken ?? _defaultDragScopeToken;

  Animation<double> _effectiveJiggle() {
    if (widget.jiggleAnimation != null) return widget.jiggleAnimation!;
    final ctrl = _ownedJiggleCtrl ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    return ctrl;
  }

  void _syncJiggleState() {
    if (widget.jiggleAnimation != null) return;
    final reduced = mounted && MediaQuery.disableAnimationsOf(context);
    if (_isEditing && !reduced) {
      final ctrl = _ownedJiggleCtrl ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 260),
      );
      if (!ctrl.isAnimating) ctrl.repeat();
    } else {
      _ownedJiggleCtrl?.stop();
    }
  }

  void _enterEditMode() {
    if (!_canDirectEdit || _isEditing) return;
    unawaited(WowHaptics.heavyImpact());
    setState(() => _selfEditing = true);
    _syncJiggleState();
    widget.onEditingChanged?.call(true);
    scheduleThumbMeasure(snap: true);
  }

  void _exitEditMode() {
    if (!_selfEditing && !widget.editing) return;
    if (_selfEditing) {
      setState(() => _selfEditing = false);
    }
    _syncJiggleState();
    widget.onEditingChanged?.call(false);
    scheduleThumbMeasure(snap: true);
  }

  @override
  List<WowScopeItem> get railItems => widget.items;

  @override
  String? get railSelectedId => widget.selectedId;

  @override
  bool get railAllowStretch => widget.enableStretch;

  @override
  void initState() {
    super.initState();
    syncItemKeys();
    scheduleThumbMeasure(snap: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncJiggleState();
  }

  @override
  void didUpdateWidget(WowSubScopeRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds = oldWidget.items.map((e) => '${e.id}:${e.label}').join('|');
    final newIds = widget.items.map((e) => '${e.id}:${e.label}').join('|');
    syncItemKeys();
    if (oldWidget.editing != widget.editing) {
      _syncJiggleState();
    }
    if (oldIds != newIds ||
        oldWidget.compact != widget.compact ||
        oldWidget.editing != widget.editing) {
      scheduleThumbMeasure(
        snap: oldWidget.selectedId == null || widget.selectedId == null,
        scrollToSelected: oldWidget.selectedId != widget.selectedId,
      );
    } else if (oldWidget.selectedId != widget.selectedId) {
      scheduleThumbMeasure(scrollToSelected: true);
    }
  }

  @override
  void dispose() {
    _ownedJiggleCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty &&
        widget.onAdd == null &&
        widget.trailing == null) {
      return const SizedBox.shrink();
    }
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final isEditing = _isEditing;
    final showDoneButton =
        isEditing &&
        (_selfEditing || (widget.editing && widget.onEditingChanged != null));
    final baseFont = widget.compact ? 12.0 : 13.0;
    final textScale =
        MediaQuery.textScalerOf(context).scale(baseFont) / baseFont;
    final itemHeight = widget.compact
        ? math.max(28.0, 16.0 + 12.0 * textScale.clamp(1.0, 2.0))
        : math.max(30.0, 18.0 + 12.0 * textScale.clamp(1.0, 2.0));
    final highlightColor = scheme.primary.withValues(alpha: dark ? 0.18 : 0.10);

    final rail = SingleChildScrollView(
      controller: scrollController,
      scrollDirection: Axis.horizontal,
      physics: isEditing ? const NeverScrollableScrollPhysics() : null,
      clipBehavior: Clip.none,
      padding: EdgeInsets.only(top: isEditing ? 6 : 2, bottom: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (widget.items.isNotEmpty)
            Stack(
              key: trackKey,
              clipBehavior: Clip.none,
              children: [
                if (hasMeasuredThumb && !isEditing)
                  AnimatedBuilder(
                    animation: Listenable.merge([thumbLeft, thumbWidth]),
                    builder: (context, _) {
                      final rect = resolvedThumbRect(context);
                      if (rect.width <= 0) return const SizedBox.shrink();
                      return Positioned(
                        left: rect.left,
                        top: 0,
                        bottom: 0,
                        width: rect.width,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: highlightColor,
                            borderRadius: BorderRadius.circular(
                              WowDesignTokens.pillRadius,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < widget.items.length; i++) ...[
                      if (i > 0) SizedBox(width: widget.compact ? 2 : 3),
                      _buildItem(
                        context,
                        widget.items[i],
                        index: i,
                        tokens: tokens,
                        scheme: scheme,
                        baseFont: baseFont,
                        itemHeight: itemHeight,
                        reduced: reduced,
                        isEditing: isEditing,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          if (widget.onAdd != null) ...[
            const SizedBox(width: 4),
            WowRailAddButton(
              key: widget.addButtonKey,
              onPressed: widget.enabled ? widget.onAdd : null,
              tooltip: widget.addTooltip,
              badgeCount: widget.addBadgeCount,
              compact: widget.compact,
              inline: true,
            ),
          ],
          if (showDoneButton) ...[
            const SizedBox(width: 6),
            _RailDoneButton(
              key: widget.doneButtonKey,
              label: widget.doneLabel ?? '完成',
              compact: widget.compact,
              onPressed: _exitEditMode,
            ),
          ],
        ],
      ),
    );

    final effectivePadding =
        widget.padding ??
        EdgeInsets.fromLTRB(
          WowDesignTokens.space12,
          widget.compact ? 0 : 1,
          widget.trailing != null
              ? WowDesignTokens.space4
              : WowDesignTokens.space12,
          widget.compact ? 2 : 2,
        );

    return Padding(
      padding: effectivePadding,
      child: Row(
        children: [
          Expanded(
            child: Align(alignment: Alignment.centerLeft, child: rail),
          ),
          if (widget.trailing != null) widget.trailing!,
        ],
      ),
    );
  }

  Widget _buildItem(
    BuildContext context,
    WowScopeItem item, {
    required int index,
    required WowDesignTokens tokens,
    required ColorScheme scheme,
    required double baseFont,
    required double itemHeight,
    required bool reduced,
    required bool isEditing,
  }) {
    final selected = item.id == widget.selectedId;
    final fg = selected
        ? scheme.primary
        : tokens.muted.withValues(alpha: widget.enabled ? 1.0 : 0.5);
    final style = TextStyle(
      fontSize: baseFont,
      color: fg,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      letterSpacing: -0.05,
    );

    Widget content = Container(
      key: itemKeys[item.id],
      constraints: BoxConstraints(minHeight: itemHeight),
      padding: EdgeInsets.symmetric(horizontal: widget.compact ? 10 : 11),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item.icon != null) ...[
            Icon(item.icon, size: widget.compact ? 13.5 : 14.5, color: fg),
            const SizedBox(width: 4),
          ],
          AnimatedDefaultTextStyle(
            duration: reduced ? Duration.zero : WowDesignTokens.fastMotion,
            style: style,
            child: Text(
              item.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (item.badgeText != null && item.badgeText!.isNotEmpty) ...[
            const SizedBox(width: 4),
            Text(
              item.badgeText!,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: fg.withValues(alpha: 0.72),
              ),
            ),
          ],
        ],
      ),
    );

    final canRemove =
        isEditing &&
        item.removable &&
        widget.onRemoveItem != null &&
        widget.items.length > widget.minVisibleItems;

    if (isEditing) {
      content = WowJiggleDeleteBadge(
        editing: true,
        jiggleAnimation: _effectiveJiggle(),
        phase: index * 0.8,
        deleteKey: canRemove ? ValueKey('rail-delete:${item.id}') : null,
        deleteLabel: item.label,
        onDelete: canRemove
            ? () {
                unawaited(WowHaptics.mediumImpact());
                if (widget.shatterOnRemove) {
                  _playRailShatterOverlay(
                    context,
                    itemKeys[item.id],
                    tokens.danger,
                  );
                }
                widget.onRemoveItem!(item.id);
              }
            : null,
        child: content,
      );
    }

    final handleLongPress = widget.onItemLongPress != null
        ? () => widget.onItemLongPress!(item.id)
        : (_canDirectEdit && !isEditing ? _enterEditMode : null);

    Widget interactive = Semantics(
      selected: selected,
      enabled: widget.enabled,
      button: true,
      label: item.semanticLabel ?? item.label,
      child: WowSpringPress(
        key: item.itemKey,
        enabled: widget.enabled,
        pressedScale: 0.95,
        onTap: () {
          if (isEditing) return;
          if (!selected && widget.enabled) {
            unawaited(WowHaptics.selectionClick());
            widget.onSelected(item.id);
          }
        },
        onLongPress: handleLongPress,
        child: content,
      ),
    );

    if (widget.onReorderItem != null && widget.items.length > 1) {
      final baseInteractive = interactive;
      final payload = _RailDragPayload(_dragScope, item.id);
      final feedback = _buildRailDragFeedback(context, item, tokens, scheme);
      final draggingChild = Opacity(opacity: 0.28, child: baseInteractive);
      interactive = DragTarget<_RailDragPayload>(
        onWillAcceptWithDetails: (details) =>
            details.data.scopeToken == _dragScope &&
            details.data.itemId != item.id,
        onAcceptWithDetails: (details) {
          final oldIndex = widget.items.indexWhere(
            (e) => e.id == details.data.itemId,
          );
          final newIndex = widget.items.indexWhere((e) => e.id == item.id);
          if (oldIndex < 0 || newIndex < 0 || oldIndex == newIndex) return;
          unawaited(WowHaptics.selectionClick());
          widget.onReorderItem!(oldIndex, newIndex);
        },
        builder: (context, candidateData, _) {
          final targeted = candidateData.isNotEmpty;
          Widget child = targeted
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(
                      WowDesignTokens.pillRadius,
                    ),
                    border: Border.all(color: scheme.primary, width: 1.0),
                  ),
                  child: baseInteractive,
                )
              : baseInteractive;
          // Keep LongPressDraggable mounted while its own initial press-and-hold
          // gesture is active so Flutter never disposes the live RenderPointerListener.
          // Once released in edit mode, switch to immediate Draggable for effortless
          // slide-to-reorder.
          if (isEditing && _activeLongPressDragId != item.id) {
            return Draggable<_RailDragPayload>(
              key: ValueKey('rail-imm-drag:${item.id}'),
              data: payload,
              feedback: feedback,
              childWhenDragging: draggingChild,
              child: child,
            );
          }
          return LongPressDraggable<_RailDragPayload>(
            key: ValueKey('rail-drag:${item.id}'),
            data: payload,
            feedback: feedback,
            childWhenDragging: draggingChild,
            onDragStarted: () {
              _activeLongPressDragId = item.id;
              if (isEditing) return;
              if (widget.onItemLongPress != null) {
                widget.onItemLongPress!(item.id);
              } else {
                _enterEditMode();
              }
            },
            onDragEnd: (_) {
              if (_activeLongPressDragId == item.id && mounted) {
                setState(() => _activeLongPressDragId = null);
              }
            },
            onDraggableCanceled: (_, _) {
              if (_activeLongPressDragId == item.id && mounted) {
                setState(() => _activeLongPressDragId = null);
              }
            },
            onDragCompleted: () {
              if (_activeLongPressDragId == item.id && mounted) {
                setState(() => _activeLongPressDragId = null);
              }
            },
            child: child,
          );
        },
      );
    }

    return interactive;
  }
}

/// Adaptive Zero-Waste Integrated Editorial Ribbon for `SourceBrowser`:
/// - **Single-row mode (~38dp)**: When `primaryItems` (<= 3, short labels) and
///   `secondaryItems` both exist and fit cleanly (`<= 44%` width for primary),
///   places L1 tabs + subtle vertical divider + L2 sub-scope rail + one inline
///   `+` button on ONE crisp row.
/// - **Tight 2-row fallback**: When L1 has 4+ tabs (e.g. Bilibili), labels are
///   wide, text scale > 1.35x, or only one level exists, stacks flush-left L1
///   above collapsible L2 with zero dead space and one unified `+` button.
class WowIntegratedScopeHeader extends StatefulWidget {
  const WowIntegratedScopeHeader({
    required this.primaryItems,
    required this.selectedPrimaryId,
    required this.onPrimarySelected,
    this.secondaryItems = const [],
    this.selectedSecondaryId,
    this.onSecondarySelected,
    this.secondaryEnabled = true,
    this.secondaryCollapsed = false,
    this.onAdd,
    this.addTooltip,
    this.addButtonKey,
    this.addBadgeCount = 0,
    this.primaryKey,
    this.secondaryKey,
    this.onPrimaryReorder,
    this.onPrimaryRemove,
    this.primaryMinVisibleItems = 1,
    this.onSecondaryReorder,
    this.onSecondaryRemove,
    this.secondaryMinVisibleItems = 1,
    this.doneLabel,
    this.doneButtonKey,
    super.key,
  });

  final List<WowScopeItem> primaryItems;
  final String? selectedPrimaryId;
  final ValueChanged<String> onPrimarySelected;
  final List<WowScopeItem> secondaryItems;
  final String? selectedSecondaryId;
  final ValueChanged<String>? onSecondarySelected;
  final bool secondaryEnabled;
  final bool secondaryCollapsed;
  final VoidCallback? onAdd;
  final String? addTooltip;
  final Key? addButtonKey;
  final int addBadgeCount;
  final Key? primaryKey;
  final Key? secondaryKey;
  final void Function(int oldIndex, int newIndex)? onPrimaryReorder;
  final ValueChanged<String>? onPrimaryRemove;
  final int primaryMinVisibleItems;
  final void Function(int oldIndex, int newIndex)? onSecondaryReorder;
  final ValueChanged<String>? onSecondaryRemove;
  final int secondaryMinVisibleItems;
  final String? doneLabel;
  final Key? doneButtonKey;

  @override
  State<WowIntegratedScopeHeader> createState() =>
      _WowIntegratedScopeHeaderState();
}

class _WowIntegratedScopeHeaderState extends State<WowIntegratedScopeHeader>
    with SingleTickerProviderStateMixin {
  bool _editing = false;
  late final AnimationController _jiggleCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  final Object _primaryDragToken = Object();
  final Object _secondaryDragToken = Object();

  bool get _canEdit =>
      widget.onPrimaryReorder != null ||
      widget.onPrimaryRemove != null ||
      widget.onSecondaryReorder != null ||
      widget.onSecondaryRemove != null;

  void _syncJiggle() {
    final reduced = mounted && MediaQuery.disableAnimationsOf(context);
    if (_editing && !reduced) {
      if (!_jiggleCtrl.isAnimating) _jiggleCtrl.repeat();
    } else {
      _jiggleCtrl.stop();
    }
  }

  void _enterEditMode(String _) {
    if (!_canEdit || _editing) return;
    unawaited(WowHaptics.heavyImpact());
    setState(() => _editing = true);
    _syncJiggle();
  }

  void _exitEditMode() {
    if (!_editing) return;
    setState(() => _editing = false);
    _syncJiggle();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncJiggle();
  }

  @override
  void dispose() {
    _jiggleCtrl.dispose();
    super.dispose();
  }

  double _estimatePrimaryWidth(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    var total = 0.0;
    for (var i = 0; i < widget.primaryItems.length; i++) {
      final item = widget.primaryItems[i];
      if (i > 0) total += 2;
      final tp = TextPainter(
        text: TextSpan(
          text: item.label,
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
        ),
        maxLines: 1,
        textScaler: scaler,
        textDirection: Directionality.of(context),
      )..layout();
      total += tp.width + 16; // compact horizontal padding (8 * 2)
      if (item.icon != null) total += 19;
    }
    return total;
  }

  @override
  Widget build(BuildContext context) {
    final hasPrimary = widget.primaryItems.isNotEmpty;
    final hasSecondary =
        widget.secondaryItems.isNotEmpty && widget.onSecondarySelected != null;
    if (!hasPrimary && !hasSecondary && widget.onAdd == null) {
      return const SizedBox.shrink();
    }
    final tokens = WowDesignTokens.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final effectiveSecondaryCollapsed = !_editing && widget.secondaryCollapsed;
    final doneButton = _editing
        ? Padding(
            padding: const EdgeInsets.only(right: WowDesignTokens.space8),
            child: _RailDoneButton(
              key: widget.doneButtonKey,
              label: widget.doneLabel ?? '完成',
              compact: true,
              onPressed: _exitEditMode,
            ),
          )
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final canIntegrate =
            !_editing &&
            hasPrimary &&
            hasSecondary &&
            widget.primaryItems.length <= 3 &&
            textScale <= 1.35 &&
            _estimatePrimaryWidth(context) <= maxW * 0.44;

        if (canIntegrate) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(
              WowDesignTokens.space8,
              0,
              WowDesignTokens.space8,
              WowDesignTokens.space2,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                WowEditorialTabStrip(
                  key: widget.primaryKey,
                  compact: true,
                  inline: true,
                  items: widget.primaryItems,
                  selectedId: widget.selectedPrimaryId,
                  onSelected: widget.onPrimarySelected,
                  onItemLongPress: _canEdit ? _enterEditMode : null,
                  onReorderItem: widget.onPrimaryReorder,
                  onRemoveItem: widget.onPrimaryRemove,
                  minVisibleItems: widget.primaryMinVisibleItems,
                  dragScopeToken: _primaryDragToken,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Container(
                    width: 1,
                    height: 14,
                    color: tokens.border.withValues(alpha: 0.75),
                  ),
                ),
                Expanded(
                  child: WowSubScopeRail(
                    key: widget.secondaryKey,
                    compact: true,
                    padding: EdgeInsets.zero,
                    items: widget.secondaryItems,
                    selectedId: widget.selectedSecondaryId,
                    enabled: widget.secondaryEnabled,
                    onSelected: widget.onSecondarySelected!,
                    onAdd: widget.onAdd,
                    addTooltip: widget.addTooltip,
                    addButtonKey: widget.addButtonKey,
                    addBadgeCount: widget.addBadgeCount,
                    onItemLongPress: _canEdit ? _enterEditMode : null,
                    onReorderItem: widget.onSecondaryReorder,
                    onRemoveItem: widget.onSecondaryRemove,
                    minVisibleItems: widget.secondaryMinVisibleItems,
                    dragScopeToken: _secondaryDragToken,
                  ),
                ),
              ],
            ),
          );
        }

        // Tight flush-left 2-row fallback (or single-level row).
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasPrimary || !hasSecondary)
              Row(
                children: [
                  Expanded(
                    child: WowEditorialTabStrip(
                      key: widget.primaryKey,
                      compact:
                          widget.primaryItems.length <= 3 && textScale <= 1.35,
                      items: widget.primaryItems,
                      selectedId: widget.selectedPrimaryId,
                      onSelected: widget.onPrimarySelected,
                      onAdd: hasSecondary ? null : widget.onAdd,
                      addTooltip: hasSecondary ? null : widget.addTooltip,
                      addButtonKey: hasSecondary ? null : widget.addButtonKey,
                      addBadgeCount: hasSecondary ? 0 : widget.addBadgeCount,
                      editing: _editing,
                      jiggleAnimation: _jiggleCtrl,
                      onItemLongPress: _canEdit ? _enterEditMode : null,
                      onReorderItem: widget.onPrimaryReorder,
                      onRemoveItem: widget.onPrimaryRemove,
                      minVisibleItems: widget.primaryMinVisibleItems,
                      dragScopeToken: _primaryDragToken,
                    ),
                  ),
                  if (!hasSecondary && doneButton != null) doneButton,
                ],
              ),
            if (hasSecondary)
              ClipRect(
                child: AnimatedAlign(
                  alignment: Alignment.topCenter,
                  heightFactor: effectiveSecondaryCollapsed ? 0.0 : 1.0,
                  duration: reduced
                      ? Duration.zero
                      : WowDesignTokens.standardMotion,
                  curve: WowDesignTokens.emphasizedDecelerate,
                  child: AnimatedOpacity(
                    opacity: effectiveSecondaryCollapsed ? 0.0 : 1.0,
                    duration: reduced
                        ? Duration.zero
                        : WowDesignTokens.fastMotion,
                    child: WowSubScopeRail(
                      key: widget.secondaryKey,
                      items: widget.secondaryItems,
                      selectedId: widget.selectedSecondaryId,
                      enabled: widget.secondaryEnabled,
                      onSelected: widget.onSecondarySelected!,
                      onAdd: widget.onAdd,
                      addTooltip: widget.addTooltip,
                      addButtonKey: widget.addButtonKey,
                      addBadgeCount: widget.addBadgeCount,
                      trailing: doneButton,
                      editing: _editing,
                      jiggleAnimation: _jiggleCtrl,
                      onItemLongPress: _canEdit ? _enterEditMode : null,
                      onReorderItem: widget.onSecondaryReorder,
                      onRemoveItem: widget.onSecondaryRemove,
                      minVisibleItems: widget.secondaryMinVisibleItems,
                      dragScopeToken: _secondaryDragToken,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Canonical styled Flutter [TabBar] for Work, Manga, and Creator detail pages.
/// Eliminates the default M3 bottom grey divider and uses a crisp short pill
/// underline aligned tightly with the text label.
TabBar buildWowDetailTabBar(
  BuildContext context, {
  required List<Widget> tabs,
  TabController? controller,
  TabAlignment tabAlignment = TabAlignment.start,
  EdgeInsetsGeometry? padding,
}) {
  final tokens = WowDesignTokens.of(context);
  final scheme = Theme.of(context).colorScheme;
  return TabBar(
    controller: controller,
    isScrollable: true,
    tabAlignment: tabAlignment,
    padding:
        padding ??
        (tabAlignment == TabAlignment.start
            ? const EdgeInsets.symmetric(horizontal: 6)
            : null),
    dividerHeight: 0,
    dividerColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    indicatorSize: TabBarIndicatorSize.label,
    indicatorPadding: const EdgeInsets.only(bottom: 4),
    indicator: UnderlineTabIndicator(
      borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
      borderSide: BorderSide(width: 2.5, color: scheme.primary),
      insets: const EdgeInsets.symmetric(horizontal: 6),
    ),
    labelPadding: const EdgeInsets.symmetric(horizontal: 14),
    labelColor: tokens.text,
    unselectedLabelColor: tokens.muted,
    labelStyle: const TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.1,
    ),
    unselectedLabelStyle: const TextStyle(
      fontSize: 14.5,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.1,
    ),
    tabs: tabs,
  );
}

/// Legacy segmented pill bar kept for compact standalone toggle groups.
class WowSegmentedPillBar extends StatefulWidget {
  const WowSegmentedPillBar({
    required this.items,
    required this.selectedId,
    required this.onSelected,
    this.onAdd,
    this.addTooltip,
    this.addButtonKey,
    this.addBadgeCount = 0,
    this.editing = false,
    this.jiggleAnimation,
    this.onItemLongPress,
    this.onRemoveItem,
    this.enableStretch = true,
    super.key,
  });

  final List<WowScopeItem> items;
  final String? selectedId;
  final ValueChanged<String> onSelected;
  final VoidCallback? onAdd;
  final String? addTooltip;
  final Key? addButtonKey;
  final int addBadgeCount;
  final bool editing;
  final Animation<double>? jiggleAnimation;
  final ValueChanged<String>? onItemLongPress;
  final ValueChanged<String>? onRemoveItem;
  final bool enableStretch;

  @override
  State<WowSegmentedPillBar> createState() => _WowSegmentedPillBarState();
}

class _WowSegmentedPillBarState extends State<WowSegmentedPillBar>
    with TickerProviderStateMixin, _SlidingRailThumbState<WowSegmentedPillBar> {
  String? _lastScrubbedId;

  @override
  List<WowScopeItem> get railItems => widget.items;

  @override
  String? get railSelectedId => widget.selectedId;

  @override
  bool get railAllowStretch => widget.enableStretch;

  @override
  void initState() {
    super.initState();
    syncItemKeys();
    scheduleThumbMeasure(snap: true);
  }

  @override
  void didUpdateWidget(WowSegmentedPillBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds = oldWidget.items.map((e) => '${e.id}:${e.label}').join('|');
    final newIds = widget.items.map((e) => '${e.id}:${e.label}').join('|');
    syncItemKeys();
    if (oldIds != newIds || oldWidget.editing != widget.editing) {
      scheduleThumbMeasure(
        snap: oldWidget.selectedId == null || widget.selectedId == null,
        scrollToSelected: oldWidget.selectedId != widget.selectedId,
      );
    } else if (oldWidget.selectedId != widget.selectedId) {
      scheduleThumbMeasure(scrollToSelected: true);
    }
  }

  void _selectFromScrub(Offset globalPosition) {
    final trackCtx = trackKey.currentContext;
    if (trackCtx == null) return;
    final box = trackCtx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return;
    final local = box.globalToLocal(globalPosition);
    final hitId = itemIdAtTrackX(local.dx);
    if (hitId != null && hitId != _lastScrubbedId) {
      _lastScrubbedId = hitId;
      if (hitId != widget.selectedId) {
        unawaited(WowHaptics.selectionClick());
        widget.onSelected(hitId);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty && widget.onAdd == null) {
      return const SizedBox.shrink();
    }
    final tokens = WowDesignTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final pillHeight = math.max(36.0, 24.0 + 12.0 * textScale.clamp(1.0, 2.0));

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WowDesignTokens.space12,
        WowDesignTokens.space4,
        WowDesignTokens.space12,
        WowDesignTokens.space4,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            syncOverflow();
            return false;
          },
          child: SingleChildScrollView(
            controller: scrollController,
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.items.isNotEmpty)
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragStart: (widget.editing || isOverflowing)
                        ? null
                        : (details) {
                            _lastScrubbedId = widget.selectedId;
                            _selectFromScrub(details.globalPosition);
                          },
                    onHorizontalDragUpdate: (widget.editing || isOverflowing)
                        ? null
                        : (details) {
                            _selectFromScrub(details.globalPosition);
                          },
                    onHorizontalDragEnd: (widget.editing || isOverflowing)
                        ? null
                        : (_) => _lastScrubbedId = null,
                    onHorizontalDragCancel: (widget.editing || isOverflowing)
                        ? null
                        : () => _lastScrubbedId = null,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: tokens.subtle,
                        borderRadius: BorderRadius.circular(
                          WowDesignTokens.pillRadius,
                        ),
                        border: Border.all(
                          color: tokens.border.withValues(alpha: 0.65),
                          width: 0.5,
                        ),
                      ),
                      child: Stack(
                        key: trackKey,
                        children: [
                          if (hasMeasuredThumb)
                            AnimatedBuilder(
                              animation: Listenable.merge([
                                thumbLeft,
                                thumbWidth,
                              ]),
                              builder: (context, _) {
                                final rect = resolvedThumbRect(context);
                                if (rect.width <= 0) {
                                  return const SizedBox.shrink();
                                }
                                return Positioned(
                                  left: rect.left,
                                  top: 0,
                                  bottom: 0,
                                  width: rect.width,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: tokens.raised,
                                      borderRadius: BorderRadius.circular(
                                        WowDesignTokens.pillRadius,
                                      ),
                                      border: dark
                                          ? Border.all(
                                              color: tokens.glassBorder,
                                              width: 0.5,
                                            )
                                          : null,
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: dark ? 0.26 : 0.08,
                                          ),
                                          blurRadius: dark ? 8 : 6,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 0; i < widget.items.length; i++)
                                _buildPillItem(
                                  context,
                                  widget.items[i],
                                  index: i,
                                  tokens: tokens,
                                  pillHeight: pillHeight,
                                  reduced: reduced,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                if (widget.onAdd != null) ...[
                  const SizedBox(width: 4),
                  WowRailAddButton(
                    key: widget.addButtonKey,
                    onPressed: widget.onAdd,
                    tooltip: widget.addTooltip,
                    badgeCount: widget.addBadgeCount,
                    inline: true,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPillItem(
    BuildContext context,
    WowScopeItem item, {
    required int index,
    required WowDesignTokens tokens,
    required double pillHeight,
    required bool reduced,
  }) {
    final selected = item.id == widget.selectedId;
    final fg = selected ? tokens.text : tokens.muted;
    final textStyle =
        (Theme.of(context).textTheme.labelLarge ??
                const TextStyle(fontSize: 14))
            .copyWith(
              color: fg,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              letterSpacing: -0.1,
            );

    Widget content = Container(
      key: itemKeys[item.id],
      constraints: BoxConstraints(minHeight: pillHeight, minWidth: 52),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item.icon != null) ...[
            Icon(item.icon, size: 15, color: fg),
            const SizedBox(width: 4),
          ],
          AnimatedDefaultTextStyle(
            duration: reduced ? Duration.zero : WowDesignTokens.fastMotion,
            style: textStyle,
            child: Text(
              item.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (item.badgeText != null && item.badgeText!.isNotEmpty) ...[
            const SizedBox(width: 4),
            Text(
              item.badgeText!,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: fg.withValues(alpha: 0.7),
              ),
            ),
          ],
        ],
      ),
    );

    if (widget.editing &&
        item.removable &&
        widget.jiggleAnimation != null &&
        widget.onRemoveItem != null) {
      content = WowJiggleDeleteBadge(
        editing: true,
        jiggleAnimation: widget.jiggleAnimation!,
        phase: index * 0.9,
        onDelete: () => widget.onRemoveItem!(item.id),
        child: content,
      );
    }

    return Semantics(
      selected: selected,
      button: true,
      label: item.semanticLabel ?? item.label,
      child: WowSpringPress(
        key: item.itemKey,
        pressedScale: 0.96,
        onTap: () {
          if (!selected) {
            unawaited(WowHaptics.selectionClick());
            widget.onSelected(item.id);
          }
        },
        onLongPress: widget.onItemLongPress == null
            ? null
            : () => widget.onItemLongPress!(item.id),
        child: content,
      ),
    );
  }
}
