import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:pro_image_editor/features/crop_rotate_editor/providers/tilt_provider.dart';
import 'package:pro_image_editor/pro_image_editor.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_interactive_button.dart';

class _EditorTool {
  const _EditorTool(this.label, this.icon, this.run, {this.selected = false});
  final String label;
  final IconData icon;
  final VoidCallback run;
  final bool selected;
}

/// The package's default icon-above-label buttons have a hard 56 px ceiling.
/// Horizontal labels retain the user's complete text scale and 48 px targets;
/// the row scrolls instead of clipping a label or shrinking accessibility text.
class _EditorToolRow extends StatelessWidget {
  const _EditorToolRow(this.tools, {this.enabled = true, super.key});
  final List<_EditorTool> tools;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: WowDesignTokens.space12,
                vertical: WowDesignTokens.space8,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < tools.length; i++) ...[
                    if (i > 0) const SizedBox(width: WowDesignTokens.space8),
                    Semantics(
                      selected: tools[i].selected,
                      child: WowPressScale(
                        enabled: enabled,
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(
                                color: tools[i].selected
                                    ? colors.primary.withValues(alpha: 0.45)
                                    : tokens.border,
                              ),
                            ),
                            foregroundColor: tools[i].selected
                                ? colors.onPrimaryContainer
                                : colors.onSurface,
                            backgroundColor: tools[i].selected
                                ? colors.primaryContainer
                                : colors.surfaceContainerLow,
                            textStyle: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: tools[i].selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          onPressed: enabled
                              ? () {
                                  unawaited(HapticFeedback.selectionClick());
                                  tools[i].run();
                                }
                              : null,
                          icon: Icon(tools[i].icon, size: 19),
                          label: Text(tools[i].label),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _studioSliderHeader(
  BuildContext context, {
  required String label,
  required String valueText,
  bool modified = false,
  VoidCallback? onReset,
}) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final tokens = WowDesignTokens.of(context);
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (modified && onReset != null) ...[
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () {
              unawaited(HapticFeedback.selectionClick());
              onReset();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Icon(
                Icons.restart_alt_rounded,
                size: 16,
                color: scheme.primary,
              ),
            ),
          ),
          const SizedBox(width: 6),
        ],
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            color: modified
                ? scheme.primaryContainer
                : scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: modified
                  ? scheme.primary.withValues(alpha: 0.4)
                  : tokens.border,
            ),
          ),
          child: Text(
            valueText,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: modified
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    ),
  );
}

SliderThemeData _studioSliderTheme(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return SliderTheme.of(context).copyWith(
    trackHeight: 3.5,
    activeTrackColor: scheme.primary,
    inactiveTrackColor: scheme.outlineVariant.withValues(alpha: 0.55),
    thumbColor: scheme.primary,
    overlayColor: scheme.primary.withValues(alpha: 0.16),
    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7.5),
    overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
  );
}

ReactiveWidget editorMainTools(
  ProImageEditorState editor,
  Stream<void> stream,
  Key key, {
  ValueChanged<ProImageEditorState>? onTone,
  ValueChanged<ProImageEditorState>? onFilters,
}) => ReactiveWidget(
  stream: stream,
  builder: (_) => _EditorToolRow([
    _EditorTool(
      ht('hImageEditorCropRotateEditorBottomNavigationBarText'),
      Icons.crop_rotate,
      editor.openCropRotateEditor,
    ),
    _EditorTool(
      ht('hImageEditorTuneEditorBottomNavigationBarText'),
      Icons.tune,
      editor.openTuneEditor,
    ),
    if (onFilters != null)
      _EditorTool(
        ht('hImageEditorFilters'),
        Icons.filter_vintage_outlined,
        () => onFilters(editor),
        selected: editor.stateManager.activeFilters.isNotEmpty,
      ),
    if (onTone != null)
      _EditorTool(
        ht('hImageEditorTonalRange'),
        Icons.tonality,
        () => onTone(editor),
      ),
    _EditorTool(
      ht('hImageEditorPaintEditorBottomNavigationBarText'),
      Icons.draw,
      editor.openPaintEditor,
    ),
    _EditorTool(
      ht('hImageEditorTextEditorBottomNavigationBarText'),
      Icons.text_fields,
      editor.openTextEditor,
    ),
  ], key: key),
);

