import '../../shared/widgets/wow_containers.dart';
import '../../core/haptics.dart';
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_toast.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../source_host/gallery_preview_origin.dart';
import 'editor_configs.dart';
import 'editor_capture_geometry.dart';
import 'editor_filters.dart';
import 'editor_image_policy.dart';
import 'editor_output_artifact.dart';
import 'editor_proof_optics.dart';
import 'editor_proof_stage.dart';
import 'editor_tone.dart';
import 'source_image_editor_session.dart';

/// A route-local editor. The viewer stays mounted at its exact page/position.
class SourceImageEditorScreen extends StatefulWidget {
  const SourceImageEditorScreen(
    this.registry,
    this.work,
    this.page, {
    this.loadingImage,
    this.handoff,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final int page;
  final ImageProvider? loadingImage;
  final GalleryMediaHandoff? handoff;

  @override
  State<SourceImageEditorScreen> createState() =>
      _SourceImageEditorScreenState();
}

class _SourceImageEditorScreenState extends State<SourceImageEditorScreen>
    with WidgetsBindingObserver {
  final _editorKey = GlobalKey<ProImageEditorState>();
  final _resultMessengerKey = GlobalKey<ScaffoldMessengerState>();
  late SourceImageEditorSession _session;
  EditorPreparedImage? _input, _output;
  EditorImageInfo? _info;
  EditorOutputFormat _format = EditorOutputFormat.png;
  Object? _error;
  bool _busy = true, _preview = false, _expired = false, _decodedReady = false;
  Size? _decodedViewport;
  bool _renderOriginal = false;
  bool _allowUltraHdrSdr = false;
  bool _showOriginal = false;
  bool _proofCompare = false;
  EditorTone _tone = neutralEditorTone;
  Size? _captureSourceSize;
  bool _canUseSmallerCopy = false;
  bool _saveCopyAfterResize = false;
  bool _capturing = false;
  bool _exportError = false;
  int _layoutEpoch = 0;
  ScaffoldMessengerState? _messenger;
  bool _closeFailureReported = false;
  bool _resultFeedbackShown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session = SourceImageEditorSession(
      widget.registry,
      widget.work,
      widget.page,
    );
    unawaited(_prepare());
  }

  Future<void> _prepare({int? longestEdge}) async {
    setState(() {
      _busy = true;
      _error = null;
      _exportError = false;
      _canUseSmallerCopy = false;
    });
    try {
      final info = _info ?? await _session.inspect();
      if (!mounted || _expired) return;
      _info = info;
      if (info.isUltraHdrJpeg && !_allowUltraHdrSdr) return;
      final renderOriginal =
          info.needsResize && info.canRenderOriginal && longestEdge == null;
      if (info.needsResize && !renderOriginal && longestEdge == null) return;
      final input = await _session.prepare(
        longestEdge: renderOriginal ? 2560 : longestEdge,
        allowUltraHdrSdr: _allowUltraHdrSdr,
      );
      if (!mounted || _expired) return;
      setState(() {
        _input = input;
        _renderOriginal = renderOriginal;
      });
    } catch (error) {
      if (mounted && !_expired) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retry() async {
    setState(() => _busy = true);
    try {
      await _session.close();
      if (!mounted || _expired) return;
      _session = SourceImageEditorSession(
        widget.registry,
        widget.work,
        widget.page,
      );
      _closeFailureReported = false;
      _info = null;
      _allowUltraHdrSdr = false;
      await _prepare();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error;
          _busy = false;
        });
      }
    }
  }

