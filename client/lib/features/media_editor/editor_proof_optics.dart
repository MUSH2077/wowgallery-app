import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_interactive_button.dart';

/// Monochrome gallery-native optics shared across the Proof/Flow/Unified
/// image editor surfaces so the photograph remains the sole color accent.
class EditorOptics {
  EditorOptics(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark,
      tokens = WowDesignTokens.of(context);

  final bool dark;
  final WowDesignTokens tokens;

  Color get bed => dark ? const Color(0xFF0E0E10) : const Color(0xFFF7F7F9);
  Color get canvas => tokens.canvas;
  Color get ink => dark ? const Color(0xFFF4F4F6) : const Color(0xFF141418);
  Color get muted => dark ? const Color(0xFF9A9AA4) : const Color(0xFF63636E);
  Color get panel =>
      dark ? const Color(0xFF1E1E22) : const Color(0xFFEAEAEF);
  Color get activeSurface =>
      dark ? const Color(0xFF2C2C32) : const Color(0xFFFFFFFF);
  Color get edge =>
      dark ? Colors.white.withValues(alpha: 0.11) : Colors.black.withValues(alpha: 0.10);
  Color get capsuleFill => ink.withValues(alpha: 0.06);
}

Duration editorMotion(BuildContext context, int ms) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: ms);

class EditorShelfItem {
  const EditorShelfItem({
    required this.label,
    required this.icon,
    required this.onTap,
    this.semanticLabel,
    this.selected = false,
    this.modified = false,
    this.preview,
  });

  final String label;
  final String? semanticLabel;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;
  final bool modified;
  final Widget? preview;
}

/// Unified monochrome icon-above-label tool dock with subtle press lift,
/// active pill background, and modified-parameter indicator dots.
class EditorUnifiedShelf extends StatelessWidget {
  const EditorUnifiedShelf(
    this.items, {
    this.enabled = true,
    this.isMain = false,
    this.showTopBorder = true,
    super.key,
  });

  final List<EditorShelfItem> items;
  final bool enabled;
  final bool isMain;
  final bool showTopBorder;

