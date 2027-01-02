part of 'gallery_viewer.dart';

/// Owns image requests and their cache leases for one viewer route.
class _ViewerMediaLoader {
  _ViewerMediaLoader(
    this.registry,
    this.work, {
    required this.commentImages,
    required this.changed,
    required this.qualityFailed,
    this.prepareImage,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final bool commentImages;
  final VoidCallback changed;
  final ValueChanged<int> qualityFailed;
  final Future<void> Function(int index, File file)? prepareImage;
  final files = <int, File>{};
  final _leases = <int, CacheLease>{};
  final errors = <int, Object>{};
  final loadedQuality = <int, String>{};
  final loading = <int>{};
  final imageSizes = <int, Size>{};
  final _tokens = <int, CancelToken>{};
  String quality = '';
  int _generation = 0;
  bool _disposed = false;

  void selectQuality(String value) {
    quality = value;
    _generation++;
    for (final token in _tokens.values) {
      token.cancel();
    }
    _tokens.clear();
    errors.clear();
    loading.clear();
  }

  void invalidate() {
    _generation++;
    for (final token in _tokens.values) {
      token.cancel();
    }
    files.clear();
    _releaseLeases();
  }

  void loadNearby(Set<int> visible, {required bool preload}) {
    final wanted = <int>{...visible};
    if (preload) {
      for (final index in visible) {
        wanted.add(index - 1);
        wanted.add(index + 1);
        wanted.add(index + 2);
      }
    }
    for (final entry in _tokens.entries.toList()) {
      if (!wanted.contains(entry.key)) {
        entry.value.cancel();
        _tokens.remove(entry.key);
        loading.remove(entry.key);
      }
    }
    for (final index in wanted) {
      if (index >= 0 && index < work.assets.length) {
        unawaited(load(index));
      }
    }
    files.removeWhere((index, _) {
      if (visible.any((current) => (index - current).abs() <= 6)) return false;
      _leases.remove(index)?.release();
      return true;
    });
    loadedQuality.removeWhere((index, _) => !files.containsKey(index));
  }

  Future<void> load(int index) async {
    final media = SourceMediaItem.fromJson(work.assets[index]);
    if (!media.imageSupported ||
        !commentImages &&
            !SourceMediaPolicy(
              registry.cachedDescription(work.instanceId),
            ).forItem(media, SourceMediaUse.preview)) {
      return;
    }
    if (loading.contains(index) ||
        (files.containsKey(index) && loadedQuality[index] == quality)) {
      return;
    }
    loading.add(index);
    final generation = _generation;
    final token = _tokens[index] = CancelToken();
    final selectedQuality = quality;
    try {
      final hint = commentImages
          ? sourceThumbnailHint(work.assets[index])
          : null;
      if (commentImages && hint == null) {
        throw const PluginExecutionException(
          'Comment image resource is missing',
          code: 'unsupported',
        );
      }
      final ref = AssetRef(
        work.ref,
        '${work.assets[index]['id']}',
        quality: selectedQuality,
      );
      final file = commentImages
          ? await registry.media(ref, hint: hint, cancellation: token)
          : await registry.viewerImage(work, ref, token);
      if (_disposed || generation != _generation || token.isCancelled) return;
      final lease = registry.retainMedia(file);
      late final Size imageSize;
      try {
        imageSize = await galleryImageSize(file);
      } catch (_) {
        lease.release();
        rethrow;
      }
      if (!_disposed && generation == _generation && !token.isCancelled) {
        if (prepareImage != null) {
          try {
            await prepareImage!(
              index,
              file,
            ).timeout(const Duration(seconds: 3));
          } catch (_) {
            // Decode errors still fall through cleanly to PhotoView.errorBuilder.
          }
        }
        if (_disposed || generation != _generation || token.isCancelled) {
          lease.release();
          return;
        }
        _leases.remove(index)?.release();
        _leases[index] = lease;
        imageSizes[index] = imageSize;
        files[index] = file;
        loadedQuality[index] = selectedQuality;
        errors.remove(index);
        changed();
      } else {
        lease.release();
      }
    } catch (error) {
      if (!_disposed && generation == _generation && !token.isCancelled) {
        errors[index] = error;
        changed();
        if (files.containsKey(index)) qualityFailed(index);
      }
    } finally {
      if (identical(_tokens[index], token)) {
        _tokens.remove(index);
        loading.remove(index);
      }
    }
  }

  void _releaseLeases() {
    for (final lease in _leases.values) {
      lease.release();
    }
    _leases.clear();
  }

  void dispose() {
    _disposed = true;
    for (final token in _tokens.values) {
      token.cancel();
    }
    _releaseLeases();
  }
}
