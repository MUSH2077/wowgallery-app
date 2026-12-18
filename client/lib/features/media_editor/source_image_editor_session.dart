import 'package:wowgallery/plugins/source_media_policy.dart';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import 'editor_image_codec.dart';
import 'editor_image_policy.dart';
import 'editor_source_policy.dart';
import 'editor_output_artifact.dart';

/// Route-owned consumer of the existing exact-quality working-copy API.
/// Only sanitized pixels leave this class; no network constructor or download
/// record is involved. Every new external submission rechecks source access.
class SourceImageEditorSession {
  SourceImageEditorSession(
    this.registry,
    SourceWork work,
    this.page, {
    this._channel = const MethodChannel(
      'io.wowgallery.wowgallery/local_storage',
    ),
    Future<ShareResult> Function(ShareParams)? share,
  }) : _item = work.mediaItems[page],
       instanceId = work.instanceId,
       _share = share ?? SharePlus.instance.share,
       _work = MediaWorkSession(
         registry,
         work,
         asset: AssetRef(
           work.ref,
           '${work.assets[page]['id']}',
           quality: 'original',
         ),
         page: page,
         purpose: MediaWorkPurpose.edit,
         allowedKinds: const {'photo', 'document'},
         maxBytes: EditorImagePolicy.maxInputBytes,
         totalBytes: 128 * 1024 * 1024,
       );

  final SourceMediaItem _item;
  final SourceRegistry registry;
  final int page;
  final String instanceId;
  final MediaWorkSession _work;
  final MethodChannel _channel;
  final Future<ShareResult> Function(ShareParams) _share;
  Uint8List? _raw;
  EditorImageInfo? _info;
  EditorPreparedImage? _prepared, _rendered, _lastOutput;
  bool _closed = false, _exporting = false;
  bool _allowUltraHdrSdr = false;
  Future<void>? _closing, _exportSettled;
  Future<void> Function()? _cancelNativeSave;

  bool get closed => _closed;
  EditorPreparedImage? get prepared => _prepared;

  void _checkOpen() {
    if (_closed) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
  }

  static void _checkCancellation(CancelToken token) {
    if (token.isCancelled) {
      throw token.cancelError ??
          const PluginExecutionException('请求已取消', code: 'cancelled');
    }
  }

  Future<EditorImageInfo> inspect() async {
    _checkOpen();
    final context = registry.browseSessionContext(instanceId);
    final instance = registry.store.find(instanceId);
    final source = await registry.package(instance.pluginId);
    _checkOpen();
    if (context != registry.browseSessionContext(instanceId)) {
      throw const PluginExecutionException('来源已变化，请重新打开', code: 'auth_changed');
    }
    // The viewer hides ineligible entries; retain this fallback for direct
    // routes and recheck capability before any original-media acquisition.
    if (!EditorSourcePolicy.allows(source.manifest)) {
      throw const PluginExecutionException(
        '目标来源当前不支持此操作',
        code: 'unsupported',
        messageKey: 'rTargetSourceDoesNotSupportThisAction316',
      );
    }
    final description =
        registry.cachedDescription(instanceId) ??
        await registry.localSpecification(instanceId);
    _checkOpen();
    if (context != registry.browseSessionContext(instanceId) ||
        !SourceMediaPolicy(description).forItem(_item, SourceMediaUse.edit)) {
      throw const PluginExecutionException(
        '目标来源当前不支持此操作',
        code: 'unsupported',
        messageKey: 'rTargetSourceDoesNotSupportThisAction316',
      );
    }
    final value = await _work.use((file, input, token) async {
      final bytes = await file.readAsBytes();
      _checkCancellation(token);
      return (bytes, EditorImagePolicy.inspect(bytes));
    });
    _checkOpen();
    _raw = value.$1;
    return _info = value.$2;
  }

