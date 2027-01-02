import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pro_image_editor/pro_image_editor.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../media_editor/editor_capture_geometry.dart';
import '../media_editor/editor_configs.dart';
import '../media_editor/editor_image_codec.dart';
import '../media_editor/editor_image_policy.dart';
import '../media_editor/editor_toolbars.dart';
import '../source_host/gallery_preview_origin.dart';
import 'image_search_crop_motion.dart';
import 'image_search_crop_profile.dart';

/// Pixel-only adapter over the installed editor. It receives neither a source
/// reference nor an upload controller and cannot save, share or submit images.
class ImageSearchCropScreen extends StatefulWidget {
  const ImageSearchCropScreen(
    this.pixels, {
    required this.inputChanges,
    required this.inputIsCurrent,
    this.profile,
    this.autoOpenCrop = true,
    this.handoff,
    super.key,
  });
  final Uint8List pixels;
  final Listenable inputChanges;
  final bool Function() inputIsCurrent;
  final ImageSearchCropProfile? profile;
  final bool autoOpenCrop;
  final GalleryMediaHandoff? handoff;
  @override
  State<ImageSearchCropScreen> createState() => _ImageSearchCropScreenState();
}

class _ImageSearchCropScreenState extends State<ImageSearchCropScreen>
    with WidgetsBindingObserver {
  final _key = GlobalKey<ProImageEditorState>();
  bool _busy = false,
      _decoded = false,
      _expired = false,
      _capturing = false,
      _autoOpenedCrop = false;
  double? _selectedAspectRatio;
  double? _committedAspectRatio;
  int _layoutEpoch = 0;
  Object? _error;
  Size? _decodedViewport;
  CropRotateEditorState? _activeCrop;
  ImageSearchCropMotion? _cropMotion;
  final _touchChanges = ValueNotifier<int>(0);
  final _touchPointers = <int>{};
  int _touchEpoch = 0;
  bool _touchSettling = false;

  @override
  void initState() {
    super.initState();
    _expired = !widget.inputIsCurrent();
    widget.inputChanges.addListener(_inputChanged);
    // The search preparation cap is stricter than the editor's pixel budget.
    final info = EditorImagePolicy.inspect(widget.pixels);
    if (info.needsResize) {
      throw const EditorImageException(EditorImageProblem.resizeRequired);
    }
    WidgetsBinding.instance.addObserver(this);
  }

  double? _ratio() {
    if (!_decoded || _expired || !widget.inputIsCurrent()) return null;
    final editor = _key.currentState;
    if (editor == null) return null;
    final sizes = editor.sizesManager;
    final original = sizes.originalImageSize;
    if (original == null) return null;
    final transform = editor.stateManager.transformConfigs;
    var crop = transform.isEmpty ? original : transform.getCropSize(original);
    var aspect = transform.isEmpty
        ? original.aspectRatio
        : transform.cropRect.size.aspectRatio;
    if (transform.is90DegRotated) {
      crop = crop.flipped;
      aspect = 1 / aspect;
    }
    if (crop.width > EditorImagePolicy.maxWorkingEdge ||
        crop.height > EditorImagePolicy.maxWorkingEdge ||
        crop.width * crop.height > EditorImagePolicy.maxWorkingPixels) {
      return null;
    }
    return editorCropCapturePixelRatio(
      sourceCrop: crop,
      viewport: sizes.bodySize,
      displayAspectRatio: aspect,
    );
  }

  ImageSearchCropMotion _observeCrop(CropRotateEditorState editor) {
    if (!identical(_activeCrop, editor)) {
      _activeCrop = editor;
      _cropMotion = ImageSearchCropMotion(editor);
    }
    return _cropMotion!;
  }

  bool _cropCanExit(CropRotateEditorState editor) =>
      mounted &&
      !_busy &&
      identical(_activeCrop, editor) &&
      editor.mounted &&
      ModalRoute.of(editor.context)?.isCurrent == true;

  bool _cropIsCurrent(CropRotateEditorState editor) =>
      _cropCanExit(editor) && !_expired && widget.inputIsCurrent();

  bool _cropReady(CropRotateEditorState editor) =>
      _cropIsCurrent(editor) &&
      _touchPointers.isEmpty &&
      !_touchSettling &&
      ModalRoute.of(editor.context)?.animation?.status ==
          AnimationStatus.completed &&
      _cropMotion?.isAnimating == false;

  void _runCrop(CropRotateEditorState editor, VoidCallback action) {
    if (_cropReady(editor)) action();
  }

  void _cancelCrop(CropRotateEditorState editor) {
    if (!_cropCanExit(editor)) return;
    // closeSubEditor() would call close() and re-enter onCloseEditor forever.
    _clearCrop();
    Navigator.of(editor.context).pop();
  }

  Listenable _cropChanges(CropRotateEditorState editor) => Listenable.merge([
    _observeCrop(editor).changes,
    ModalRoute.of(editor.context)?.animation,
    _touchChanges,
  ]);

  void _touchDown(CropRotateEditorState editor, int pointer) {
    if (!_cropIsCurrent(editor)) return;
    _touchEpoch++;
    _touchPointers.add(pointer);
    _touchSettling = true;
    _touchChanges.value++;
  }

  void _touchEnd(CropRotateEditorState editor, int pointer) {
    if (!_cropIsCurrent(editor) || !_touchPointers.remove(pointer)) return;
    final epoch = ++_touchEpoch;
    _touchChanges.value++;
    if (_touchPointers.isNotEmpty) return;
    // A zero-duration rebound finishes addHistory in a microtask. Keep old
    // button callbacks blocked until the next rendered frame, not a timer.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_cropIsCurrent(editor) &&
          _touchEpoch == epoch &&
          _touchPointers.isEmpty) {
        _touchSettling = false;
        _touchChanges.value++;
      }
    });
  }

  void _clearCrop({bool keepCommitted = true}) {
    _activeCrop = null;
    _cropMotion = null;
    _touchEpoch++;
    _touchPointers.clear();
    _touchSettling = false;
    _selectedAspectRatio = keepCommitted ? _committedAspectRatio : null;
  }

  List<ReactiveWidget> _cropBody(
    CropRotateEditorState editor,
    Stream<void> stream,
  ) => [
    ReactiveWidget(
      stream: stream,
      builder: (_) => Positioned.fill(
        child: AnimatedBuilder(
          animation: _touchChanges,
          builder: (_, _) => Stack(
            fit: StackFit.expand,
            children: [
              Listener(
                key: const ValueKey('image-search-crop-gesture-surface'),
                behavior: HitTestBehavior.translucent,
                onPointerDown: (event) => _touchDown(editor, event.pointer),
                onPointerUp: (event) => _touchEnd(editor, event.pointer),
                onPointerCancel: (event) => _touchEnd(editor, event.pointer),
                child: const SizedBox.expand(),
              ),
              if (_expired || !widget.inputIsCurrent())
                ColoredBox(
                  key: const ValueKey('image-search-crop-expired-mask'),
                  color: Theme.of(editor.context).colorScheme.surface,
                  child: Center(child: Text(ht('hImageSearchExpired'))),
                ),
            ],
          ),
        ),
      ),
    ),
  ];

  ReactiveAppbar _cropBar(CropRotateEditorState editor, Stream<void> stream) =>
      ReactiveAppbar(
        stream: stream,
        builder: (_) => PreferredSize(
          preferredSize: const Size.fromHeight(kToolbarHeight),
          child: AnimatedBuilder(
            animation: _cropChanges(editor),
            builder: (_, _) => AppBar(
              leading: IconButton(
                tooltip: ht('hImageEditorCropRotateEditorBack'),
                icon: const Icon(Icons.close),
                onPressed: () {
                  if (_cropCanExit(editor)) editor.close();
                },
              ),
              actions: [
                IconButton(
                  tooltip: ht('hImageEditorCropRotateEditorUndo'),
                  icon: const Icon(Icons.undo),
                  onPressed: _cropReady(editor) && editor.canUndo
                      ? () => _runCrop(editor, editor.undoAction)
                      : null,
                ),
                IconButton(
                  tooltip: ht('hImageEditorCropRotateEditorRedo'),
                  icon: const Icon(Icons.redo),
                  onPressed: _cropReady(editor) && editor.canRedo
                      ? () => _runCrop(editor, editor.redoAction)
                      : null,
                ),
                IconButton(
                  tooltip: ht('hImageEditorCropRotateEditorDone'),
                  icon: const Icon(Icons.check),
                  onPressed: _cropReady(editor)
                      ? () => _runCrop(editor, () {
                          _committedAspectRatio = _selectedAspectRatio;
                          editor.done();
                        })
                      : null,
                ),
              ],
            ),
          ),
        ),
      );

  Widget _siteAdaptationBar(
    BuildContext context,
    CropRotateEditorState editor,
    bool enabled,
  ) {
    final profile = widget.profile;
    if (profile == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final limits = profile.limitsSummary();
    return DecoratedBox(
      key: const ValueKey('image-search-crop-site-bar'),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      ht(profile.guidanceKey),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (limits != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      key: const ValueKey('image-search-crop-limits-badge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: tokens.border),
                      ),
                      child: Text(
                        limits,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < profile.presets.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      ChoiceChip(
                        key: ValueKey(
                          'image-search-crop-preset-${profile.presets[i].id}',
                        ),
                        avatar: profile.presets[i].recommended
                            ? Icon(
                                Icons.auto_awesome,
                                size: 15,
                                color:
                                    profile.presets[i].matches(
                                      _selectedAspectRatio,
                                    )
                                    ? colors.onPrimaryContainer
                                    : colors.primary,
                              )
                            : null,
                        label: Text(profile.presets[i].label()),
                        selected: profile.presets[i].matches(
                          _selectedAspectRatio,
                        ),
                        onSelected: enabled
                            ? (_) => _runCrop(editor, () {
                                _selectedAspectRatio = profile.presets[i].ratio;
                                editor.updateAspectRatio(
                                  profile.presets[i].ratio,
                                );
                                _touchChanges.value++;
                              })
                            : null,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  ReactiveWidget _cropTools(
    CropRotateEditorState editor,
    Stream<void> stream,
  ) => ReactiveWidget(
    stream: stream,
    builder: (context) => AnimatedBuilder(
      animation: _cropChanges(editor),
      builder: (_, _) {
        final ready = _cropReady(editor);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _siteAdaptationBar(context, editor, ready),
            editorCropTools(
              editor,
              stream,
              enabled: ready,
              canRun: () => _cropReady(editor),
            ).builder(context),
          ],
        );
      },
    ),
  );

  double? _captureRatio() {
    final ratio = _ratio();
    if (_capturing && ratio == null) {
      throw StateError('Image layout is not ready');
    }
    return ratio;
  }

  bool _ready(ProImageEditorState editor) =>
      mounted &&
      editor.mounted &&
      !_expired &&
      !_busy &&
      !editor.isSubEditorOpen &&
      !editor.isSubEditorClosing &&
      ModalRoute.of(editor.context)?.isCurrent == true &&
      _ratio() != null;

  void _checkSurface(ProImageEditorState editor, int epoch) {
    if (!mounted ||
        !widget.inputIsCurrent() ||
        _expired ||
        !editor.mounted ||
        !identical(editor, _key.currentState) ||
        ModalRoute.of(editor.context)?.isCurrent != true ||
        editor.isSubEditorOpen ||
        editor.isSubEditorClosing ||
        _layoutEpoch != epoch) {
      throw StateError('Image layout changed');
    }
  }

  Future<void> _finish() async {
    final editor = _key.currentState;
    if (editor == null || !_ready(editor)) return;
    final epoch = _layoutEpoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      editor.layerInteractionManager.clearSelectedLayers();
      await WidgetsBinding.instance.endOfFrame;
      _checkSurface(editor, epoch);
      await editor.decodeImage();
      await WidgetsBinding.instance.endOfFrame;
      _checkSurface(editor, epoch);
      _capturing = true;
      final bytes = await editor.captureEditorImage();
      _checkSurface(editor, epoch);
      final output = await EditorImageCodec.finish(
        bytes,
        EditorOutputFormat.png,
      );
      _checkSurface(editor, epoch);
      if (!mounted) return;
      Navigator.of(context).pop(output.bytes);
    } catch (error) {
      if (mounted && !_expired) setState(() => _error = error);
    } finally {
      _capturing = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void didChangeMetrics() {
    _layoutEpoch++;
    final view = View.of(context);
    if (_decodedViewport != view.physicalSize / view.devicePixelRatio) {
      _decoded = false;
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.resumed) {
      return;
    }
    _expire();
  }

  @override
  void dispose() {
    widget.inputChanges.removeListener(_inputChanged);
    WidgetsBinding.instance.removeObserver(this);
    _touchChanges.dispose();
    super.dispose();
  }

  void _inputChanged() {
    if (!widget.inputIsCurrent()) _expire();
  }

  void _expire() {
    if (!mounted || _expired) return;
    setState(() {
      _expired = true;
      _decoded = false;
    });
    // The sub-editor is a separate Navigator route. Updating only this parent
    // would leave its old pixels and enabled-looking controls on screen.
    _touchChanges.value++;
  }

  ReactiveAppbar _appBar(ProImageEditorState editor, Stream<void> stream) =>
      ReactiveAppbar(
        stream: stream,
        builder: (_) => AppBar(
          title: Text(ht('hImageSearchCrop')),
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: ht('hImageEditorRootCancel'),
            onPressed: _busy ? null : editor.closeEditor,
          ),
          actions: [
            IconButton(
              key: const ValueKey('image-search-crop-apply'),
              tooltip: ht('hImageEditorRootDone'),
              icon: const Icon(Icons.check),
              onPressed: _ready(editor) ? _finish : null,
            ),
          ],
        ),
      );

  ReactiveWidget _tools(
    ProImageEditorState editor,
    Stream<void> stream,
    Key key,
  ) => ReactiveWidget(
    key: key,
    stream: stream,
    builder: (_) => Material(
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              TextButton.icon(
                onPressed: _busy || _expired
                    ? null
                    : editor.openCropRotateEditor,
                icon: const Icon(Icons.crop_rotate),
                label: Text(ht('hImageSearchCrop')),
              ),
              IconButton(
                tooltip: ht('hImageEditorRootUndo'),
                icon: const Icon(Icons.undo),
                onPressed: !_busy && editor.stateManager.canUndo
                    ? () {
                        editor.undoAction();
                        if (editor.stateManager.transformConfigs.isEmpty) {
                          _committedAspectRatio = null;
                          _selectedAspectRatio = null;
                        }
                      }
                    : null,
              ),
              IconButton(
                tooltip: ht('hImageEditorRootRedo'),
                icon: const Icon(Icons.redo),
                onPressed: !_busy && editor.stateManager.canRedo
                    ? editor.redoAction
                    : null,
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    if (_expired) {
      return Scaffold(
        appBar: AppBar(title: Text(ht('hImageSearchCrop'))),
        body: Center(child: Text(ht('hImageSearchExpired'))),
      );
    }
    final configs = imageEditorConfigs(
      theme: Theme.of(context),
      pixelRatio: _captureRatio,
      appBar: _appBar,
    );
    return PopScope(
      canPop: !_busy,
      child: Stack(
        children: [
          ProImageEditor.memory(
            widget.pixels,
            key: _key,
            configs: configs.copyWith(
              cropRotateEditor: configs.cropRotateEditor.copyWith(
                enableKeepAspectRatioOnRotate: false,
                // Match the clockwise arrow presented by the shared toolbar.
                rotateDirection: RotateDirection.right,
                // SDK keyboard pan/zoom loops expose no completion signal.
                // This mobile crop surface uses the guarded visible controls.
                enableKeyboardShortcuts: false,
                enableDoubleTap: false,
                // The SDK's fixed-ratio rebound runs an unobservable async
                // tween. Commit its final geometry in the pointer-up event;
                // ordinary pinch/drag and controller-driven rotation remain.
                cropDragAnimationDuration: Duration.zero,
                aspectRatios:
                    widget.profile?.toAspectRatioItems() ??
                    configs.cropRotateEditor.aspectRatios,
                widgets: CropRotateEditorWidgets(
                  appBar: _cropBar,
                  bottomBar: _cropTools,
                  bodyItems: _cropBody,
                ),
              ),
              mainEditor: MainEditorConfigs(
                tools: const [SubEditorMode.cropRotate],
                widgets: MainEditorWidgets(appBar: _appBar, bottomBar: _tools),
              ),
            ),
            callbacks: ProImageEditorCallbacks(
              onImageEditingComplete: (_) async {},
              cropRotateEditorCallbacks: CropRotateEditorCallbacks(
                onRatioSelected: (ratio) {
                  _selectedAspectRatio = ratio;
                  _touchChanges.value++;
                },
                onReset: () {
                  _selectedAspectRatio = null;
                  _touchChanges.value++;
                },
                onDone: () {
                  _committedAspectRatio = _selectedAspectRatio;
                },
              ),
              onCloseEditor: (mode) {
                if (!mounted || _busy) return;
                if (mode == EditorMode.cropRotate) {
                  final crop = _activeCrop;
                  if (crop != null) _cancelCrop(crop);
                  return;
                }
                Navigator.of(context).pop();
              },
              mainEditorCallbacks: MainEditorCallbacks(
                onOpenSubEditor: (_) {
                  _layoutEpoch++;
                  final isEmpty =
                      _key
                          .currentState
                          ?.stateManager
                          .transformConfigs
                          .isEmpty ??
                      true;
                  if (isEmpty) _committedAspectRatio = null;
                  _clearCrop();
                },
                onStartCloseSubEditor: (_) {
                  _layoutEpoch++;
                  _clearCrop();
                },
                onImageDecoded: () {
                  if (!mounted) return;
                  final view = View.of(context);
                  _decodedViewport = view.physicalSize / view.devicePixelRatio;
                  _decoded = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    setState(() {});
                    if (widget.autoOpenCrop && !_autoOpenedCrop) {
                      final editor = _key.currentState;
                      if (editor != null && _ready(editor)) {
                        _autoOpenedCrop = true;
                        editor.openCropRotateEditor();
                      }
                    }
                  });
                },
              ),
            ),
          ),
          if (widget.handoff != null)
            Positioned.fill(
              child: IgnorePointer(
                child: widget.handoff!.frame(
                  context,
                  fit: BoxFit.contain,
                  show: !_decoded,
                ),
              ),
            ),
          if (_busy)
            const Positioned.fill(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(child: CircularProgressIndicator()),
              ),
            ),
          if (_error != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 90,
              child: Material(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(ht('hImageEditorLayoutChanged')),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
