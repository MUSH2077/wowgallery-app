part of 'gallery_video.dart';

/// One player's choices survive route loans; pending UI reads stay in the page.
class _GalleryVideoFormats {
  _GalleryVideoFormats(this.registry, this.ref);
  final SourceRegistry registry;
  final AssetRef ref;
  final _choices = <String, SourceMediaSelection>{};
  final _reads = <PluginCancellation>{};
  bool _disposed = false;

  SourceMediaSelection? selection(String? id) =>
      _disposed ? null : _choices[id];

  void _check(AssetRef target) {
    if (_disposed) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    if (target.work.instanceId != ref.work.instanceId ||
        target.work.id != ref.work.id ||
        target.id != ref.id) {
      throw PluginExecutionException(
        ht('hDownloadTargetChanged'),
        code: 'auth_changed',
      );
    }
  }

  String remember(
    SourceMediaSelection choice,
    PluginCancellation read, {
    bool automatic = false,
  }) {
    final key = rememberAlternative(choice, read, automatic: automatic);
    if (!_reads.contains(read)) {
      read.cancel(reason: PluginCancellationReason.selectionChanged);
    }
    return key;
  }

  String rememberAlternative(
    SourceMediaSelection choice,
    PluginCancellation read, {
    bool automatic = false,
  }) {
    _check(choice.catalog.ref);
    registry.checkMediaCatalogCurrent(choice.catalog);
    // Local controller identity only. The registry creates and authorizes
    // the actual transport for each new playback.
    // A manual retry of the same grade must not reuse a fallback session.
    final key = automatic ? 'auto:${identity(choice)}' : identity(choice);
    if (_choices[key] case final existing?) {
      registry.checkMediaCatalogCurrent(existing.catalog);
    } else {
      _choices[key] = choice;
      _reads.add(read);
    }
    return key;
  }

  static String identity(SourceMediaSelection choice) => jsonEncode([
    choice.video.toJson(),
    choice.audio?.toJson(),
    choice.catalog.duration?.inMilliseconds,
    choice.catalog.hasAudio,
    choice.catalog.sourcePreview,
    choice.catalog.sourceEncrypted,
  ]);

  Future<PlaybackSession> open(
    AssetRef target,
    PluginCancellation cancellation,
  ) {
    _check(target);
    final choice = selection(target.variantId);
    if (choice == null) {
      throw PluginExecutionException(
        ht('hDownloadVariantUnavailable'),
        code: 'unsupported',
      );
    }
    return registry.openSelectedPlayback(
      choice,
      automatic: target.variantId!.startsWith('auto:'),
      cancellation: cancellation,
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final read in _reads) {
      read.cancel(reason: PluginCancellationReason.disposed);
    }
    _reads.clear();
    _choices.clear();
  }
}
