import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_toast.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import '../source_host/gallery_preview_origin.dart';
import 'editor_configs.dart';
import 'editor_capture_geometry.dart';
import 'editor_filters.dart';
import 'editor_image_policy.dart';
import 'editor_output_artifact.dart';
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
  Timer? _preparationNotice;
  bool _showPreparation = false;
  bool _busy = true, _preview = false, _expired = false, _decodedReady = false;
  Size? _decodedViewport;
  bool _renderOriginal = false;
  bool _allowUltraHdrSdr = false;
  bool _showOriginal = false;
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
      _showPreparation = false;
      _error = null;
      _exportError = false;
      _canUseSmallerCopy = false;
    });
    _preparationNotice?.cancel();
    // A quick decode can finish while the original-image handoff is still
    // moving. Keep the carried image visible without flashing a progress UI.
    _preparationNotice = Timer(const Duration(milliseconds: 450), () {
      if (mounted && !_expired && _input == null) {
        setState(() => _showPreparation = true);
      }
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
      _preparationNotice?.cancel();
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

  Future<void> _capture({bool saveCopy = false}) async {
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
      final selection = await showModalBottomSheet<List<EditorTone>>(
        context: context,
        isScrollControlled: true,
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
    _preparationNotice?.cancel();
    unawaited(_closeSession());
    super.dispose();
  }

  ReactiveAppbar _appBar(ProImageEditorState editor, Stream<void> stream) =>
      ReactiveAppbar(
        stream: stream,
        builder: (context) {
          final theme = Theme.of(context);
          final scheme = theme.colorScheme;
          final tokens = WowDesignTokens.of(context);
          final canCapture = _canCapture(editor);
          return AppBar(
            backgroundColor: tokens.surface,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            shape: Border(bottom: BorderSide(color: tokens.border)),
            leading: IconButton(
              tooltip: ht('hImageEditorRootCancel'),
              onPressed: _busy ? null : editor.closeEditor,
              icon: const Icon(Icons.close_rounded),
            ),
            title: Text(
              ht('hImageEditorTitle'),
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            titleSpacing: 0,
            actions: [
              Tooltip(
                message: ht('hImageEditorCompareOriginal'),
                triggerMode: TooltipTriggerMode.manual,
                child: GestureDetector(
                  excludeFromSemantics: true,
                  onLongPressStart: _busy
                      ? null
                      : (_) {
                          unawaited(HapticFeedback.selectionClick());
                          _setCompare(true);
                        },
                  onLongPressEnd: _busy ? null : (_) => _setCompare(false),
                  child: IconButton(
                    isSelected: _showOriginal,
                    style: _showOriginal
                        ? IconButton.styleFrom(
                            backgroundColor: scheme.primaryContainer,
                            foregroundColor: scheme.onPrimaryContainer,
                          )
                        : null,
                    onPressed: _busy
                        ? null
                        : () {
                            unawaited(HapticFeedback.selectionClick());
                            _setCompare(!_showOriginal);
                          },
                    icon: const Icon(Icons.compare_outlined),
                    selectedIcon: const Icon(Icons.compare_rounded),
                  ),
                ),
              ),
              IconButton(
                tooltip: ht('hImageEditorRootUndo'),
                onPressed: !_busy && editor.stateManager.canUndo
                    ? () {
                        unawaited(HapticFeedback.selectionClick());
                        editor.undoAction();
                      }
                    : null,
                icon: const Icon(Icons.undo_rounded),
              ),
              IconButton(
                tooltip: ht('hImageEditorRootRedo'),
                onPressed: !_busy && editor.stateManager.canRedo
                    ? () {
                        unawaited(HapticFeedback.selectionClick());
                        editor.redoAction();
                      }
                    : null,
                icon: const Icon(Icons.redo_rounded),
              ),
              IconButton(
                key: const ValueKey('editor-finish'),
                tooltip: ht('hImageEditorExportOptions'),
                onPressed: canCapture
                    ? () {
                        unawaited(HapticFeedback.selectionClick());
                        _capture();
                      }
                    : null,
                icon: const Icon(Icons.ios_share_rounded),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: WowPressScale(
                  enabled: canCapture,
                  child: IconButton.filled(
                    key: const ValueKey('editor-save-copy'),
                    tooltip: ht('hImageEditorSaveCopy'),
                    style: IconButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: canCapture
                        ? () {
                            unawaited(HapticFeedback.lightImpact());
                            _capture(saveCopy: true);
                          }
                        : null,
                    icon: const Icon(Icons.check_rounded),
                  ),
                ),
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
          if (widget.handoff != null)
            Positioned.fill(
              child: IgnorePointer(
                child: widget.handoff!.frame(context, show: !_decodedReady),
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
    final handoff = widget.handoff;
    final animation = ModalRoute.of(context)?.animation;
    if (handoff != null && animation != null) {
      final loading = _loadingPage(context);
      return AnimatedBuilder(
        animation: animation,
        child: _input == null && _busy ? loading : _editorPage(context),
        builder: (_, child) =>
            animation.status == AnimationStatus.forward ? loading : child!,
      );
    }
    return _input == null && _busy
        ? _loadingPage(context)
        : _editorPage(context);
  }

  Widget _loadingPage(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(ht('hImageEditorTitle'))),
    body: SafeArea(
      top: false,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: kToolbarHeight),
            child:
                widget.handoff?.frame(context) ??
                (widget.loadingImage == null
                    ? const SizedBox.shrink()
                    : Image(
                        image: widget.loadingImage!,
                        fit: BoxFit.contain,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      )),
          ),
          if (_busy && _showPreparation)
            Align(
              alignment: Alignment.bottomCenter,
              child: CircularProgressIndicator(
                semanticsLabel: ht('hImageEditorPreparing'),
              ),
            ),
        ],
      ),
    ),
  );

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
    if (output == null) return const SizedBox.shrink();
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final previewWidth =
        (MediaQuery.sizeOf(context).width *
                MediaQuery.devicePixelRatioOf(context))
            .ceil()
            .clamp(1, output.width);
    // The IndexedStack also retains the SDK's sibling Scaffold. Export
    // feedback belongs only to this result, never both Scaffolds in one route.
    return ScaffoldMessenger(
      key: _resultMessengerKey,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: ht('hImageEditorContinue'),
            onPressed: _busy
                ? null
                : () => setState(() {
                    _preview = false;
                    _error = null;
                  }),
            icon: const BackButtonIcon(),
          ),
          title: Text(ht('hImageEditorPreview')),
        ),
        body: SafeArea(
          child: ListView(
            key: const ValueKey('editor-result-scroll'),
            padding: const EdgeInsets.all(WowDesignTokens.space16),
            children: [
              Container(
                decoration: BoxDecoration(
                  color: tokens.canvas,
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.cardRadius,
                  ),
                  border: Border.all(color: tokens.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: MediaQuery.sizeOf(context).height * .40,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: _preview ? 1 : 0),
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : WowDesignTokens.fastMotion,
                        curve: WowDesignTokens.standardEasing,
                        builder: (_, opacity, child) =>
                            Opacity(opacity: opacity, child: child),
                        child: RepaintBoundary(
                          child: Image.memory(
                            output.bytes,
                            fit: BoxFit.contain,
                            cacheWidth: previewWidth < output.width
                                ? previewWidth
                                : null,
                            semanticLabel: ht('hImageEditorPreview'),
                          ),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        border: Border(top: BorderSide(color: tokens.border)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.photo_size_select_large_rounded,
                                size: 17,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  ht('hImageEditorDimensions', [
                                    output.width,
                                    output.height,
                                  ]),
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  _format == EditorOutputFormat.png
                                      ? 'PNG'
                                      : 'JPEG',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            ht('hImageEditorPreviewFit'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: WowDesignTokens.space12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.cardRadius,
                  ),
                  border: Border.all(color: tokens.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InputDecorator(
                      decoration: InputDecoration(
                        labelText: ht('hImageEditorFormat'),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<EditorOutputFormat>(
                          value: _format,
                          isExpanded: true,
                          itemHeight: null,
                          items: [
                            for (final format in EditorOutputFormat.values)
                              DropdownMenuItem(
                                value: format,
                                child: Text(
                                  ht(
                                    format == EditorOutputFormat.png
                                        ? 'hImageEditorPng'
                                        : 'hImageEditorJpeg',
                                  ),
                                ),
                              ),
                          ],
                          onChanged: _busy ? null : _selectFormat,
                        ),
                      ),
                    ),
                    const SizedBox(height: WowDesignTokens.space8),
                    Text(
                      ht(
                        _format == EditorOutputFormat.png
                            ? 'hImageEditorPngOutputNote'
                            : 'hImageEditorJpegOutputNote',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: WowDesignTokens.space16),
              if (_error != null)
                Container(
                  margin: const EdgeInsets.only(
                    bottom: WowDesignTokens.space12,
                  ),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _errorText(_error!, exporting: _exportError),
                    style: TextStyle(color: theme.colorScheme.onErrorContainer),
                  ),
                ),
              WowPressScale(
                enabled: !_busy,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _busy
                      ? null
                      : () {
                          unawaited(HapticFeedback.lightImpact());
                          _export(share: false);
                        },
                  icon: const Icon(Icons.save_alt_rounded),
                  label: Text(ht('hImageEditorSave')),
                ),
              ),
              const SizedBox(height: WowDesignTokens.space8),
              WowPressScale(
                enabled: !_busy,
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _busy
                      ? null
                      : () {
                          unawaited(HapticFeedback.selectionClick());
                          _export(share: true);
                        },
                  icon: const Icon(Icons.share_rounded),
                  label: Text(ht('hImageEditorShare')),
                ),
              ),
              const SizedBox(height: WowDesignTokens.space12),
              Container(
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.cardRadius,
                  ),
                  border: Border.all(color: tokens.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  title: Text(
                    ht('hImageEditorExportDetails'),
                    style: theme.textTheme.titleSmall,
                  ),
                  tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                  childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  shape: const Border(),
                  collapsedShape: const Border(),
                  children: [
                    Text(
                      ht('hImageEditorPrivacy'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                    const SizedBox(height: WowDesignTokens.space8),
                    Text(
                      ht('hImageEditorSharingInfo'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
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
