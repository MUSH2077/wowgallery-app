import 'dart:io';
import 'dart:math';

import '../../core/host_cache.dart';
import 'editor_image_policy.dart';

/// An owned, leased derivative. Neither the source cache nor a work-session
/// input is passed to an external API which can consume/delete its input.
class EditorOutputArtifact {
  EditorOutputArtifact._(this.file, this.cache, this._lease);

  final File file;
  final HostCacheManager cache;
  final CacheLease _lease;
  Future<void>? _closing;

  static Future<EditorOutputArtifact> create(
    HostCacheManager cache,
    String instanceId,
    EditorPreparedImage output,
  ) async {
    if (output.bytes.length > EditorImagePolicy.maxOutputBytes) {
      throw const EditorImageException(EditorImageProblem.outputSize);
    }
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final file = File(
      '${cache.temporary.path}/'
      'wowgallery-export-editor-$id.${output.format.extension}',
    );
    await file.create(exclusive: true);
    CacheLease? lease;
    try {
      cache.register(file, CacheCategory.sharing, instanceId: instanceId);
      lease = cache.retain(file);
      await file.writeAsBytes(output.bytes, flush: true);
      await cache.flushOwnership();
      return EditorOutputArtifact._(file, cache, lease);
    } catch (error, stack) {
      try {
        if (await file.exists()) await file.delete();
        await cache.forget(file);
      } catch (cleanup) {
        throw EditorArtifactFailure(error, cleanup);
      } finally {
        lease?.release();
      }
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    try {
      if (await file.exists()) await file.delete();
      await cache.forget(file);
    } finally {
      _lease.release();
    }
  }
}

class EditorArtifactFailure implements Exception {
  const EditorArtifactFailure(this.original, this.cleanup);
  final Object original, cleanup;

  @override
  String toString() => 'EditorArtifactFailure';
}