  @override
  Widget build(BuildContext context) {
    final c = EditorOptics(context);
    final duration = editorMotion(context, 180);
    final scaler = MediaQuery.textScalerOf(context);
    final minItemWidth = math.max(58.0, scaler.scale(12) * 4.5);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.bed,
        border: showTopBorder
            ? Border(top: BorderSide(color: c.edge, width: 0.6))
            : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fitCount = items.isEmpty ? 1 : items.length;
              final naturalWidth = fitCount * (minItemWidth + 4) + 16;
              final expand = naturalWidth <= constraints.maxWidth;
              final row = Row(
                mainAxisAlignment: expand
                    ? MainAxisAlignment.spaceEvenly
                    : MainAxisAlignment.start,
                mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  for (var i = 0; i < items.length; i++) ...[
                    if (!expand && i > 0) const SizedBox(width: 4),
                    _ShelfButton(
                      item: items[i],
                      optics: c,
                      enabled: enabled,
                      isMain: isMain,
                      duration: duration,
                      minWidth: expand
                          ? (constraints.maxWidth - 16) / fitCount
                          : minItemWidth,
                    ),
                  ],
                ],
              );
              if (expand) {
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: row,
                );
              }
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 6,
                ),
                child: row,
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ShelfButton extends StatelessWidget {
  const _ShelfButton({
    required this.item,
    required this.optics,
    required this.enabled,
    required this.isMain,
    required this.duration,
    required this.minWidth,
  });

  final EditorShelfItem item;
  final EditorOptics optics;
  final bool enabled;
  final bool isMain;
  final Duration duration;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final c = optics;
    final active = isMain || item.selected;
    final fg = active ? c.ink : c.muted;
    final showDot = item.modified || (isMain && item.selected);

    return Semantics(
      button: true,
      enabled: enabled,
      selected: item.selected,
      label: item.semanticLabel ?? item.label,
      excludeSemantics: true,
      onTap: enabled ? item.onTap : null,
      child: WowPressScale(
        enabled: enabled,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: enabled
              ? () {
                  unawaited(HapticFeedback.selectionClick());
                  item.onTap();
                }
              : null,
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            constraints: BoxConstraints(minWidth: minWidth, minHeight: 54),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: !isMain && item.selected
                  ? c.capsuleFill
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              border: !isMain && item.selected
                  ? Border.all(color: c.edge, width: 0.7)
                  : null,
            ),
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedScale(
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      scale: active ? 1.0 : 0.92,
                      child: item.preview == null
                          ? Icon(item.icon, size: 22, color: fg)
                          : Container(
                              width: 34,
                              height: 26,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(
                                  color: item.selected ? c.ink : c.edge,
                                  width: item.selected ? 1.6 : 1.0,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(5.5),
                                child: FittedBox(
                                  fit: BoxFit.cover,
                                  child: item.preview,
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.2,
                        fontWeight: item.selected || isMain
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ],
                ),
                Positioned(
                  right: 1,
                  top: 0,
                  child: AnimatedScale(
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    scale: showDot ? 1.0 : 0.0,
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: c.ink,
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

/// Precision monochrome tick-ruler control with tabular readout, origin dot,
/// smooth animated pointer on selection/reset, and dedicated 48x48 reset.
class EditorPrecisionRuler extends StatefulWidget {
  const EditorPrecisionRuler({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    this.origin = 0,
    this.divisions,
    this.sliderKey,
    this.semanticFormat,
    this.onChangeStart,
    this.onChanged,
    this.onChangeEnd,
    this.onReset,
    super.key,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final double origin;
  final int? divisions;
  final Key? sliderKey;
  final String Function(double)? semanticFormat;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final VoidCallback? onReset;

  @override
  State<EditorPrecisionRuler> createState() => _EditorPrecisionRulerState();
}

class _EditorPrecisionRulerState extends State<EditorPrecisionRuler>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController.unbounded(
    vsync: this,
    value: _normalized,
  );
  bool _dragging = false;

  double get _normalized {
    final span = widget.max - widget.min;
    if (span <= 0) return 0;
    return ((widget.value - widget.min) / span).clamp(0.0, 1.0);
  }

  double get _originNormalized {
    final span = widget.max - widget.min;
    if (span <= 0) return 0;
    return ((widget.origin - widget.min) / span).clamp(0.0, 1.0);
  }

  @override
  void didUpdateWidget(covariant EditorPrecisionRuler oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _normalized;
    if (_dragging || MediaQuery.disableAnimationsOf(context)) {
      _motion.value = next;
    } else if (widget.label != oldWidget.label ||
        widget.value != oldWidget.value ||
        widget.min != oldWidget.min ||
        widget.max != oldWidget.max) {
      _motion.animateTo(
        next,
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EditorOptics(context);
    final enabled = widget.onChanged != null;
    final scaler = MediaQuery.textScalerOf(context);
    final large = scaler.scale(12) > 17;
    final ink = enabled ? c.ink : c.muted;
    final readoutWidth = math.max(68.0, scaler.scale(15) * 3.7);

    return Material(
      color: c.bed,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Row(
          children: [
            SizedBox(
              width: readoutWidth,
              child: AnimatedSwitcher(
                duration: editorMotion(context, 140),
                child: Column(
                  key: ValueKey((widget.label, enabled)),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!large)
                      Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.muted,
                          height: 1.15,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    if (!large) const SizedBox(height: 2),
                    Text(
                      widget.valueText,
                      maxLines: 1,
                      style: TextStyle(
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: ink,
                        height: 1.1,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: SizedBox(
                height: 48,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fill(
                      left: 12,
                      right: 12,
                      child: AnimatedBuilder(
                        animation: _motion,
                        builder: (_, _) => CustomPaint(
                          painter: _TickRulerPainter(
                            optics: c,
                            value: _motion.value,
                            origin: _originNormalized,
                            enabled: enabled,
                            dragging: _dragging,
                          ),
                        ),
                      ),
                    ),
                    Semantics(
                      label: widget.label,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 0,
                          thumbShape: SliderComponentShape.noThumb,
                          overlayShape: SliderComponentShape.noOverlay,
                          tickMarkShape: SliderTickMarkShape.noTickMark,
                        ),
                        child: Slider(
                          key: widget.sliderKey,
                          min: widget.min,
                          max: widget.max,
                          value: widget.value.clamp(widget.min, widget.max),
                          divisions: widget.divisions,
                          semanticFormatterCallback:
                              widget.semanticFormat ?? (_) => widget.valueText,
                          onChangeStart: enabled
                              ? (v) {
                                  setState(() => _dragging = true);
                                  _motion.value = _normalized;
                                  widget.onChangeStart?.call(v);
                                }
                              : null,
                          onChanged: enabled
                              ? (v) {
                                  widget.onChanged?.call(v);
                                }
                              : null,
                          onChangeEnd: enabled
                              ? (v) {
                                  setState(() => _dragging = false);
                                  unawaited(HapticFeedback.selectionClick());
                                  widget.onChangeEnd?.call(v);
                                }
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(
              width: 48,
              height: 48,
              child: WowPressScale(
                enabled: widget.onReset != null,
                child: IconButton(
                  tooltip: ht('hImageEditorResetParam', [widget.label]),
                  onPressed: widget.onReset == null
                      ? null
                      : () {
                          unawaited(HapticFeedback.selectionClick());
                          widget.onReset!();
                        },
                  icon: AnimatedRotation(
                    turns: widget.onReset == null ? 0 : -0.125,
                    curve: Curves.easeOutCubic,
                    duration: editorMotion(context, 200),
                    child: Icon(
                      Icons.restart_alt_rounded,
                      size: 21,
                      color: widget.onReset == null
                          ? c.muted.withValues(alpha: 0.4)
                          : c.ink,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TickRulerPainter extends CustomPainter {
  const _TickRulerPainter({
    required this.optics,
    required this.value,
    required this.origin,
    required this.enabled,
    required this.dragging,
  });

  final EditorOptics optics;
  final double value;
  final double origin;
  final bool enabled;
  final bool dragging;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final w = size.width;
    if (w <= 0) return;
    final x = w * value;
    final zero = w * origin;
    final paint = Paint()..strokeCap = StrokeCap.round;
    final count = math.max(2, (w / 25).round()) * 5;
    for (var i = 0; i <= count; i++) {
      final dx = w * i / count;
      final lit =
          enabled && dx >= math.min(x, zero) && dx <= math.max(x, zero);
      final h = i % 5 == 0 ? 7.0 : 3.5;
      paint
        ..strokeWidth = 1.3
        ..color = lit
            ? optics.ink
            : optics.muted.withValues(alpha: enabled ? 0.48 : 0.22);
      canvas.drawLine(Offset(dx, y - h), Offset(dx, y + h), paint);
    }
    if (!enabled) return;
    canvas.drawCircle(
      Offset(zero, y + 13),
      1.6,
      paint..color = optics.muted,
    );
    final thumb = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(x, y),
        width: dragging ? 6.0 : 5.0,
        height: dragging ? 30.0 : 24.0,
      ),
      const Radius.circular(4),
    );
    canvas.drawRRect(thumb.inflate(1.8), paint..color = optics.bed);
    canvas.drawRRect(thumb, paint..color = optics.ink);
  }

  @override
  bool shouldRepaint(covariant _TickRulerPainter old) =>
      old.optics.dark != optics.dark ||
      old.value != value ||
      old.origin != origin ||
      old.enabled != enabled ||
      old.dragging != dragging;
}

/// Circular capsule icon button used in Flow/Proof headers.
Widget editorHeaderCircleButton({
  required BuildContext context,
  required String tooltip,
  required IconData icon,
  required VoidCallback? onPressed,
  bool selected = false,
  Key? key,
}) {
  final c = EditorOptics(context);
  return WowPressScale(
    enabled: onPressed != null,
    child: IconButton(
      key: key,
      tooltip: tooltip,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      padding: EdgeInsets.zero,
      onPressed: onPressed == null
          ? null
          : () {
              unawaited(HapticFeedback.selectionClick());
              onPressed();
            },
      icon: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected ? c.ink : c.capsuleFill,
          border: Border.all(
            color: selected ? c.ink : c.edge,
            width: 0.7,
          ),
        ),
        child: Icon(
          icon,
          size: 19,
          color: onPressed == null
              ? c.muted.withValues(alpha: 0.4)
              : selected
              ? c.bed
              : c.ink,
        ),
      ),
    ),
  );
}

/// High-contrast Save / Apply capsule button in Flow/Proof headers.
Widget editorHeaderPrimaryCapsule({
  required BuildContext context,
  required String label,
  required String tooltip,
  required VoidCallback? onPressed,
  IconData? icon,
  Key? key,
}) {
  final c = EditorOptics(context);
  final enabled = onPressed != null;
  final compact = MediaQuery.textScalerOf(context).scale(14) > 19;
  return Padding(
    padding: const EdgeInsets.only(right: 6),
    child: Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      excludeSemantics: true,
      onTap: onPressed,
      child: Tooltip(
        message: tooltip,
        child: WowPressScale(
          enabled: enabled,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(24),
            onTap: onPressed == null
                ? null
                : () {
                    unawaited(HapticFeedback.lightImpact());
                    onPressed();
                  },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 64, minHeight: 48),
              child: Center(
                child: AnimatedContainer(
                  duration: editorMotion(context, 160),
                  height: compact ? 40 : 36,
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: enabled ? c.ink : c.panel,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null && !compact) ...[
                        Icon(
                          icon,
                          size: 16,
                          color: enabled ? c.bed : c.muted,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          color: enabled ? c.bed : c.muted,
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
    ),
  );
}

/// Consistent 56dp Flow/Proof top bar for sub-editors (crop, tune, filter,
/// paint, text) keeping Back, Tool Title, Undo/Redo, and Apply aligned.
PreferredSizeWidget editorFlowSubAppBar(
  BuildContext context, {
  required String title,
  required IconData icon,
  required VoidCallback? onClose,
  required VoidCallback? onDone,
  VoidCallback? onUndo,
  VoidCallback? onRedo,
  bool showHistory = false,
}) {
  final c = EditorOptics(context);
  final large = MediaQuery.textScalerOf(context).scale(15) > 21;
  return AppBar(
    backgroundColor: c.bed,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    toolbarHeight: kToolbarHeight,
    shape: Border(bottom: BorderSide(color: c.edge, width: 0.6)),
    leadingWidth: 56,
    leading: editorHeaderCircleButton(
      context: context,
      tooltip: ht('hImageEditorRootCancel'),
      icon: Icons.arrow_back_rounded,
      onPressed: onClose,
    ),
    titleSpacing: 4,
    title: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!large) ...[
          Icon(icon, size: 19, color: c.muted),
          const SizedBox(width: 7),
        ],
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.ink,
              fontSize: 16,
              height: 1.15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
    actions: [
      if (showHistory) ...[
        IconButton(
          tooltip: ht('hImageEditorRootUndo'),
          onPressed: onUndo == null
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  onUndo();
                },
          icon: Icon(
            Icons.undo_rounded,
            size: 21,
            color: onUndo == null ? c.muted.withValues(alpha: 0.35) : c.ink,
          ),
        ),
        IconButton(
          tooltip: ht('hImageEditorRootRedo'),
          onPressed: onRedo == null
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  onRedo();
                },
          icon: Icon(
            Icons.redo_rounded,
            size: 21,
            color: onRedo == null ? c.muted.withValues(alpha: 0.35) : c.ink,
          ),
        ),
      ],
      editorHeaderPrimaryCapsule(
        context: context,
        label: ht('hImageEditorApply'),
        tooltip: ht('hImageEditorApply'),
        onPressed: onDone,
      ),
    ],
  );
}