ReactiveWidget editorPaintTools(PaintEditorState editor, Stream<void> stream) =>
    ReactiveWidget(
      stream: stream,
      builder: (_) => _EditorToolRow([
        for (final item in [
          (PaintMode.moveAndZoom, 'MoveAndZoom', Icons.zoom_out_map),
          (PaintMode.freeStyle, 'Freestyle', Icons.draw),
          (PaintMode.arrow, 'Arrow', Icons.arrow_right_alt),
          (PaintMode.rect, 'Rectangle', Icons.crop_square),
          (PaintMode.pixelate, 'Pixelate', Icons.grid_on),
          (PaintMode.blur, 'Blur', Icons.blur_on),
          (PaintMode.eraser, 'Eraser', Icons.auto_fix_normal),
        ])
          _EditorTool(
            ht('hImageEditorPaintEditor${item.$2}'),
            item.$3,
            () => editor.setMode(item.$1),
            selected: editor.paintMode == item.$1,
          ),
      ]),
    );

ReactiveWidget editorCropTools(
  CropRotateEditorState editor,
  Stream<void> stream, {
  bool enabled = true,
  bool Function()? canRun,
  bool allowStraighten = false,
  bool allowPerspective = false,
}) => ReactiveWidget(
  stream: stream,
  builder: (context) {
    final tilt = allowStraighten ? TiltProvider.maybeOf(context) : null;
    final tools = [
      if (tilt != null)
        _EditorTool(
          ht('hImageEditorCropRotateEditorStraighten'),
          Icons.straighten,
          () => _selectTilt(tilt, TiltMode.rotate),
          selected:
              tilt.isTiltEditorVisible && tilt.tiltMode == TiltMode.rotate,
        ),
      _EditorTool(
        ht('hImageEditorCropRotateEditorRotate'),
        Icons.rotate_90_degrees_cw,
        () {
          if (canRun?.call() ?? true) editor.rotate();
        },
      ),
      _EditorTool(ht('hImageEditorCropRotateEditorFlip'), Icons.flip, () {
        if (canRun?.call() ?? true) editor.flip();
      }),
      _EditorTool(
        ht('hImageEditorCropRotateEditorRatio'),
        Icons.aspect_ratio,
        () {
          if (canRun?.call() ?? true) editor.openAspectRatioOptions();
        },
      ),
      _EditorTool(
        ht('hImageEditorCropRotateEditorReset'),
        Icons.restart_alt,
        () {
          if (canRun?.call() ?? true) editor.reset();
        },
      ),
      if (tilt != null && allowPerspective) ...[
        _EditorTool(
          ht('hImageEditorHorizontalPerspective'),
          Icons.swap_horiz,
          () => _selectTilt(tilt, TiltMode.horizontal),
          selected:
              tilt.isTiltEditorVisible && tilt.tiltMode == TiltMode.horizontal,
        ),
        _EditorTool(
          ht('hImageEditorVerticalPerspective'),
          Icons.swap_vert,
          () => _selectTilt(tilt, TiltMode.vertical),
          selected:
              tilt.isTiltEditorVisible && tilt.tiltMode == TiltMode.vertical,
        ),
      ],
    ];
    return _EditorToolRow(tools, enabled: enabled);
  },
);

void _selectTilt(TiltProvider tilt, TiltMode mode) {
  if (tilt.isTiltEditorVisible && tilt.tiltMode == mode) {
    tilt.setTiltEditorState(false);
    return;
  }
  if (tilt.tiltMode != mode) tilt.setTiltMode(mode);
  if (!tilt.isTiltEditorVisible) tilt.setTiltEditorState(true);
}

ReactiveWidget editorTuneTools(TuneEditorState editor, Stream<void> stream) =>
    ReactiveWidget(stream: stream, builder: (_) => _TuneTools(editor));

Widget editorStraightenRuler(
  double angle,
  ValueChanged<double> preview,
  ValueChanged<double> commit,
) => Builder(
  builder: (context) {
    final provider = TiltProvider.of(context);
    final config = provider.tiltConfigs;
    final mode = provider.tiltMode;
    final (key, label, min, max) = switch (mode) {
      TiltMode.rotate => (
        'editor-straighten-angle',
        ht('hImageEditorCropRotateEditorStraighten'),
        config.tiltRotateMin,
        config.tiltRotateMax,
      ),
      TiltMode.horizontal => (
        'editor-horizontal-perspective',
        ht('hImageEditorHorizontalPerspective'),
        config.tiltHorizontalMin,
        config.tiltHorizontalMax,
      ),
      TiltMode.vertical => (
        'editor-vertical-perspective',
        ht('hImageEditorVerticalPerspective'),
        config.tiltVerticalMin,
        config.tiltVerticalMax,
      ),
    };
    return _CropAngleSlider(
      key: ValueKey(mode),
      sliderKey: ValueKey(key),
      label: label,
      angle: angle,
      min: min,
      max: max,
      preview: preview,
      commit: commit,
    );
  },
);