  double? _pixelRatio() {
    if (!_decodedReady) return null;
    final state = _editorKey.currentState;
    if (state == null) return null;
    final captureSource = _captureSourceSize;
    if (captureSource != null) {
      final transform = state.stateManager.transformConfigs;
      var crop = transform.isEmpty
          ? captureSource
          : transform.getCropSize(captureSource);
      var aspect = transform.isEmpty
          ? captureSource.aspectRatio
          : transform.cropRect.size.aspectRatio;
      if (transform.is90DegRotated) {
        crop = crop.flipped;
        aspect = 1 / aspect;
      }
      // The capture boundary fits the selected crop inside the viewport. The
      // ratio must follow that crop, not the uncropped high-resolution width.
      return editorCropCapturePixelRatio(
        sourceCrop: crop,
        viewport: state.sizesManager.bodySize,
        displayAspectRatio: aspect,
      );
    }
    final original = state.sizesManager.originalImageSize;
    final decoded = state.sizesManager.decodedImageSize;
    if (original == null || original.width <= 0 || decoded.width <= 0) {
      return null;
    }
    return editorCapturePixelRatio(original.width, decoded.width);
  }

  double? _captureRatio() {
    final ratio = _pixelRatio();
    if (_capturing && ratio == null) {
      throw StateError('Image layout is not ready');
    }
    return ratio;
  }

  bool _canCapture(ProImageEditorState state) =>
      mounted &&
      state.mounted &&
      ModalRoute.of(state.context)?.isCurrent == true &&
      !_busy &&
      !_expired &&
      !_showOriginal &&
      _historyTone(state) == _tone &&
      !state.isSubEditorOpen &&
      !state.isSubEditorClosing &&
      _pixelRatio() != null;

  void _checkCaptureSurface(ProImageEditorState state, int layoutEpoch) {
    // A queued tool event can arrive after capture yields, before the busy
    // overlay receives pointer events. Never let the SDK close that tool route.
    if (!mounted ||
        _expired ||
        !state.mounted ||
        !identical(state, _editorKey.currentState) ||
        ModalRoute.of(state.context)?.isCurrent != true ||
        state.isSubEditorOpen ||
        state.isSubEditorClosing ||
        _layoutEpoch != layoutEpoch) {
      throw const EditorLayoutChanged();
    }
  }

