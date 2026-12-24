import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pro_image_editor/core/models/styles/sub_editor_page_style.dart';
import 'package:pro_image_editor/pro_image_editor.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'editor_filters.dart';
import 'editor_i18n.dart';
import 'editor_proof_optics.dart';
import 'editor_toolbars.dart';

/// The recorder retains its initial config instance. A live getter keeps
/// capture at the input pixel scale after layout changes, including tiny images.
class EditorPixelGenerationConfigs extends ImageGenerationConfigs {
  const EditorPixelGenerationConfigs(this.pixelRatio)
    : super(
        outputFormat: OutputFormat.png,
        captureImageByteFormat: ui.ImageByteFormat.rawStraightRgba,
        enableUseOriginalBytes: false,
        cropToImageBounds: true,
        cropToDrawingBounds: false,
        maxOutputSize: ui.Size.infinite,
        enableIsolateGeneration: true,
        enableBackgroundGeneration: false,
        processorConfigs: const ProcessorConfigs(
          processorMode: ProcessorMode.limit,
          numberOfBackgroundProcessors: 1,
          maxConcurrency: 1,
        ),
      );

  final double? Function() pixelRatio;
  @override
  double? get customPixelRatio => pixelRatio();
}

ProImageEditorConfigs imageEditorConfigs({
  required ThemeData theme,
  required double? Function() pixelRatio,
  required ReactiveAppbar Function(ProImageEditorState, Stream<void>) appBar,
  Widget Function(ProImageEditorState, Stream<void>, Widget)? wrapBody,
  ValueChanged<ProImageEditorState>? onTone,
  ValueChanged<ProImageEditorState>? onFilters,
  bool hasTone = false,
  WowDesignTokens? tokens,
  double? wallpaperAspectRatio,
  bool enablePerspective = false,
  bool reduceMotion = false,
}) => ProImageEditorConfigs(
  theme: theme,
  i18n: imageEditorI18n(),
  mainEditor: MainEditorConfigs(
    style: tokens == null
        ? const MainEditorStyle()
        : MainEditorStyle(
            background: tokens.canvas,
            bottomBarBackground: tokens.surface,
            bottomBarColor: tokens.text,
            subEditorPage: SubEditorPageStyle(
              transitionsBuilder: (_, animation, _, child) => reduceMotion
                  ? child
                  : FadeTransition(
                      opacity: CurvedAnimation(
                        parent: animation,
                        curve: Curves.easeOutCubic,
                      ),
                      child: child,
                    ),
            ),
          ),
    tools: [
      SubEditorMode.cropRotate,
      SubEditorMode.tune,
      if (onFilters != null) SubEditorMode.filter,
      SubEditorMode.paint,
      SubEditorMode.text,
    ],
    widgets: MainEditorWidgets(
      appBar: appBar,
      bottomBar: (editor, stream, key) => editorMainTools(
        editor,
        stream,
        key,
        onTone: onTone,
        onFilters: onFilters,
        hasTone: hasTone,
      ),
      wrapBody: wrapBody,
    ),
  ),
  cropRotateEditor: CropRotateEditorConfigs(
    animationDuration: tokens == null
        ? const CropRotateEditorConfigs().animationDuration
        : reduceMotion
        ? Duration.zero
        : WowDesignTokens.standardMotion,
    style: tokens == null
        ? const CropRotateEditorStyle()
        : CropRotateEditorStyle(
            background: tokens.canvas,
            appBarBackground: tokens.surface,
            appBarColor: tokens.text,
            bottomBarBackground: tokens.surface,
            bottomBarColor: tokens.text,
            aspectRatioSheetBackgroundColor: tokens.surface,
            aspectRatioSheetForegroundColor: tokens.text,
          ),
    tiltConfigs: TiltConfigs(
      showTiltHorizontal: enablePerspective,
      showTiltVertical: enablePerspective,
      tiltRotateMin: -15,
      tiltRotateMax: 15,
    ),
    widgets: CropRotateEditorWidgets(
      appBar: (editor, stream) => ReactiveAppbar(
        stream: stream,
        builder: (context) => editorFlowSubAppBar(
          context,
          title: ht('hImageEditorCropRotateEditorBottomNavigationBarText'),
          icon: Icons.crop_rotate_rounded,
          onClose: editor.close,
          onDone: editor.done,
          showHistory: true,
          onUndo: editor.canUndo ? editor.undoAction : null,
          onRedo: editor.canRedo ? editor.redoAction : null,
        ),
      ),
      bottomBar: (editor, stream) => editorCropTools(
        editor,
        stream,
        allowStraighten: true,
        allowPerspective: enablePerspective,
      ),
      tiltWidgets: const TiltWidgets(ruler: editorStraightenRuler),
    ),
    tools: const [
      CropRotateTool.rotate,
      CropRotateTool.flip,
      CropRotateTool.aspectRatio,
      CropRotateTool.reset,
    ],
    aspectRatios: [
      AspectRatioItem(text: ht('hImageEditorFreeRatio'), value: -1),
      AspectRatioItem(text: ht('hImageEditorOriginalRatio'), value: 0),
      const AspectRatioItem(text: '1:1', value: 1),
      if (wallpaperAspectRatio != null)
        AspectRatioItem(
          text: ht('hImageEditorWallpaperRatio'),
          value: wallpaperAspectRatio,
        ),
      const AspectRatioItem(text: '4:3', value: 4 / 3),
      const AspectRatioItem(text: '3:4', value: 3 / 4),
      const AspectRatioItem(text: '16:9', value: 16 / 9),
      const AspectRatioItem(text: '9:16', value: 9 / 16),
      if (wallpaperAspectRatio != null) ...[
        const AspectRatioItem(text: '3:2', value: 3 / 2),
        const AspectRatioItem(text: '2:3', value: 2 / 3),
      ],
    ],
  ),
  filterEditor: tokens == null
      ? const FilterEditorConfigs()
      : editorFilterConfigs(tokens),
  paintEditor: PaintEditorConfigs(
    widgets: PaintEditorWidgets(
      appBar: (editor, stream) => ReactiveAppbar(
        stream: stream,
        builder: (context) => editorFlowSubAppBar(
          context,
          title: ht('hImageEditorPaintEditorBottomNavigationBarText'),
          icon: Icons.draw_outlined,
          onClose: editor.close,
          onDone: editor.done,
          showHistory: true,
          onUndo: editor.canUndo ? editor.undoAction : null,
          onRedo: editor.canRedo ? editor.redoAction : null,
        ),
      ),
      bottomBar: editorPaintTools,
    ),
    tools: const [
      PaintMode.moveAndZoom,
      PaintMode.freeStyle,
      PaintMode.arrow,
      PaintMode.rect,
      PaintMode.pixelate,
      PaintMode.blur,
      PaintMode.eraser,
    ],
  ),
  tuneEditor: TuneEditorConfigs(
    widgets: TuneEditorWidgets(
      appBar: (editor, stream) => ReactiveAppbar(
        stream: stream,
        builder: (context) => editorFlowSubAppBar(
          context,
          title: ht('hImageEditorTuneEditorBottomNavigationBarText'),
          icon: Icons.tune_rounded,
          onClose: editor.close,
          onDone: editor.done,
          showHistory: true,
          onUndo: editor.canUndo ? editor.undo : null,
          onRedo: editor.canRedo ? editor.redo : null,
        ),
      ),
      bottomBar: editorTuneTools,
    ),
  ),
  textEditor: TextEditorConfigs(
    widgets: TextEditorWidgets(
      appBar: (editor, stream) => ReactiveAppbar(
        stream: stream,
        builder: (context) => editorFlowSubAppBar(
          context,
          title: ht('hImageEditorTextEditorBottomNavigationBarText'),
          icon: Icons.title_rounded,
          onClose: editor.close,
          onDone: editor.done,
        ),
      ),
    ),
  ),
  stateHistory: const StateHistoryConfigs(stateHistoryLimit: 25),
  imageGeneration: EditorPixelGenerationConfigs(pixelRatio),
);