class _CropAngleSlider extends StatefulWidget {
  const _CropAngleSlider({
    super.key,
    required this.sliderKey,
    required this.label,
    required this.angle,
    required this.min,
    required this.max,
    required this.preview,
    required this.commit,
  });

  final Key sliderKey;
  final String label;
  final double angle, min, max;
  final ValueChanged<double> preview, commit;

  @override
  State<_CropAngleSlider> createState() => _CropAngleSliderState();
}

class _CropAngleSliderState extends State<_CropAngleSlider> {
  late double _degrees = _toDegrees(widget.angle);

  double _toDegrees(double angle) =>
      (angle * 180 / math.pi).clamp(widget.min, widget.max);

  @override
  void didUpdateWidget(covariant _CropAngleSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.angle != oldWidget.angle) _degrees = _toDegrees(widget.angle);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final modified = _degrees.abs() >= 0.05;
    final formatted =
        '${_degrees > 0.05 ? '+' : ''}${_degrees.toStringAsFixed(1)}°';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _studioSliderHeader(
              context,
              label: widget.label,
              valueText: formatted,
              modified: modified,
              onReset: () {
                setState(() => _degrees = 0);
                widget.preview(0);
                widget.commit(0);
              },
            ),
            SliderTheme(
              data: _studioSliderTheme(context),
              child: Slider(
                key: widget.sliderKey,
                min: widget.min,
                max: widget.max,
                divisions: ((widget.max - widget.min) * 10).round(),
                value: _degrees,
                label: '${_degrees.toStringAsFixed(1)}°',
                semanticFormatterCallback: (value) =>
                    '${widget.label} ${value.toStringAsFixed(1)}°',
                onChanged: (value) {
                  setState(() => _degrees = value);
                  widget.preview(value * math.pi / 180);
                },
                onChangeEnd: (value) {
                  unawaited(HapticFeedback.selectionClick());
                  widget.commit(value * math.pi / 180);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TuneTools extends StatefulWidget {
  const _TuneTools(this.editor);
  final TuneEditorState editor;
  @override
  State<_TuneTools> createState() => _TuneToolsState();
}

class _TuneToolsState extends State<_TuneTools> {
  @override
  Widget build(BuildContext context) {
    final editor = widget.editor;
    if (editor.tuneAdjustmentList.isEmpty) return const SizedBox.shrink();
    final selected = editor.tuneAdjustmentList[editor.selectedIndex];
    final value =
        editor.tuneAdjustmentMatrix
            .where((item) => item.id == selected.id)
            .firstOrNull
            ?.value ??
        0.0;
    final displayNum = (value * selected.labelMultiplier).round();
    final modified = displayNum != 0;
    final valueText =
        '${displayNum > 0 ? '+' : ''}${HostStrings.number(displayNum)}';
    final tokens = WowDesignTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _studioSliderHeader(
              context,
              label: selected.label,
              valueText: valueText,
              modified: modified,
              onReset: () {
                editor.onChangedStart(0);
                editor.onChanged(0);
                editor.onChangedEnd(0);
                setState(() {});
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Semantics(
                label: selected.label,
                child: SliderTheme(
                  data: _studioSliderTheme(context),
                  child: Slider(
                    value: value.clamp(selected.min, selected.max),
                    min: selected.min,
                    max: selected.max,
                    divisions: selected.divisions,
                    semanticFormatterCallback: (value) => HostStrings.number(
                      (value * selected.labelMultiplier).round(),
                    ),
                    onChangeStart: editor.onChangedStart,
                    onChanged: (value) {
                      editor.onChanged(value);
                      setState(() {});
                    },
                    onChangeEnd: (v) {
                      unawaited(HapticFeedback.selectionClick());
                      editor.onChangedEnd(v);
                    },
                  ),
                ),
              ),
            ),
            _EditorToolRow([
              for (final entry in editor.tuneAdjustmentList.indexed)
                _EditorTool(
                  entry.$2.label,
                  entry.$2.icon,
                  () => setState(() => editor.selectedIndex = entry.$1),
                  selected: editor.selectedIndex == entry.$1,
                ),
            ]),
          ],
        ),
      ),
    );
  }
}