  Future<void> _capture({
    bool saveCopy = false,
    bool openCompare = false,
  }) async {
    final state = _editorKey.currentState;
    if (state == null || !_canCapture(state)) return;
    setState(() {
      _busy = true;
      _error = null;
      _exportError = false;
      _canUseSmallerCopy = false;
      _saveCopyAfterResize = saveCopy;
    });
    final layoutEpoch = _layoutEpoch;
    try {
      state.layerInteractionManager.clearSelectedLayers();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _expired) return;
      _checkCaptureSurface(state, layoutEpoch);
      // The package debounces resize decoding. Refresh against this rendered
      // layout explicitly instead of capturing with its previous viewport ratio.
      await state.decodeImage();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _expired) return;
      _checkCaptureSurface(state, layoutEpoch);
      _capturing = true;
      final bytes = _renderOriginal
          ? await _captureOriginal(state, layoutEpoch)
          : await state.captureEditorImage();
      if (!mounted || _expired) return;
      _checkCaptureSurface(state, layoutEpoch);
      final output = await _session.acceptRendered(bytes);
      if (!mounted || _expired) return;
      _checkCaptureSurface(state, layoutEpoch);
      if (saveCopy) {
        _exportError = true;
        final feedback = await _saveCopy(EditorOutputFormat.png);
        if (!mounted || _expired) return;
        _resultFeedbackShown = false;
        showWowToast(context, feedback, tone: WowToastTone.success);
        // This route owns the confirmed save, so don't re-enter the discard
        // prompt from the editor package when returning to the viewer.
        if (ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop<void>();
        }
        return;
      }
      setState(() {
        _output = output;
        _format = EditorOutputFormat.png;
        _proofCompare = openCompare;
        _preview = true;
      });
    } catch (error) {
      if (mounted && !_expired) {
        setState(() {
          _error = error;
          _canUseSmallerCopy =
              _renderOriginal &&
              !_exportError &&
              error is! PluginExecutionException &&
              error is! EditorLayoutChanged;
        });
      }
    } finally {
      _capturing = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List> _captureOriginal(
    ProImageEditorState state,
    int layoutEpoch,
  ) async {
    final preview = _input!;
    final workingImage = state.editorImage ?? EditorImage.memory(preview.bytes);
    final original = await _session.prepareExportSource();
    _checkCaptureSurface(state, layoutEpoch);
    final adjusted = await EditorToneRenderer.apply(original.bytes, _tone);
    _checkCaptureSurface(state, layoutEpoch);
    final exportImage = EditorImage.memory(adjusted);
    final provider = exportImage.toImageProvider();
    Object? decodeFailure;
    try {
      if (!state.mounted) throw const EditorLayoutChanged();
      await precacheImage(
        provider,
        state.context,
        onError: (error, _) => decodeFailure = error,
      );
      if (decodeFailure != null) throw decodeFailure!;
      _checkCaptureSurface(state, layoutEpoch);
      // Decode the real source while keeping the SDK crop and layers intact.
      _captureSourceSize = Size(
        original.width.toDouble(),
        original.height.toDouble(),
      );
      await state.updateBackgroundImage(exportImage, updateHistory: false);
      await WidgetsBinding.instance.endOfFrame;
      _checkCaptureSurface(state, layoutEpoch);
      return await state.captureEditorImage();
    } finally {
      final sourceWasSwapped = _captureSourceSize != null;
      _captureSourceSize = null;
      try {
        if (sourceWasSwapped && mounted && state.mounted && !_expired) {
          await state.updateBackgroundImage(workingImage, updateHistory: false);
        }
      } finally {
        await provider.evict();
      }
    }
  }

  EditorTone _historyTone(ProImageEditorState editor) {
    final meta = editor.stateManager.activeMeta;
    return (
      highlights: (meta['highlights'] as num?)?.toDouble() ?? 0,
      shadows: (meta['shadows'] as num?)?.toDouble() ?? 0,
    );
  }

  Future<void> _openFilters(ProImageEditorState editor) async {
    if (_busy ||
        _expired ||
        !editor.mounted ||
        editor.isSubEditorOpen ||
        editor.isSubEditorClosing ||
        ModalRoute.of(editor.context)?.isCurrent != true) {
      return;
    }
    try {
      await openEditorFilters(editor, canCommit: () => mounted && !_expired);
    } catch (error) {
      if (mounted && !_expired) setState(() => _error = error);
    }
  }

  Future<void> _openTone(ProImageEditorState editor) async {
    if (_busy || _expired || !editor.mounted) return;
    setState(() => _busy = true);
    ui.Image? preview;
    ui.FragmentShader? shader;
    var transferred = false;
    try {
      preview = await EditorToneRenderer.decode(_input!.bytes);
      shader = (await EditorToneRenderer.program).fragmentShader();
      if (!mounted || _expired || !editor.mounted) return;
      setState(() => _busy = false);
      final selection = await showWowActionSheet<List<EditorTone>>(
        context: context,
        showDragHandle: false,
        bottomOnly: true,
        maxWidth: 640,
        builder: (_) {
          transferred = true;
          return EditorToneSheet(
            image: preview!,
            shader: shader!,
            initialTone: _tone,
          );
        },
      );
      if (selection != null &&
          selection.isNotEmpty &&
          mounted &&
          !_expired &&
          editor.mounted) {
        await _applyTone(editor, selection.last, history: selection);
      }
    } catch (error) {
      if (mounted && !_expired) setState(() => _error = error);
    } finally {
      if (!transferred) {
        shader?.dispose();
        preview?.dispose();
      }
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  void _restoreToneFromHistory() {
    final editor = _editorKey.currentState;
    if (editor != null && !_busy && !_expired) {
      unawaited(_applyTone(editor, _historyTone(editor)));
    }
  }

  Future<void> _applyTone(
    ProImageEditorState editor,
    EditorTone tone, {
    List<EditorTone> history = const [],
  }) async {
    if (tone == _tone && history.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await EditorToneRenderer.apply(_input!.bytes, tone);
      if (!mounted || _expired || !editor.mounted) return;
      await editor.updateBackgroundImage(
        EditorImage.memory(bytes),
        updateHistory: false,
      );
      if (!mounted || _expired || !editor.mounted) return;
      for (final step in history) {
        editor.addHistory(
          meta: {
            ...editor.stateManager.activeMeta,
            'highlights': step.highlights,
            'shadows': step.shadows,
          },
          blockCaptureScreenshot: true,
        );
      }
      _tone = tone;
    } catch (error) {
      if (mounted && !_expired) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selectFormat(EditorOutputFormat? format) async {
    if (format == null || _busy || _expired) return;
    setState(() {
      _busy = true;
      _error = null;
      _exportError = false;
    });
    try {
      final output = await _session.outputFor(format);
      if (mounted && !_expired) {
        setState(() {
          _output = output;
          _format = format;
        });
      }
    } catch (error) {
      if (mounted && !_expired) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _saveCopy(EditorOutputFormat format) async {
    final result = await _session.save(format);
    return ht(
      result.cleanupWarning ? 'hImageEditorSavedCleanup' : 'hImageEditorSaved',
    );
  }

  Future<void> _export({required bool share}) async {
    if (_busy || _expired) return;
    setState(() {
      _busy = true;
      _error = null;
      _exportError = true;
    });
    try {
      String feedback;
      if (share) {
        await _session.share(_format);
        feedback = ht('hImageEditorShared');
      } else {
        feedback = await _saveCopy(_format);
      }
      if (mounted && !_expired) {
        _resultFeedbackShown = true;
        showWowToast(context, feedback, tone: WowToastTone.success);
      }
    } catch (error) {
      if (mounted && !_expired) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void didChangeMetrics() {
    _layoutEpoch++;
    if (!mounted) return;
    final view = View.of(context);
    final viewport = view.physicalSize / view.devicePixelRatio;
    if (_input != null && !_expired) {
      // Compare to the successful decode, not an intermediate notification:
      // metrics may coalesce without laying out an intermediate viewport.
      // Capture separately refreshes the actual body layout before generation.
      setState(() {
        _decodedReady = _decodedViewport == viewport;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused || _expired) return;
    // A handed-off independent share copy is not revocable here. End this
    // source-bound edit and prohibit any further export after returning.
    setState(() {
      _expired = true;
      _input = _output = null;
    });
    // The filter route owns an SDK preview of the working image. Remove it
    // before the SDK's main editor is disposed by the expired screen rebuild.
    final filterContext = _editorKey.currentState?.filterEditor.currentContext;
    if (filterContext != null) {
      final filterRoute = ModalRoute.of(filterContext);
      if (filterRoute != null && filterRoute.isActive) {
        filterRoute.navigator?.removeRoute(filterRoute);
      }
    }
    unawaited(_closeSession());
  }

  Future<void> _closeSession() async {
    try {
      await _session.close();
    } catch (error, stack) {
      if (_closeFailureReported) return;
      _closeFailureReported = true;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'media_editor',
          context: ErrorDescription('while cleaning an owned editor copy'),
        ),
      );
      if (mounted) {
        setState(() => _error = error);
      } else {
        final messenger = _messenger;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (messenger != null && messenger.mounted) {
            showWowToast(
              messenger.context,
              ht('hImageEditorCleanupFailed'),
              tone: WowToastTone.error,
            );
          }
        });
      }
    }
  }

  @override
  void dispose() {
    if (_resultFeedbackShown) {
      hideWowToast();
    }
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_closeSession());
    super.dispose();
  }

  ReactiveAppbar _appBar(ProImageEditorState editor, Stream<void> stream) =>
      ReactiveAppbar(
        stream: stream,
        builder: (context) {
          final c = EditorOptics(context);
          final canCapture = _canCapture(editor);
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
              icon: Icons.close_rounded,
              onPressed: _busy ? null : editor.closeEditor,
            ),
            actions: [
              IconButton(
                tooltip: ht('hImageEditorRootUndo'),
                onPressed: !_busy && editor.stateManager.canUndo
                    ? () {
                        unawaited(WowHaptics.selectionClick());
                        editor.undoAction();
                      }
                    : null,
                icon: Icon(
                  Icons.undo_rounded,
                  size: 21,
                  color: !_busy && editor.stateManager.canUndo
                      ? c.ink
                      : c.muted.withValues(alpha: 0.35),
                ),
              ),
              IconButton(
                tooltip: ht('hImageEditorRootRedo'),
                onPressed: !_busy && editor.stateManager.canRedo
                    ? () {
                        unawaited(WowHaptics.selectionClick());
                        editor.redoAction();
                      }
                    : null,
                icon: Icon(
                  Icons.redo_rounded,
                  size: 21,
                  color: !_busy && editor.stateManager.canRedo
                      ? c.ink
                      : c.muted.withValues(alpha: 0.35),
                ),
              ),
              Tooltip(
                message: ht('hImageEditorSplitCompare'),
                triggerMode: TooltipTriggerMode.manual,
                child: GestureDetector(
                  excludeFromSemantics: true,
                  onLongPressStart: _busy
                      ? null
                      : (_) {
                          unawaited(WowHaptics.selectionClick());
                          _setCompare(true);
                        },
                  onLongPressEnd: _busy ? null : (_) => _setCompare(false),
                  onLongPressCancel: _busy ? null : () => _setCompare(false),
                  child: editorHeaderCircleButton(
                    key: const ValueKey('editor-split-compare'),
                    context: context,
                    // The manual Tooltip above supplies the accessible label.
                    // An IconButton tooltip would consume this long press.
                    tooltip: null,
                    icon: _showOriginal
                        ? Icons.compare_rounded
                        : Icons.compare_outlined,
                    selected: _showOriginal,
                    onPressed: canCapture
                        ? () => unawaited(_capture(openCompare: true))
                        : null,
                  ),
                ),
              ),
              editorHeaderCircleButton(
                key: const ValueKey('editor-finish'),
                context: context,
                tooltip: ht('hImageEditorProofPreview'),
                icon: Icons.visibility_outlined,
                onPressed: canCapture
                    ? () => unawaited(_capture(openCompare: false))
                    : null,
              ),
              editorHeaderPrimaryCapsule(
                key: const ValueKey('editor-save-copy'),
                context: context,
                label: ht('hImageEditorSaveShort'),
                tooltip: ht('hImageEditorSaveCopy'),
                icon: Icons.check_rounded,
                onPressed: canCapture
                    ? () => unawaited(_capture(saveCopy: true))
                    : null,
              ),
            ],
          );
        },
      );

  void _setCompare(bool show) {
    if (!_busy && !_expired && _showOriginal != show) {
      setState(() => _showOriginal = show);
    }
  }

  double? _wallpaperRatio() {
    // Use the full display in portrait orientation. Insets, multi-window, and
    // rotating the editor do not change the wallpaper composition preset.
    final display = View.of(context).display.size;
    return display.isEmpty ? null : display.shortestSide / display.longestSide;
  }

  // Rebuild this Widget with the same key so host busy/ready/locale changes
  // update its custom app bar while preserving the package's edit history.
  Widget _buildEditor() => ProImageEditor.memory(
    _input!.bytes,
    key: _editorKey,
    configs: imageEditorConfigs(
      theme: Theme.of(context),
      pixelRatio: _captureRatio,
      appBar: _appBar,
      onTone: _openTone,
      onFilters: _openFilters,
      hasTone: _tone != neutralEditorTone,
      enablePerspective: true,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      wallpaperAspectRatio: _wallpaperRatio(),
      tokens: WowDesignTokens.of(context),
      // This wrapper is outside the recorded canvas. Comparing never changes
      // edit history or contributes pixels to an export.
      wrapBody: (_, _, canvas) => Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(ignoring: _showOriginal, child: canvas),
          if (widget.handoff != null || widget.loadingImage != null)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _decodedReady ? 0.0 : 1.0,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  curve: Curves.easeOut,
                  child: widget.handoff != null
                      ? widget.handoff!.frame(context, show: true)
                      : Image(
                          image: widget.loadingImage!,
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                          excludeFromSemantics: true,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                ),
              ),
            ),
          if (_showOriginal) ...[
            ColoredBox(
              color: WowDesignTokens.of(context).canvas,
              child: Image.memory(
                _input!.bytes,
                key: const ValueKey('editor-original-image'),
                fit: BoxFit.contain,
                semanticLabel: ht('hImageEditorCompareOriginal'),
              ),
            ),
            Positioned(
              top: 12,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    key: const ValueKey('editor-original-badge'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xCC121418),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                    ),
                    child: Text(
                      ht('hImageEditorCompareOriginal'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    ),
    callbacks: ProImageEditorCallbacks(
      // Completion is driven by the host's awaited capture action so failures
      // remain visible/retryable instead of escaping a void async package hook.
      onImageEditingComplete: (_) async {},
      onCloseEditor: (mode) {
        if (mounted && !_busy && mode != EditorMode.main) {
          _editorKey.currentState?.closeSubEditor();
          return;
        }
        // The package already obtained discard confirmation. maybePop would
        // re-enter its dirty PopScope and ask the same question indefinitely.
        if (mounted && !_busy && Navigator.of(context).canPop()) {
          Navigator.of(context).pop<void>();
        }
      },
      mainEditorCallbacks: MainEditorCallbacks(
        onUndo: _restoreToneFromHistory,
        onRedo: _restoreToneFromHistory,
        onOpenSubEditor: (_) {
          _layoutEpoch++;
          _setCompare(false);
        },
        onStartCloseSubEditor: (_) => _layoutEpoch++,
        onImageDecoded: () {
          if (!mounted) return;
          final view = View.of(context);
          _decodedViewport = view.physicalSize / view.devicePixelRatio;
          _decodedReady = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() {});
          });
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    if (_expired) {
      return _hostPage([
        Text(ht('hImageEditorExpired')),
        if (_error != null) Text(_errorText(_error!, exporting: _exportError)),
      ]);
    }
    // Mount the real editor as soon as input bytes are ready (even while the
    // route flight is still running) so decode finishes in parallel with zero
    // loading flash or abrupt AppBar swap.
    return _input == null && _busy
        ? _loadingPage(context)
        : _editorPage(context);
  }

  Widget _loadingPage(BuildContext context) {
    final c = EditorOptics(context);
    return Scaffold(
      backgroundColor: c.bed,
      appBar: AppBar(
        backgroundColor: c.bed,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        toolbarHeight: kToolbarHeight,
        shape: Border(bottom: BorderSide(color: c.edge, width: 0.6)),
        leadingWidth: 56,
        leading: editorHeaderCircleButton(
          context: context,
          tooltip: ht('hImageEditorRootCancel'),
          icon: Icons.close_rounded,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: kToolbarHeight),
          child: SizedBox.expand(
            child:
                widget.handoff?.frame(context) ??
                (widget.loadingImage == null
                    ? const SizedBox.shrink()
                    : Image(
                        image: widget.loadingImage!,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      )),
          ),
        ),
      ),
    );
  }

  Widget _editorPage(BuildContext context) {
    if (_input == null) {
      final confirmSdr = _info?.isUltraHdrJpeg == true && !_allowUltraHdrSdr;
      return _hostPage([
        Text(ht('hImageEditorLimits')),
        const SizedBox(height: 16),
        if (!_busy && confirmSdr) ...[
          Text(ht('hImageEditorUltraHdrBody')),
          FilledButton(
            onPressed: () {
              _allowUltraHdrSdr = true;
              unawaited(_prepare());
            },
            child: Text(ht('hImageEditorUltraHdrEditSdr')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(ht('hImageEditorRootCancel')),
          ),
        ],
        if (!_busy &&
            !confirmSdr &&
            _info?.needsResize == true &&
            _error == null) ...[
          Text(
            ht('hImageEditorResizeTitle'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(ht('hImageEditorResizeBody')),
          for (final edge in [2560, 2048])
            FilledButton.tonal(
              onPressed: () => _prepare(longestEdge: edge),
              child: Text(ht('hImageEditorResize$edge')),
            ),
        ],
        if (_error != null) ...[
          Text(_errorText(_error!, exporting: _exportError)),
          TextButton(
            onPressed: _busy ? null : _retry,
            child: Text(ht('hImageEditorRetry')),
          ),
        ],
      ]);
    }
    return PopScope(
      canPop: !_busy,
      child: Stack(
        children: [
          IndexedStack(
            index: _preview ? 1 : 0,
            children: [_buildEditor(), _resultPage()],
          ),
          if (_busy)
            Positioned.fill(
              child: ColoredBox(
                color: WowDesignTokens.of(context).scrim,
                child: Center(
                  child: Semantics(
                    label: ht('hImageEditorBusy'),
                    child: const CircularProgressIndicator(),
                  ),
                ),
              ),
            ),
          if (_error != null && !_preview)
            Positioned(
              left: 16,
              right: 16,
              bottom: 96,
              child: Material(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_errorText(_error!, exporting: _exportError)),
                      if (_renderOriginal && _canUseSmallerCopy)
                        TextButton(
                          onPressed: () {
                            setState(() => _renderOriginal = false);
                            unawaited(_capture(saveCopy: _saveCopyAfterResize));
                          },
                          child: Text(ht('hImageEditorUsePreviewSize')),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _hostPage(List<Widget> children) => Scaffold(
    appBar: AppBar(title: Text(ht('hImageEditorTitle'))),
    body: SafeArea(
      child: ListView(padding: const EdgeInsets.all(20), children: children),
    ),
  );

  Widget _resultPage() {
    final output = _output;
    final input = _input;
    if (output == null || input == null) return const SizedBox.shrink();
    // The IndexedStack also retains the SDK's sibling Scaffold. Export
    // feedback belongs only to this result, never both Scaffolds in one route.
    return ScaffoldMessenger(
      key: _resultMessengerKey,
      child: EditorProofStage(
        originalBytes: input.bytes,
        originalWidth: input.width,
        originalHeight: input.height,
        output: output,
        format: _format,
        initialCompare: _proofCompare,
        busy: _busy,
        errorText: _error == null
            ? null
            : _errorText(_error!, exporting: _exportError),
        onBack: () => setState(() {
          _preview = false;
          _error = null;
        }),
        onSelectFormat: (format) => unawaited(_selectFormat(format)),
        onSave: () => unawaited(_export(share: false)),
        onShare: () => unawaited(_export(share: true)),
      ),
    );
  }
}

class EditorLayoutChanged implements Exception {
  const EditorLayoutChanged();
}

String _errorText(Object error, {bool exporting = false}) {
  if (error is EditorCompletedExportCleanup) {
    return ht('hImageEditorCleanupFailed');
  }
  if (error is EditorLayoutChanged) return ht('hImageEditorLayoutChanged');
  if (error is PluginExecutionException &&
      const {
        'auth_changed',
        'instance_changed',
        'cancelled',
        'permission',
        'disposed',
      }.contains(error.code)) {
    return ht('hImageEditorAccessChanged');
  }
  if (error is EditorExportFailure && error.resultMayExist) {
    return ht('hImageEditorRollbackFailed');
  }
  if (error is EditorArtifactFailure) {
    final original = error.original;
    if (original is EditorExportFailure && original.resultMayExist) {
      return ht('hImageEditorRollbackFailed');
    }
    return ht('hImageEditorCleanupFailed');
  }
  if (error is EditorImageException) {
    return ht(switch (error.problem) {
      EditorImageProblem.invalid => 'hImageEditorInvalid',
      EditorImageProblem.format => 'hImageEditorUnsupported',
      EditorImageProblem.animated => 'hImageEditorAnimated',
      EditorImageProblem.colorProfile => 'hImageEditorColorProfile',
      EditorImageProblem.precision => 'hImageEditorPrecision',
      EditorImageProblem.inputBytes => 'hImageEditorInputBytes',
      EditorImageProblem.inputPixels => 'hImageEditorInputPixels',
      EditorImageProblem.resizeRequired => 'hImageEditorResizeBody',
      EditorImageProblem.outputSize => 'hImageEditorOutputSize',
    });
  }
  return ht(
    exporting ? 'hImageEditorExportFailed' : 'hImageEditorPreparingFailed',
  );
}
