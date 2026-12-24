import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pro_image_editor/features/crop_rotate_editor/providers/tilt_provider.dart';
import 'package:pro_image_editor/pro_image_editor.dart';

import '../../core/host_strings.dart';
import 'editor_proof_optics.dart';

ReactiveWidget editorMainTools(
  ProImageEditorState editor,
  Stream<void> stream,
  Key key, {
  ValueChanged<ProImageEditorState>? onTone,
  ValueChanged<ProImageEditorState>? onFilters,
  bool hasTone = false,
}) => ReactiveWidget(
  stream: stream,
  builder: (_) => EditorUnifiedShelf(
    [
      EditorShelfItem(
        label: ht('hImageEditorCropRotateEditorBottomNavigationBarText'),
        icon: Icons.crop_rotate_rounded,
        onTap: editor.openCropRotateEditor,
        modified: editor.stateManager.transformConfigs.isNotEmpty,
      ),
      EditorShelfItem(
        label: ht('hImageEditorTuneEditorBottomNavigationBarText'),
        icon: Icons.tune_rounded,
        onTap: editor.openTuneEditor,
        modified: editor.stateManager.activeTuneAdjustments.any(
          (item) => item.value != 0,
        ),
      ),
      if (onFilters != null)
        EditorShelfItem(
          label: ht('hImageEditorFilters'),
          icon: Icons.filter_vintage_outlined,
          onTap: () => onFilters(editor),
          selected: editor.stateManager.activeFilters.isNotEmpty,
          modified: editor.stateManager.activeFilters.isNotEmpty,
        ),
      if (onTone != null)
        EditorShelfItem(
          label: ht('hImageEditorTonalRange'),
          icon: Icons.tonality_rounded,
          onTap: () => onTone(editor),
          modified: hasTone,
        ),
      EditorShelfItem(
        label: ht('hImageEditorPaintEditorBottomNavigationBarText'),
        icon: Icons.draw_outlined,
        onTap: editor.openPaintEditor,
        modified: editor.activeLayers.any((layer) => layer is PaintLayer),
      ),
      EditorShelfItem(
        label: ht('hImageEditorTextEditorBottomNavigationBarText'),
        icon: Icons.title_rounded,
        onTap: editor.openTextEditor,
        modified: editor.activeLayers.any((layer) => layer is TextLayer),
      ),
    ],
    key: key,
    isMain: true,
  ),
);

