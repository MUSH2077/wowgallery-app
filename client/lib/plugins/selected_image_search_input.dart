part of 'source_registry.dart';

/// Host-owned receipt for one transient copy returned by the system chooser.
/// No original URI or device path is passed to a plugin.
class SelectedImageSearchInput {
  SelectedImageSearchInput._(
    this.registry,
    this._file,
    this._cacheFile,
    this.mimeType,
    this.bytes,
    this._cache,
    this._lease,
  );
  final SourceRegistry registry;
  final File _file;
  final File _cacheFile;
  final String mimeType;
  final int bytes;
  final HostCacheManager _cache;
  final CacheLease _lease;
  MediaWorkSession? _session;
  Future<void>? _closing;
  bool _closed = false;

  void _check() {
    if (_closed || registry._cacheDisposal != null) {
      throw const PluginExecutionException(
        'Selected image expired',
        code: 'input_permission',
      );
    }
  }

  Future<void> _revalidate() async {
    _check();
    if (await FileSystemEntity.type(_file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await _file.length() != bytes ||
        !p.equals(await _file.resolveSymbolicLinks(), _file.path) ||
        !p.equals(await _cacheFile.resolveSymbolicLinks(), _file.path)) {
      throw const PluginExecutionException(
        'Selected image changed',
        code: 'input_permission',
      );
    }
    _check();
  }

  /// Host-only read for verified local UI flows (e.g. plugin avatar cropping).
  Future<Uint8List> readBytes() async {
    await _revalidate();
    return _file.readAsBytes();
  }

  Future<void> close() async {
    try {
      await _session?.close();
    } finally {
      // A comment upload may be closing its working copy while preserving the
      // original selection. Closing the chooser receipt still releases it.
      await _release();
    }
  }

  Future<void> _release() => _closing ??= () async {
    _closed = true;
    try {
      if (await _file.exists()) await _file.delete();
      await _cache.forget(_cacheFile);
    } finally {
      _lease.release();
      registry._pickedImageInputs.remove(this);
    }
  }();
}