  Future<EditorPreparedImage> prepare({
    int? longestEdge,
    bool allowUltraHdrSdr = false,
  }) async {
    _checkOpen();
    final info = _info ?? await inspect();
    if (longestEdge == null && info.needsResize) {
      throw const EditorImageException(EditorImageProblem.resizeRequired);
    }
    final bytes = _raw;
    if (bytes == null) throw StateError('Input already prepared');
    final result = await _work.use((file, input, token) async {
      final prepared = await EditorImageCodec.prepare(
        bytes,
        longestEdge: longestEdge,
        allowUltraHdrSdr: allowUltraHdrSdr,
      );
      _checkCancellation(token);
      return prepared;
    });
    _checkOpen();
    _raw = null;
    _allowUltraHdrSdr = allowUltraHdrSdr;
    return _prepared = result;
  }

  Future<void> _validate() => _work.use((_, _, _) async {});

  /// Reopens the leased original for full-resolution capture, under the same
  /// source and asset checks as the working image. The result contains pixels
  /// only, with the same orientation and color handling as the preview.
  Future<EditorPreparedImage> prepareExportSource() async {
    _checkOpen();
    if (_prepared == null) throw StateError('Input not prepared');
    final result = await _work.use((file, _, token) async {
      final bytes = await file.readAsBytes();
      _checkCancellation(token);
      final source = await EditorImageCodec.prepareExportSource(
        bytes,
        allowUltraHdrSdr: _allowUltraHdrSdr,
      );
      _checkCancellation(token);
      return source;
    });
    _checkOpen();
    return result;
  }

  Future<EditorPreparedImage> acceptRendered(Uint8List bytes) async {
    _checkOpen();
    if (_prepared == null) throw StateError('Input not prepared');
    final result = await EditorImageCodec.finish(bytes, EditorOutputFormat.png);
    await _validate();
    _checkOpen();
    _lastOutput = null;
    return _rendered = result;
  }

  Future<EditorPreparedImage> outputFor(EditorOutputFormat format) async {
    _checkOpen();
    final master = _rendered;
    if (master == null) throw StateError('No rendered image');
    final previous = _lastOutput;
    final output = previous?.format == format
        ? previous!
        : format == EditorOutputFormat.png
        ? master
        : await EditorImageCodec.finish(master.bytes, format);
    await _validate();
    _checkOpen();
    return _lastOutput = output;
  }

  /// MediaStore owns and deletes only the independent output artifact. The
  /// native job stays cancellable until a second access check accepts commit.
  Future<EditorSavedImage> save(EditorOutputFormat format) => _export(format, (
    artifact,
    output,
  ) async {
    final id = artifact.file.uri.pathSegments.last;
    var attempted = false, committed = false, rollbackFailed = false;
    Uri? saved;
    Object? failure;
    StackTrace? failureStack;
    final cleanup = <Object>[];
    try {
      final attempt = await _work.use((_, _, token) async {
        _checkCancellation(token);
        attempted = true;
        _cancelNativeSave = () =>
            _channel.invokeMethod<void>('cancelMediaSave', {'id': id});
        // A platform failure is returned as data so a storage failure does
        // not cancel the otherwise authorized edit session and its retry.
        return _Attempt.capture(
          () => _channel.invokeMethod<String>('saveMedia', {
            'id': id,
            'path': artifact.file.path,
            'displayName': 'WowGallery_Edit_$id',
            'mimeType': output.format.mimeType,
          }),
        );
      });
      final rawUri = attempt.valueOrThrow;
      saved = rawUri == null ? null : Uri.tryParse(rawUri);
      if (saved?.scheme != 'content' || saved?.authority != 'media') {
        throw PlatformException(code: 'invalid_media_uri');
      }
      // Includes native photo/SAF grants, not just an account-generation test.
      await _validate();
      _checkOpen();
      committed = true;
      _cancelNativeSave = null;
    } catch (error, stack) {
      failure = error;
      failureStack = stack;
    }
    if (attempted && !committed) {
      try {
        await _channel.invokeMethod<void>('cancelMediaSave', {'id': id});
      } catch (error) {
        cleanup.add(error);
        rollbackFailed = true;
      }
    }
    if (attempted) {
      try {
        await _channel.invokeMethod<void>('finishMediaSave', {'id': id});
      } catch (error) {
        cleanup.add(error);
      }
    }
    _cancelNativeSave = null;
    if (failure != null) {
      if (cleanup.isNotEmpty) {
        throw EditorExportFailure(
          failure,
          cleanup,
          resultMayExist: rollbackFailed,
        );
      }
      Error.throwWithStackTrace(failure, failureStack!);
    }
    return EditorSavedImage(saved!, cleanupWarning: cleanup.isNotEmpty);
  });

