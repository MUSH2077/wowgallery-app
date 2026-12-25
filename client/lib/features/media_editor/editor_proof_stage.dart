import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/host_strings.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import 'editor_image_policy.dart';
import 'editor_proof_optics.dart';

/// Full-stage Proof review surface (成片版) with interactive split-screen
/// comparison curtain, 2x double-tap / pinch zoom preview, live hold-to-view
/// original, format switch (PNG/JPEG), save, share, and export details.
class EditorProofStage extends StatefulWidget {
  const EditorProofStage({
    required this.originalBytes,
    required this.originalWidth,
    required this.originalHeight,
    required this.output,
    required this.format,
    required this.initialCompare,
    required this.busy,
    required this.onBack,
    required this.onSelectFormat,
    required this.onSave,
    required this.onShare,
    this.errorText,
    super.key,
  });

  final Uint8List originalBytes;
  final int originalWidth;
  final int originalHeight;
  final EditorPreparedImage output;
  final EditorOutputFormat format;
  final bool initialCompare;
  final bool busy;
  final VoidCallback onBack;
  final ValueChanged<EditorOutputFormat> onSelectFormat;
  final VoidCallback onSave;
  final VoidCallback onShare;
  final String? errorText;

  @override
  State<EditorProofStage> createState() => _EditorProofStageState();
}

