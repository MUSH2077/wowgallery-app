part of 'source_registry.dart';

typedef _PlaybackResourceKey = ({
  String instance,
  String work,
  String asset,
  String variant,
});

/// Short-lived, detached version metadata from successful guarded source reads.
/// This stores no media bytes and never grants access to a transport.
class _PlaybackResources {
  _PlaybackResources(this._source) {
    _source.store.addListener(_sourceChanged);
  }
  final _SourcePlaybackAccess _source;
  final _clock = Stopwatch()..start();
  Duration get _now => _source.mediaResourceClock?.call() ?? _clock.elapsed;
  final _entries = <_PlaybackResourceKey, _PlaybackResourceReceipt>{};
  int _bytes = 0;

  void clear() {
    _entries.clear();
    _bytes = 0;
  }

  void dispose() {
    _source.store.removeListener(_sourceChanged);
    clear();
  }

  void _sourceChanged() {
    _entries.removeWhere((_, receipt) {
      if (_source._contexts.isCurrent(receipt.snapshot)) return false;
      _bytes -= receipt.bytes;
      return true;
    });
  }

  void accept(
    String instanceId,
    SourcePackage source,
    String operation,
    Map<String, dynamic> result,
  ) {
    if (!const {
      'getWork',
      'browse',
      'search',
      'creatorWorks',
    }.contains(operation)) {
      return;
    }
    final snapshot = _source._contexts.capture(_source.store.find(instanceId));
    final context = _source._contexts.executionContext(instanceId, source);
    if (!_source._contexts.isCurrent(snapshot)) return;
    // Bound untrusted optional metadata before interpreting it. Bad hints must
    // never turn a successful content read into an error or suppress live resolve.
    try {
      final works = operation == 'getWork'
          ? [result]
          : jsonMaps(result['items']).take(64);
      for (final work in works) {
        final workId = work['id'];
        if (workId is! String || workId.isEmpty || workId.length > 512) {
          continue;
        }
        _entries.removeWhere((key, receipt) {
          if (key.instance != instanceId || key.work != workId) return false;
          _bytes -= receipt.bytes;
          return true;
        });
        final assets = jsonMaps(work['assets']);
        if (assets.length > 128) continue;
        final assetIds = <String>{};
        if (assets.any(
          (a) => a['id'] is! String || !assetIds.add(a['id'] as String),
        )) {
          continue;
        }
        for (final asset in assets) {
          final media = SourceMediaItem.fromJson(asset);
          if (media.kind != SourceMediaKind.video ||
              media.id.isEmpty ||
              media.id.length > 512) {
            continue;
          }
          final variants = jsonMaps(asset['variants']);
          if (variants.length > 16) continue;
          final ids = <String>{};
          if (variants.any(
            (v) => v['id'] is! String || !ids.add(v['id'] as String),
          )) {
            continue;
          }
          for (final variant in variants) {
            final id = variant['id'] as String;
            if (id.isEmpty ||
                id.length > 512 ||
                variant['purposes'] is! List ||
                !(variant['purposes'] as List).contains('playback')) {
              continue;
            }
            final raw = jsonMap(variant['resource']);
            try {
              final resource = _validatedMediaResource(
                raw,
                quality: 'original',
              );
              if (resource.mimeType != variant['mimeType'] ||
                  !sourceHostPlayableMimeTypes.contains(resource.mimeType)) {
                continue;
              }
            } on PluginExecutionException {
              continue;
            }
            final encoded = jsonEncode(raw);
            final bytes = utf8.encode(encoded).length;
            if (bytes > 64 * 1024) continue;
            final key = (
              instance: instanceId,
              work: workId,
              asset: media.id,
              variant: id,
            );
            final previous = _entries.remove(key);
            _bytes -= previous?.bytes ?? 0;
            while (_entries.isNotEmpty &&
                (_entries.length >= 128 || _bytes + bytes > 64 * 1024)) {
              _bytes -= _entries.remove(_entries.keys.first)!.bytes;
            }
            _entries[key] = _PlaybackResourceReceipt(
              snapshot,
              context,
              _now + const Duration(seconds: 30),
              encoded,
              bytes,
            );
            _bytes += bytes;
          }
        }
      }
    } on TypeError {
      // Fall back to resolveMedia for malformed optional metadata.
    } on FormatException {
      // Ditto for non-JSON plugin metadata.
    }
  }

  void reject(_PlaybackResourceReceipt receipt) {
    _entries.removeWhere((_, value) {
      if (!identical(value, receipt)) return false;
      _bytes -= value.bytes;
      return true;
    });
  }

  _PlaybackResourceReceipt? lookup(
    AssetRef ref,
    String? variant,
    SourcePackage source,
  ) {
    if (variant == null) return null; // Default selection remains plugin-owned.
    final key = (
      instance: ref.work.instanceId,
      work: ref.work.id,
      asset: ref.id,
      variant: variant,
    );
    final receipt = _entries[key];
    if (receipt == null) return null;
    if (_now >= receipt.expires ||
        !_source._contexts.isCurrent(receipt.snapshot) ||
        receipt.context !=
            _source._contexts.executionContext(ref.work.instanceId, source)) {
      _bytes -= _entries.remove(key)!.bytes;
      return null;
    }
    return receipt;
  }
}

class _PlaybackResourceReceipt {
  _PlaybackResourceReceipt(
    this.snapshot,
    this.context,
    this.expires,
    this.resource,
    this.bytes,
  );
  final _SourceExecutionSnapshot snapshot;
  final String context, resource;
  final Duration expires;
  final int bytes;
}
