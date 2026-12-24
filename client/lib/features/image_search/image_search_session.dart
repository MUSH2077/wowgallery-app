import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_instance_directory.dart';
import '../../plugins/source_registry.dart';

/// Owns the exact page and quality captured when the user opens this route.
/// A review keeps one working-copy consumer alive; only submit can upload.
class ImageSearchSession extends ChangeNotifier {
  ImageSearchSession(
    this.registry,
    SourceWork work, {
    required this.page,
    required this.quality,
    this.purpose = ImageSearchReviewPurpose.search,
  }) : work = work,
       _input = MediaWorkSession(
         registry,
         work,
         asset: AssetRef(
           work.ref,
           '${work.assets[page]['id']}',
           quality: quality,
         ),
         page: page,
         purpose: MediaWorkPurpose.imageSearch,
         maxBytes: 32 * 1024 * 1024,
         totalBytes: 72 * 1024 * 1024,
       );

  ImageSearchSession.selectedImage(
    this.registry,
    SelectedImageSearchInput input, {
    this.purpose = ImageSearchReviewPurpose.search,
  }) : work = null,
       page = 0,
       quality = 'selected',
       _input = MediaWorkSession.selectedImage(registry, input);

  final SourceRegistry registry;
  final SourceWork? work;
  final int page;
  final String quality;
  final ImageSearchReviewPurpose purpose;
  ImageSearchController? _controller;
  ImageSearchSelection? _selection;
  SourceImageSearchDescription? _sharedLimits;
  Uint8List? _preview, _crop, _sourceBytes;
  final MediaWorkSession _input;
  String? _inputFailure;
  Completer<void>? _release;
  Future<void>? _running, _changing, _closing;
  bool _closed = false, _disposed = false, _preparing = false;
  bool _externalSuspended = false;
  bool _consumersSettled = false;
  Object? _error;

  ImageSearchController? get controller => _controller;
  ImageSearchSelection? get selection => _selection;
  SourceImageSearchDescription? get sharedLimits => _sharedLimits;
  Uint8List? get preview => _preview;
  bool get hasCrop => _crop != null;
  bool get preparing => _preparing;
  bool get closed => _closed;
  bool get inputValid => !_closed && _inputFailure == null;
  Object? get error => _error;

  void _publish() {
    if (!_closed && !_disposed) notifyListeners();
  }

  void _check() {
    if (_externalSuspended) throw StateError('Image search is suspended');
    if (_inputFailure case final code?) {
      throw PluginExecutionException('Image input expired', code: code);
    }
    if (_closed) {
      throw const PluginExecutionException(
        'Image search closed',
        code: 'cancelled',
      );
    }
  }

  void _controllerChanged() {
    final code = _controller?.inputErrorCode;
    if (code != null) {
      _inputFailure = code;
      _selection = null;
      _preview = null;
      _sourceBytes = _crop = null;
      _error = PluginExecutionException(
        'Image search input expired',
        code: code,
      );
      final release = _release;
      if (release != null && !release.isCompleted) release.complete();
    }
    _publish();
  }

  /// Replacing recipients first settles the previous controller and its real
  /// consumers. No derived image is rewritten while a service can still read it.
  Future<void> prepare(List<String> recipients, {Uint8List? croppedPixels}) {
    _check();
    if (_changing != null) throw StateError('Image preparation is busy');
    final ids = List<String>.unmodifiable(recipients);
    if (ids.isEmpty || ids.length > 8 || ids.toSet().length != ids.length) {
      throw ArgumentError('Select one to eight distinct services');
    }
    final done = Completer<void>();
    final operation = _changing = done.future;
    unawaited(() async {
      try {
        await _prepare(ids, croppedPixels);
        done.complete();
      } catch (error, stack) {
        done.completeError(error, stack);
      } finally {
        if (identical(_changing, operation)) _changing = null;
      }
    }());
    return operation;
  }