  /// SharePlus first consumes our leased file into its own Android share cache.
  /// Await its full API result, but do not claim this proves receiver reads or
  /// revokes the separately granted system URI. Never delete the plugin copy.
  Future<ShareResult> share(EditorOutputFormat format) =>
      _export(format, (artifact, output) async {
        final cache = await registry.prepareCache();
        final sharing = cache.retainSharingSession();
        try {
          final result = await _work.use((_, _, token) async {
            _checkCancellation(token);
            return _Attempt.capture(
              () => _share(
                ShareParams(
                  files: [
                    XFile(artifact.file.path, mimeType: output.format.mimeType),
                  ],
                ),
              ),
            );
          });
          return result.valueOrThrow;
        } finally {
          sharing.release();
        }
      });

  Future<T> _export<T>(
    EditorOutputFormat format,
    Future<T> Function(EditorOutputArtifact, EditorPreparedImage) submit,
  ) async {
    _checkOpen();
    if (_exporting) throw StateError('An editor export is already active');
    _exporting = true;
    final settled = Completer<void>();
    _exportSettled = settled.future;
    EditorOutputArtifact? artifact;
    try {
      late T result;
      Object? failure, cleanupFailure;
      StackTrace? failureStack;
      try {
        final output = await outputFor(format);
        final cache = await registry.prepareCache();
        artifact = await EditorOutputArtifact.create(cache, instanceId, output);
        result = await submit(artifact, output);
      } catch (error, stack) {
        failure = error;
        failureStack = stack;
      }
      try {
        await artifact?.close();
      } catch (cleanup) {
        cleanupFailure = cleanup;
      }
      if (failure != null) {
        if (cleanupFailure != null) {
          throw EditorArtifactFailure(failure, cleanupFailure);
        }
        Error.throwWithStackTrace(failure, failureStack!);
      }
      if (cleanupFailure != null) {
        // A committed MediaStore image must not become a generic retryable
        // failure merely because its temporary input could not be cleaned up.
        if (result is EditorSavedImage) {
          return EditorSavedImage(result.uri, cleanupWarning: true) as T;
        }
        throw EditorCompletedExportCleanup(cleanupFailure);
      }
      return result;
    } finally {
      _exporting = false;
      settled.complete();
      _exportSettled = null;
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _raw = null;
    _prepared = _rendered = _lastOutput = null;
    // Start close before waiting: it signals cancellation to the active use.
    // Never invoke/await this method from inside that use callback itself.
    final closing = _work.close();
    final cancel = _cancelNativeSave?.call();
    await Future.wait<void>([
      closing,
      if (cancel != null) cancel,
      if (_exportSettled case final pending?) pending,
    ], eagerError: false);
  }
}

class EditorSavedImage {
  const EditorSavedImage(this.uri, {this.cleanupWarning = false});
  final Uri uri;
  final bool cleanupWarning;
}

class EditorCompletedExportCleanup implements Exception {
  const EditorCompletedExportCleanup(this.cleanup);
  final Object cleanup;
}

class EditorExportFailure implements Exception {
  const EditorExportFailure(
    this.original,
    this.cleanup, {
    required this.resultMayExist,
  });
  final Object original;
  final List<Object> cleanup;
  final bool resultMayExist;
  @override
  String toString() => 'EditorExportFailure';
}

class _Attempt<T> {
  const _Attempt(this.value, this.error, this.stack);
  final T? value;
  final Object? error;
  final StackTrace? stack;

  static Future<_Attempt<T>> capture<T>(Future<T> Function() action) async {
    try {
      return _Attempt(await action(), null, null);
    } catch (error, stack) {
      return _Attempt(null, error, stack);
    }
  }

  T get valueOrThrow {
    if (error case final error?) Error.throwWithStackTrace(error, stack!);
    return value as T;
  }
}