class _EditorProofStageState extends State<EditorProofStage>
    with TickerProviderStateMixin {
  final _transform = TransformationController();
  late final AnimationController _split = AnimationController(
    vsync: this,
    value: widget.initialCompare ? 1.0 : 0.0,
  );
  late final AnimationController _position = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 0.5,
  );
  late final AnimationController _zoom = AnimationController(vsync: this)
    ..addListener(_stepZoom);

  Matrix4Tween? _matrix;
  late bool _compare = widget.initialCompare;
  bool _held = false;
  bool _draggingDivider = false;

  @override
  void didUpdateWidget(covariant EditorProofStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCompare != oldWidget.initialCompare) {
      _setMode(widget.initialCompare);
    }
  }

  @override
  void dispose() {
    _split.dispose();
    _position.dispose();
    _zoom.dispose();
    _transform.dispose();
    super.dispose();
  }

  bool get _zoomed => _transform.value.getMaxScaleOnAxis() > 1.01;

  void _stepZoom() {
    final m = _matrix;
    if (m != null) {
      _transform.value = m.transform(
        Curves.easeOutCubic.transform(_zoom.value),
      );
    }
  }

  void _animateTo(Matrix4 target) {
    _matrix = Matrix4Tween(begin: _transform.value.clone(), end: target);
    _zoom.duration = editorMotion(context, 220);
    _zoom.forward(from: 0);
  }

  void _fit() {
    if (!_transform.value.isIdentity() || _zoom.isAnimating) {
      _animateTo(Matrix4.identity());
    }
  }

  void _toggleZoom(Size area) {
    if (_zoomed) {
      _fit();
      return;
    }
    _animateTo(
      Matrix4.identity()
        ..translateByDouble(-area.width / 2, -area.height / 2, 0, 1)
        ..scaleByDouble(2, 2, 1, 1),
    );
  }

  void _setMode(bool compare) {
    if (_compare == compare) return;
    _fit();
    _split.duration = editorMotion(context, 260);
    setState(() {
      _held = false;
      _compare = compare;
      _draggingDivider = false;
    });
    if (compare) {
      _split.forward();
    } else {
      _split.reverse();
    }
  }

  void _centerDivider() {
    _position.animateTo(
      0.5,
      duration: editorMotion(context, 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _setHeld(bool value) {
    if (_held != value) {
      if (value) unawaited(HapticFeedback.selectionClick());
      setState(() => _held = value);
    }
  }

  String _formatBytes(int length) => length >= 1048576
      ? '${(length / 1048576).toStringAsFixed(1)} MB'
      : '${math.max(1, (length / 1024).round())} KB';

  void _showExportInfoSheet() {
    final c = EditorOptics(context);
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.bed,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: c.edge,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Text(
                ht('hImageEditorExportDetails'),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: c.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                ht(
                  widget.format == EditorOutputFormat.png
                      ? 'hImageEditorPngOutputNote'
                      : 'hImageEditorJpegOutputNote',
                ),
                style: theme.textTheme.bodyMedium?.copyWith(color: c.ink),
              ),
              const SizedBox(height: 10),
              Text(
                ht('hImageEditorPrivacy'),
                style: theme.textTheme.bodySmall?.copyWith(color: c.muted),
              ),
              const SizedBox(height: 8),
              Text(
                ht('hImageEditorSharingInfo'),
                style: theme.textTheme.bodySmall?.copyWith(color: c.muted),
              ),
              const SizedBox(height: 8),
              Text(
                ht('hImageEditorPreviewFit'),
                style: theme.textTheme.bodySmall?.copyWith(color: c.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = EditorOptics(context);
    return Scaffold(
      backgroundColor: c.canvas,
      appBar: _buildHeader(c),
      body: Column(
        children: [
          if (widget.errorText != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                widget.errorText!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onErrorContainer,
                  fontSize: 13,
                ),
              ),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final area = Size(
                  math.max(1, constraints.maxWidth),
                  math.max(1, constraints.maxHeight),
                );
                return _buildCanvas(c, area);
              },
            ),
          ),
          _buildFooter(c),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildHeader(EditorOptics c) {
    final large = MediaQuery.textScalerOf(context).scale(14) > 19;
    Widget modeOption(bool split, String label, IconData icon) => Expanded(
      child: Semantics(
        selected: split == _compare,
        button: true,
        child: InkWell(
          key: ValueKey(split ? 'proof-mode-compare' : 'proof-mode-preview'),
          borderRadius: BorderRadius.circular(24),
          onTap: widget.busy
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  _setMode(split);
                },
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!large) ...[
                  Icon(
                    icon,
                    size: 16,
                    color: split == _compare ? c.ink : c.muted,
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: split == _compare ? c.ink : c.muted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return AppBar(
      backgroundColor: c.bed,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      toolbarHeight: kToolbarHeight,
      shape: Border(bottom: BorderSide(color: c.edge, width: 0.6)),
      leadingWidth: 56,
      leading: editorHeaderCircleButton(
        context: context,
        key: const ValueKey('proof-back-button'),
        tooltip: ht('hImageEditorContinue'),
        icon: Icons.arrow_back_rounded,
        onPressed: widget.busy ? null : widget.onBack,
      ),
      centerTitle: true,
      title: SizedBox(
        width: 172,
        height: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: 38,
              decoration: BoxDecoration(
                color: c.capsuleFill,
                borderRadius: BorderRadius.circular(24),
              ),
              padding: const EdgeInsets.all(3),
              child: AnimatedAlign(
                alignment: _compare
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                duration: editorMotion(context, 235),
                curve: Curves.easeOutCubic,
                child: Container(
                  width: 83,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    color: c.activeSurface,
                    border: Border.all(color: c.edge, width: 0.6),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                modeOption(
                  true,
                  ht('hImageEditorSplitCompare'),
                  Icons.compare_outlined,
                ),
                modeOption(
                  false,
                  ht('hImageEditorProofPreview'),
                  Icons.visibility_outlined,
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        editorHeaderPrimaryCapsule(
          context: context,
          key: const ValueKey('proof-save-button'),
          label: ht('hImageEditorSaveShort'),
          tooltip: ht('hImageEditorSave'),
          icon: Icons.file_download_outlined,
          onPressed: widget.busy ? null : widget.onSave,
        ),
      ],
    );
  }

  Widget _buildCanvas(EditorOptics c, Size area) {
    final outputSize = Size(
      widget.output.width.toDouble(),
      widget.output.height.toDouble(),
    );
    final originalSize = Size(
      widget.originalWidth.toDouble(),
      widget.originalHeight.toDouble(),
    );
    Rect fit(Size src) => Alignment.center.inscribe(
      applyBoxFit(BoxFit.contain, src, area).destination,
      Offset.zero & area,
    );
    final bounds = fit(outputSize).expandToInclude(fit(originalSize));
    final originalWidget = ColoredBox(
      color: c.canvas,
      child: Image.memory(
        widget.originalBytes,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        excludeFromSemantics: true,
      ),
    );
    final editedWidget = Image.memory(
      widget.output.bytes,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      semanticLabel: ht('hImageEditorPreview'),
    );

    void move(double fraction) {
      _position.value = fraction.clamp(0.02, 0.98);
    }

    void adjust(double x) {
      if (bounds.width <= 0) return;
      move((x - bounds.left) / bounds.width);
    }

    return ClipRect(
      child: ColoredBox(
        color: c.canvas,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onDoubleTap: () => _toggleZoom(area),
              child: InteractiveViewer(
                transformationController: _transform,
                minScale: 1,
                maxScale: 5,
                onInteractionStart: (_) => _zoom.stop(),
                child: editedWidget,
              ),
            ),
            AnimatedBuilder(
              animation: Listenable.merge([_split, _position]),
              child: originalWidget,
              builder: (context, child) {
                final t = Curves.easeInOutCubic.transform(_split.value);
                if (t == 0) return const SizedBox.shrink();
                final x = (bounds.left + bounds.width * _position.value) * t;
                final handleLeft = (x - 17)
                    .clamp(2.0, math.max(2.0, area.width - 36))
                    .toDouble();
                final labelY = bounds.top >= 44
                    ? bounds.top - 38
                    : bounds.top + 10;
                return IgnorePointer(
                  ignoring: !_compare,
                  child: Semantics(
                    label: ht('hImageEditorDividerSemantics'),
                    value: '${(_position.value * 100).round()}%',
                    increasedValue:
                        '${((_position.value + 0.05).clamp(0.0, 1.0) * 100).round()}%',
                    decreasedValue:
                        '${((_position.value - 0.05).clamp(0.0, 1.0) * 100).round()}%',
                    onIncrease: () => move(_position.value + 0.05),
                    onDecrease: () => move(_position.value - 0.05),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeLeftRight,
                      child: GestureDetector(
                        key: const ValueKey('proof-split-curtain'),
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTapUp: (d) => adjust(d.localPosition.dx),
                        onHorizontalDragStart: (d) {
                          setState(() => _draggingDivider = true);
                          adjust(d.localPosition.dx);
                        },
                        onHorizontalDragUpdate: (d) =>
                            adjust(d.localPosition.dx),
                        onHorizontalDragEnd: (_) =>
                            setState(() => _draggingDivider = false),
                        onHorizontalDragCancel: () =>
                            setState(() => _draggingDivider = false),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ClipRect(clipper: _CurtainClipper(x), child: child),
                            Positioned(
                              top: bounds.top,
                              height: bounds.height,
                              left: x - 1,
                              width: 2,
                              child: Opacity(
                                opacity: t,
                                child: const DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black54,
                                        blurRadius: 2,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            for (final before in [true, false])
                              Positioned(
                                top: labelY,
                                left: before ? 12 : null,
                                right: before ? null : 12,
                                child: Opacity(
                                  opacity: t,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 11,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: 0.76,
                                      ),
                                      borderRadius: BorderRadius.circular(24),
                                    ),
                                    child: Text(
                                      before
                                          ? ht('hImageEditorOriginalLabel')
                                          : ht('hImageEditorEditedLabel'),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            Positioned(
                              left: handleLeft,
                              top: bounds.center.dy - 17,
                              child: Transform.scale(
                                scale: t,
                                child: AnimatedScale(
                                  duration: editorMotion(context, 125),
                                  scale: _draggingDivider ? 1.16 : 1.0,
                                  child: Container(
                                    width: 34,
                                    height: 34,
                                    decoration: const BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black26,
                                          blurRadius: 7,
                                        ),
                                      ],
                                    ),
                                    child: const RotatedBox(
                                      quarterTurns: 1,
                                      child: Icon(
                                        Icons.unfold_more_rounded,
                                        size: 20,
                                        color: Colors.black,
                                      ),
                                    ),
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
              },
            ),
            IgnorePointer(
              child: AnimatedOpacity(
                duration: editorMotion(context, 130),
                opacity: _held ? 1.0 : 0.0,
                child: ListenableBuilder(
                  listenable: _transform,
                  child: originalWidget,
                  builder: (_, child) => ColoredBox(
                    color: c.canvas,
                    child: Transform(transform: _transform.value, child: child),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(EditorOptics c) {
    final radius = BorderRadius.circular(24);
    final large = MediaQuery.textScalerOf(context).scale(12) > 17;
    final output = widget.output;

    Widget actionPill({
      required IconData icon,
      required String label,
      required bool active,
    }) => Container(
      alignment: Alignment.center,
      height: large ? 44 : 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        borderRadius: radius,
        color: active ? c.ink : c.panel,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!large) ...[
            Icon(icon, size: 18, color: active ? c.bed : c.ink),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: active ? c.bed : c.ink,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    Widget formatChip(EditorOutputFormat format, String label) {
      final selected = widget.format == format;
      return InkWell(
        key: ValueKey('proof-format-${format.name}'),
        borderRadius: BorderRadius.circular(999),
        onTap: widget.busy || selected
            ? null
            : () {
                unawaited(HapticFeedback.selectionClick());
                widget.onSelectFormat(format);
              },
        child: AnimatedContainer(
          duration: editorMotion(context, 150),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? c.ink : c.panel,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? c.bed : c.muted,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: c.bed,
        border: Border(top: BorderSide(color: c.edge, width: 0.6)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  formatChip(EditorOutputFormat.png, 'PNG'),
                  const SizedBox(width: 6),
                  formatChip(EditorOutputFormat.jpeg, 'JPEG'),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      '${output.width} × ${output.height}  ·  ${_formatBytes(output.bytes.length)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  final area = Size(
                    constraints.maxWidth,
                    math.max(1, MediaQuery.sizeOf(context).height - 200),
                  );
                  return Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Semantics(
                          button: true,
                          label: ht('hImageEditorHoldOriginal'),
                          onTap: () => _setHeld(!_held),
                          excludeSemantics: true,
                          child: Listener(
                            key: const ValueKey('proof-hold-original'),
                            onPointerDown: (_) => _setHeld(true),
                            onPointerUp: (_) => _setHeld(false),
                            onPointerCancel: (_) => _setHeld(false),
                            child: InkWell(
                              borderRadius: radius,
                              onTap: () {},
                              onHighlightChanged: (v) {
                                if (!v) _setHeld(false);
                              },
                              child: actionPill(
                                icon: Icons.panorama_outlined,
                                label: _held
                                    ? ht('hImageEditorViewingOriginal')
                                    : ht('hImageEditorHoldOriginal'),
                                active: _held,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: WowPressScale(
                          child: InkWell(
                            key: const ValueKey('proof-secondary-action'),
                            borderRadius: radius,
                            onTap: () {
                              unawaited(HapticFeedback.selectionClick());
                              if (_compare) {
                                _centerDivider();
                              } else {
                                _toggleZoom(area);
                              }
                            },
                            child: ListenableBuilder(
                              listenable: _transform,
                              builder: (_, _) => actionPill(
                                icon: _compare
                                    ? Icons.center_focus_strong_rounded
                                    : _zoomed
                                    ? Icons.fit_screen_rounded
                                    : Icons.zoom_in_rounded,
                                label: _compare
                                    ? ht('hImageEditorCenterDivider')
                                    : _zoomed
                                    ? ht('hImageEditorFitScreen')
                                    : ht('hImageEditorZoomIn'),
                                active: false,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      editorHeaderCircleButton(
                        context: context,
                        key: const ValueKey('proof-share-button'),
                        tooltip: ht('hImageEditorShare'),
                        icon: Icons.share_rounded,
                        onPressed: widget.busy ? null : widget.onShare,
                      ),
                      editorHeaderCircleButton(
                        context: context,
                        key: const ValueKey('proof-info-button'),
                        tooltip: ht('hImageEditorExportDetails'),
                        icon: Icons.info_outline_rounded,
                        onPressed: _showExportInfoSheet,
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CurtainClipper extends CustomClipper<Rect> {
  const _CurtainClipper(this.x);
  final double x;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, x.clamp(0, size.width), size.height);

  @override
  bool shouldReclip(covariant _CurtainClipper old) => old.x != x;
}