ReactiveWidget editorPaintTools(PaintEditorState editor, Stream<void> stream) =>
    ReactiveWidget(
      stream: stream,
      builder: (_) => EditorUnifiedShelf([
        for (final item in [
          (PaintMode.moveAndZoom, 'MoveAndZoom', Icons.zoom_out_map_rounded),
          (PaintMode.freeStyle, 'Freestyle', Icons.draw_outlined),
          (PaintMode.arrow, 'Arrow', Icons.arrow_right_alt_rounded),
          (PaintMode.rect, 'Rectangle', Icons.crop_square_rounded),
          (PaintMode.pixelate, 'Pixelate', Icons.grid_on_rounded),
          (PaintMode.blur, 'Blur', Icons.blur_on_rounded),
          (PaintMode.eraser, 'Eraser', Icons.auto_fix_normal_rounded),
        ])
          EditorShelfItem(
            label: ht('hImageEditorPaintEditor${item.$2}'),
            icon: item.$3,
            onTap: () => editor.setMode(item.$1),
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
        EditorShelfItem(
          label: ht('hImageEditorCropRotateEditorStraighten'),
          icon: Icons.straighten_rounded,
          onTap: () => _selectTilt(tilt, TiltMode.rotate),
          selected:
              tilt.isTiltEditorVisible && tilt.tiltMode == TiltMode.rotate,
        ),
      EditorShelfItem(
        label: ht('hImageEditorCropRotateEditorRotate'),
        icon: Icons.rotate_90_degrees_cw_rounded,
        onTap: () {
          if (canRun?.call() ?? true) editor.rotate();
        },
      ),
      EditorShelfItem(
        label: ht('hImageEditorCropRotateEditorFlip'),
        icon: Icons.flip_rounded,
        onTap: () {
          if (canRun?.call() ?? true) editor.flip();
        },
      ),
      EditorShelfItem(
        label: ht('hImageEditorCropRotateEditorRatio'),
        icon: Icons.aspect_ratio_rounded,
        onTap: () {
          if (canRun?.call() ?? true) editor.openAspectRatioOptions();
        },
      ),
      EditorShelfItem(
        label: ht('hImageEditorCropRotateEditorReset'),
        icon: Icons.restart_alt_rounded,
        onTap: () {
          if (canRun?.call() ?? true) editor.reset();
        },
      ),
      if (tilt != null && allowPerspective) ...[
        EditorShelfItem(
          label: ht('hImageEditorHorizontalPerspective'),
          icon: Icons.swap_horiz_rounded,
          onTap: () => _selectTilt(tilt, TiltMode.horizontal),
          selected:
              tilt.isTiltEditorVisible && tilt.tiltMode == TiltMode.horizontal,
        ),
        EditorShelfItem(
          label: ht('hImageEditorVerticalPerspective'),
          icon: Icons.swap_vert_rounded,
          onTap: () => _selectTilt(tilt, TiltMode.vertical),
          selected:
              tilt.isTiltEditorVisible && tilt.tiltMode == TiltMode.vertical,
        ),
      ],
    ];
    return EditorUnifiedShelf(tools, enabled: enabled);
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
    final c = EditorOptics(context);
    final modified = _degrees.abs() >= 0.05;
    final formatted =
        '${_degrees > 0.05 ? '+' : ''}${_degrees.toStringAsFixed(1)}°';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.bed,
        border: Border(top: BorderSide(color: c.edge, width: 0.6)),
      ),
      child: EditorPrecisionRuler(
        sliderKey: widget.sliderKey,
        label: widget.label,
        valueText: formatted,
        value: _degrees,
        min: widget.min,
        max: widget.max,
        origin: 0,
        divisions: ((widget.max - widget.min) * 10).round(),
        semanticFormat: (value) =>
            '${widget.label} ${value.toStringAsFixed(1)}°',
        onChanged: (value) {
          setState(() => _degrees = value);
          widget.preview(value * math.pi / 180);
        },
        onChangeEnd: (value) => widget.commit(value * math.pi / 180),
        onReset: modified
            ? () {
                setState(() => _degrees = 0);
                widget.preview(0);
                widget.commit(0);
              }
            : null,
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
    final changedIds = {
      for (final m in editor.tuneAdjustmentMatrix)
        if (m.value != 0) m.id,
    };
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
    final c = EditorOptics(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.bed,
        border: Border(top: BorderSide(color: c.edge, width: 0.6)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          EditorPrecisionRuler(
            label: selected.label,
            valueText: valueText,
            value: value,
            min: selected.min,
            max: selected.max,
            origin: 0,
            divisions: selected.divisions,
            semanticFormat: (v) => HostStrings.number(
              (v * selected.labelMultiplier).round(),
            ),
            onChangeStart: editor.onChangedStart,
            onChanged: (v) {
              editor.onChanged(v);
              setState(() {});
            },
            onChangeEnd: editor.onChangedEnd,
            onReset: modified
                ? () {
                    editor.onChangedStart(0);
                    editor.onChanged(0);
                    editor.onChangedEnd(0);
                    setState(() {});
                  }
                : null,
          ),
          EditorUnifiedShelf(
            [
              for (final entry in editor.tuneAdjustmentList.indexed)
                EditorShelfItem(
                  label: entry.$2.label,
                  icon: entry.$2.icon,
                  onTap: () => setState(() => editor.selectedIndex = entry.$1),
                  selected: editor.selectedIndex == entry.$1,
                  modified: changedIds.contains(entry.$2.id),
                ),
            ],
            showTopBorder: false,
          ),
        ],
      ),
    );
  }
}