  Future<void> _prepare(List<String> ids, Uint8List? croppedPixels) async {
    _preparing = true;
    _error = null;
    _selection = null;
    _preview = null;
    _publish();
    try {
      await _stop();
      _check();
      final declarations = <SourceImageSearchDescription>[];
      for (final id in ids) {
        final instance = registry.store.find(id);
        final source = await registry.package(instance.pluginId);
        _check();
        SourceInstanceDirectory.requireBinding(source.manifest, instance);
        if (source.manifest.role != SourcePluginRole.imageSearch ||
            !instance.enabled) {
          throw const PluginExecutionException(
            'Service unavailable',
            code: 'role_operation',
          );
        }
        final description = await registry.describe(instance);
        _check();
        final limits = description.imageSearch;
        if (limits == null) {
          throw const PluginExecutionException(
            'Service unavailable',
            code: 'role_operation',
          );
        }
        declarations.add(limits);
      }
      final limits = sharedImageSearchLimits(declarations);
      _sharedLimits = limits;
      if (croppedPixels != null) {
        if (croppedPixels.length > 32 * 1024 * 1024) {
          throw const PluginExecutionException(
            'Image too large',
            code: 'input_limits',
          );
        }
        _crop = Uint8List.fromList(croppedPixels);
      }
      // The route keeps its original source/account/activation authority even
      // while a crop screen or service settings cover the review.
      final input = _input;
      final release = _release = Completer<void>();
      final ready = Completer<void>();
      // Observe the pipeline immediately: a source revocation can fail it after
      // the review was displayed, while no UI Future is awaiting preparation.
      _running = (() async {
        try {
          await input.use((file, _, cancellation) async {
            _sourceBytes ??= await file.readAsBytes();
            _check();
            await file.writeAsBytes(_crop ?? _sourceBytes!, flush: true);
            _check();
            final receipt = await registry.prepareImageSearchImage(
              input,
              limits,
            );
            _check();
            final pixels = await file.readAsBytes();
            if (cancellation.isCancelled) _checkCancelled();
            _check();
            await ImageSearchController.run(registry, input, receipt, (
              controller,
            ) async {
              _controller = controller;
              controller.addListener(_controllerChanged);
              try {
                late final ImageSearchSelection selected;
                try {
                  selected = await controller.select(ids);
                } catch (error, stack) {
                  // Receiver failure must not escape the media consumer and
                  // revoke a still-authorized local/source image.
                  controller.verifyCurrentInput();
                  _error = error;
                  if (!ready.isCompleted) ready.completeError(error, stack);
                  return;
                }
                _check();
                _selection = selected;
                _preview = pixels.asUnmodifiableView();
                _preparing = false;
                ready.complete();
                _publish();
                await release.future;
              } finally {
                controller.removeListener(_controllerChanged);
              }
            }, purpose: purpose);
          });
        } catch (error, stack) {
          _inputFailure ??= error is PluginExecutionException
              ? error.code
              : 'image_input';
          _sourceBytes = _crop = null;
          if (!ready.isCompleted) {
            ready.completeError(error, stack);
          } else if (!_closed && !release.isCompleted) {
            _error = error;
            _selection = null;
            _preview = null;
            _publish();
          }
        } finally {
          if (_inputFailure != null) await input.close();
        }
      })();
      unawaited(
        _running!.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            if (!ready.isCompleted) ready.completeError(error, stack);
            if (!_closed && !release.isCompleted) {
              _error = error;
              _selection = null;
              _preview = null;
              _publish();
            }
          },
        ),
      );
      await ready.future;
    } catch (error) {
      if (!_closed) _error = error;
      rethrow;
    } finally {
      _preparing = false;
      _publish();
    }
  }

  static Never _checkCancelled() => throw const PluginExecutionException(
    'Image search cancelled',
    code: 'cancelled',
  );

  Future<void> submit() {
    _check();
    final selected = _selection;
    final current = _controller;
    if (_preparing || selected == null || current == null) {
      throw StateError('Review the image and recipients first');
    }
    return current.submit(selected);
  }

  Future<void> resetCrop(List<String> recipients) {
    _check();
    if (_changing != null) throw StateError('Image preparation is busy');
    _crop = null;
    return prepare(recipients);
  }

  Future<void> clearReview() async {
    _check();
    if (_changing != null) throw StateError('Image preparation is busy');
    _selection = null;
    _sharedLimits = null;
    _preview = null;
    _publish();
    await _stop();
    _publish();
  }

  Future<void> pauseForExternal() async {
    _check();
    _externalSuspended = true;
    final controller = _controller;
    if (controller != null) {
      await Future.wait([
        controller.pauseThumbnails(),
        for (final group in controller.groups)
          if (const {
            ImageSearchGroupStatus.queued,
            ImageSearchGroupStatus.searching,
            ImageSearchGroupStatus.cancelling,
          }.contains(group.status))
            controller.cancel(group.recipient.instanceId),
      ]);
    }
  }

  Future<void> resumeFromExternal() async {
    try {
      if (_closed) return;
      await _input.revalidate();
      _controller?.verifyCurrentInput();
      _controller?.resumeThumbnails();
    } finally {
      _externalSuspended = false;
      _publish();
    }
  }

  /// Settle uploads without dropping the original input guard while cropping.
  Future<void> pauseForCrop() async {
    _check();
    final current = _controller;
    if (_changing != null || _selection == null || current == null) {
      throw StateError('Review the image first');
    }
    final pending = current.groups
        .where(
          (g) => {
            ImageSearchGroupStatus.queued,
            ImageSearchGroupStatus.searching,
            ImageSearchGroupStatus.cancelling,
          }.contains(g.status),
        )
        .map((g) => g.recipient.instanceId)
        .toList();
    await Future.wait(pending.map(current.cancel));
    _check();
  }

  Future<void> _stop({bool closeInput = false}) async {
    await _controller?.close();
    final release = _release;
    if (release != null && !release.isCompleted) release.complete();
    // Cancels preparation as well. MediaWorkSession.close waits for the actual
    // consumer; the callback above never awaits its own session's close.
    final closingInput = closeInput ? _input.close() : null;
    await _running;
    await closingInput;
    _controller = null;
    _running = null;
    _release = null;
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    await _stop(closeInput: true);
    // A declaration read may still have been in progress when close started.
    try {
      await _changing;
    } catch (_) {
      // The caller receives the original preparation failure; cleanup has
      // already settled the worker and input before releasing the notifier.
    }
    _preview = _crop = _sourceBytes = null;
    _selection = null;
    _sharedLimits = null;
    _consumersSettled = true;
    dispose();
  }

  @override
  void dispose() {
    if (_disposed) return;
    if (!_consumersSettled) {
      unawaited(close());
      return;
    }
    _disposed = true;
    super.dispose();
  }
}

/// One reviewed encoding must satisfy every selected recipient. Incompatible
/// MIME sets require a new explicit selection, never a silent omitted service.
SourceImageSearchDescription sharedImageSearchLimits(
  List<SourceImageSearchDescription> declarations,
) {
  if (declarations.isEmpty) throw ArgumentError('No recipients');
  final mimes = declarations.first.acceptedMimeTypes.toSet();
  var bytes = 8 * 1024 * 1024, width = 2560, height = 2560;
  for (final limits in declarations) {
    mimes.retainAll(limits.acceptedMimeTypes);
    bytes = math.min(bytes, limits.maxBytes);
    width = math.min(width, limits.maxWidth);
    height = math.min(height, limits.maxHeight);
  }
  if (mimes.isEmpty) {
    throw const PluginExecutionException(
      'Incompatible image formats',
      code: 'input_limits',
    );
  }
  return SourceImageSearchDescription.fromJson({
    'acceptedMimeTypes': mimes.toList(),
    'maxBytes': bytes,
    'maxWidth': width,
    'maxHeight': height,
    'uploadTargets': declarations.first.uploadTargets
        .map((t) => t.toJson())
        .toList(),
  });
}
