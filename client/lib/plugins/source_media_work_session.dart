part of 'source_registry.dart';

enum MediaWorkPurpose { edit, wallpaper, imageSearch }

enum MediaWorkPhase { idle, reading, copying, ready, failed, cancelled, closed }

/// Safe metadata for a host consumer. No resource URLs, headers or credentials.
class MediaWorkInput {
  const MediaWorkInput(
    AssetRef asset,
    this.page,
    this.purpose,
    this.width,
    this.height,
    this.bytes, {
    required this.mimeType,
  }) : _asset = asset;
  const MediaWorkInput._selected(
    this.width,
    this.height,
    this.bytes,
    this.mimeType,
  ) : _asset = null,
      page = 0,
      purpose = MediaWorkPurpose.imageSearch;
  final AssetRef? _asset;
  AssetRef get asset =>
      _asset ?? (throw StateError('Selected image has no source asset'));

  /// Declared MIME of the authorized resolved resource; null if unverified.
  /// Never inferred from the original asset or an SDK fallback.
  final String? mimeType;

  /// Zero-based page in the exact supplied work.
  final int page, width, height, bytes;
  final MediaWorkPurpose purpose;
  String get quality => _asset?.quality ?? 'selected';
}

/// Route/foreground owner must await close on exit/unrelated background. A
/// deliberate browser handoff may retain the input with all sends suspended.
/// A session never
/// writes the source or browsing cache, records a download, or grants a URI.
/// A retry (including explicitly choosing another quality) creates a new session.
class MediaWorkSession {
  MediaWorkSession(
    this.registry,
    SourceWork work, {
    required AssetRef asset,
    required this.page,
    required this.purpose,
    this.maxBytes = 160 * 1024 * 1024,
    this.totalBytes = 320 * 1024 * 1024,
    Set<String>? allowedKinds,
  }) : _asset = asset,
       _selected = null,
       allowedKinds = allowedKinds == null
           ? null
           : Set.unmodifiable(allowedKinds),
       _work = SourceWork.fromJson(
         work.instanceId,
         jsonMap(jsonDecode(jsonEncode(work.data))),
       ),
       _activationEpoch = registry.packages.activationEpoch(
         registry.store.find(asset.work.instanceId).pluginId,
       ),
       _snapshot = registry._contexts.capture(
         registry.store.find(asset.work.instanceId),
       ) {
    if (maxBytes <= 0 ||
        totalBytes <= 0 ||
        asset.work.instanceId != work.instanceId ||
        asset.work.id != work.id ||
        page < 0 ||
        page >= work.assets.length ||
        work.assets[page]['id'] != asset.id ||
        work.assets.where((a) => a['id'] == asset.id).length != 1 ||
        !SourceMediaItem.fromJson(work.assets[page]).imageSupported ||
        !const [
          'original',
          'large',
          'medium',
          'thumbnail',
          'preview',
        ].contains(asset.quality) ||
        asset.variantId != null) {
      throw ArgumentError(
        'An exact readable image page and quality are required',
      );
    }
    // Preserve the registry's accepted-work receipt without trusting mutable
    // caller metadata. The detached work remains the identity/type authority.
    _acceptedWork = work;
    registry.store.addListener(_observeBinding);
  }

  MediaWorkSession.selectedImage(this.registry, SelectedImageSearchInput input)
    : _asset = null,
      _work = null,
      _acceptedWork = null,
      _snapshot = null,
      _activationEpoch = 0,
      _selected = input,
      page = 0,
      purpose = MediaWorkPurpose.imageSearch,
      maxBytes = 32 * 1024 * 1024,
      totalBytes = 72 * 1024 * 1024,
      allowedKinds = null {
    if (!identical(input.registry, registry) || input._session != null) {
      throw ArgumentError('Selected image belongs to another session');
    }
    input._check();
    input._session = this;
  }

  final SourceRegistry registry;
  final SourceWork? _work;
  late final SourceWork? _acceptedWork;
  final AssetRef? _asset;
  final SelectedImageSearchInput? _selected;
  AssetRef get asset =>
      _asset ?? (throw StateError('Selected image has no source asset'));
  String? get sourceInstanceId => _asset?.work.instanceId;
  final int page, maxBytes, totalBytes;

  /// Optional immutable consumer restriction; null preserves other consumers.
  final Set<String>? allowedKinds;
  final MediaWorkPurpose purpose;
  final _SourceExecutionSnapshot? _snapshot;
  final int _activationEpoch;
  bool _revoked = false;
  final _cancel = CancelToken();
  final progress = ValueNotifier<(MediaWorkPhase, int, int)>((
    MediaWorkPhase.idle,
    0,
    -1,
  ));
  MediaWorkInput? _input;
  Object? error;
  File? _copy, _copyCacheFile;
  CacheLease? _sourceLease, _copyLease;
  Future<MediaWorkInput>? _preparing;
  Future<void>? _preparationSettled;
  Future<void>? _closing, _consuming;
  String? _packageContext;
  bool _closed = false;
  HostCacheManager? _budgetCache;
  static final _reservations = Expando<Map<MediaWorkSession, int>>();

  void _observeBinding() {
    if (_snapshot != null &&
        !registry._contexts.isCurrent(_snapshot, includeCredentials: false)) {
      _revoked = true;
    }
  }

  void _check() {
    if (_closed || _cancel.isCancelled) {
      throw const PluginExecutionException('工作会话已取消', code: 'cancelled');
    }
    _checkBinding(credentials: true);
  }

  void _checkBinding({bool credentials = false}) {
    final snapshot = _snapshot;
    if (snapshot == null) {
      _selected!._check();
      return;
    }
    if (_revoked ||
        registry.packages.activationEpoch(snapshot.pluginId) !=
            _activationEpoch ||
        (credentials
            ? !registry._contexts.canAdvanceCredentials(snapshot)
            : !registry._contexts.isCurrent(
                snapshot,
                includeCredentials: false,
              )) ||
        registry.accountNeedsLogin(asset.work.instanceId)) {
      throw const PluginExecutionException(
        '媒体访问权限或账号已变化',
        code: 'auth_changed',
      );
    }
  }

  Future<void> _authorize() async {
    _check();
    if (_selected != null) {
      await _selected._revalidate();
      _check();
      return;
    }
    final source = await registry.package(_snapshot!.pluginId);
    _check();
    final context = registry._contexts.executionContext(
      asset.work.instanceId,
      source,
    );
    if (_packageContext != null && context != _packageContext) {
      throw const PluginExecutionException('来源插件已变化', code: 'auth_changed');
    }
    _packageContext = context;
  }

  /// Host-only revalidation after returning from an explicitly opened browser.
  Future<void> revalidate({CancelToken? cancellation}) async {
    await _authorize();
    if (_selected == null) {
      await registry.mediaForWorkSession(
        _work!,
        asset,
        cancellation: cancellation ?? _cancel,
        allowedKinds: allowedKinds,
      );
    }
    _check();
  }

  Future<MediaWorkInput> prepare() {
    if (_preparing != null) return _preparing!;
    final pending = _preparing = _prepare();
    // Observe failure in its originating error zone. Cleanup can then wait from
    // another zone without replaying the error or leaving close() unresolved.
    // Callers still receive the original preparation result and error.
    _preparationSettled = pending.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return pending;
  }

  Future<MediaWorkInput> _prepare() async {
    HostCacheManager? cache;
    try {
      await _authorize();
      progress.value = (MediaWorkPhase.reading, 0, -1);
      // The original accepted work is used only if its immutable digest still
      // matches; registry falls back to authorized live resolution otherwise.
      late String? resolvedMimeType;
      final file =
          _selected?._file ??
          await registry.mediaForWorkSession(
            _acceptedWork!,
            asset,
            cancellation: _cancel,
            allowedKinds: allowedKinds,
            onMimeType: (value) => resolvedMimeType = value,
            onProgress: (done, total) {
              _check();
              if (done > maxBytes || total > maxBytes) _noSpace();
              progress.value = (MediaWorkPhase.reading, done, total);
            },
          );
      if (_selected != null) resolvedMimeType = _selected.mimeType;
      _check();
      _sourceLease = registry.retainMedia(file);
      cache = await registry.prepareCache();
      _check();
      final size = await file.length();
      if (size > maxBytes) _noSpace();
      await _reserve(cache, size);
      // Derive a host-only unique name before writing image bytes.
      final temporary = _selected?._file.parent ?? cache.temporary;
      final placeholder = await temporary.createTemp('media-work-');
      try {
        final name = sha256
            .convert(utf8.encode(placeholder.path))
            .toString()
            .substring(0, 32);
        // The shared mapping also contains archive/video suffixes. Image work
        // copies must stay inside the suffix set understood by orphan recovery.
        final extension = resolvedMimeType?.startsWith('image/') == true
            ? mediaExtension(resolvedMimeType!)
            : 'bin';
        final cacheFile = _copyCacheFile = File(
          '${cache.temporary.path}/wowgallery-work-$name.$extension',
        );
        _copy = _selected == null
            ? cacheFile
            : File(p.join(temporary.path, p.basename(cacheFile.path)));
        cache.register(
          cacheFile,
          CacheCategory.sharing,
          instanceId: sourceInstanceId,
        );
        _copyLease = cache.retain(cacheFile);
      } finally {
        await placeholder.delete();
      }
      _check();
      progress.value = (MediaWorkPhase.copying, 0, size);
      final output = await _copy!.open(mode: FileMode.write);
      var copied = 0;
      try {
        await for (final bytes in file.openRead()) {
          _check();
          copied += bytes.length;
          if (copied > size || copied > maxBytes) _noSpace();
          await output.writeFrom(bytes);
          _check();
          progress.value = (MediaWorkPhase.copying, copied, size);
        }
      } finally {
        await output.close();
      }
      if (copied != size) {
        throw const PluginExecutionException('图片读取不完整', code: 'media');
      }
      _check();
      final buffer = await ui.ImmutableBuffer.fromFilePath(_copy!.path);
      late final ui.ImageDescriptor descriptor;
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
      } finally {
        buffer.dispose();
      }
      try {
        _check();
        _input = _selected != null
            ? MediaWorkInput._selected(
                descriptor.width,
                descriptor.height,
                size,
                resolvedMimeType,
              )
            : MediaWorkInput(
                asset,
                page,
                purpose,
                descriptor.width,
                descriptor.height,
                size,
                mimeType: resolvedMimeType,
              );
      } finally {
        descriptor.dispose();
      }
      await _authorize();
      progress.value = (MediaWorkPhase.ready, size, size);
      return _input!;
    } catch (failure) {
      error = failure;
      registry.store.removeListener(_observeBinding);
      await _deleteCopy();
      progress.value = (
        _closed || _cancel.isCancelled
            ? MediaWorkPhase.cancelled
            : MediaWorkPhase.failed,
        0,
        -1,
      );
      rethrow;
    } finally {
      _sourceLease?.release();
      _sourceLease = null;
    }
  }

  Future<void> _reserve(HostCacheManager cache, int bytes) async {
    // Include surviving files after process death. Reservations are set
    // synchronously after the scan so concurrent preparations cannot oversubscribe.
    final reservations = _reservations[cache] ??= <MediaWorkSession, int>{};
    var existing = 0;
    await for (final entity in cache.temporary.list(followLinks: false)) {
      if (entity is File &&
          RegExp(
            r'^wowgallery-work-[a-f0-9]{32}\.(?:image|jpg|png|gif|webp|bmp|heic|heif|avif|bin)$',
          ).hasMatch(p.basename(entity.path)) &&
          !reservations.keys.any((session) {
            final copy = session._copyCacheFile ?? session._copy;
            return copy != null &&
                p.equals(p.normalize(copy.path), p.normalize(entity.path));
          })) {
        try {
          existing += await entity.length();
        } on FileSystemException {
          if (await entity.exists()) rethrow;
        }
      }
    }
    _check();
    if (existing +
            reservations.values.fold<int>(0, (sum, bytes) => sum + bytes) +
            -(reservations[this] ?? 0) +
            bytes >
        totalBytes) {
      _noSpace();
    }
    reservations[this] = bytes;
    _budgetCache = cache;
  }

  Never _noSpace() =>
      throw const PluginExecutionException('临时工作空间不足或图片超过限制', code: 'space');

  /// Revalidate immediately before invoking a host consumer. The file is an
  /// independent mutable copy. The callback owns no URI grant; future external
  /// consumers must separately define a grant lifetime and retain this session.
  /// Trusted host callbacks must honor maxBytes/cancellation, finish all file
  /// access before returning, and never retain handles or write other paths.
  /// Input metadata describes the source, not subsequent editor output.
  Future<T> use<T>(
    Future<T> Function(File, MediaWorkInput, CancelToken) action,
  ) async {
    if (_consuming != null) throw StateError('A consumer is already active');
    final done = Completer<void>();
    _consuming = done.future;
    try {
      _check();
      final input = await prepare();
      _check();
      await _reserve(_budgetCache!, maxBytes);
      await _authorize();
      // Reuse the public cache path to recheck photo/SAF/manifest grants too.
      await revalidate();
      _check();
      final result = await action(_copy!, input, _cancel);
      _check();
      final length = await _copy!.length();
      _check();
      if (length > maxBytes) _noSpace();
      _reservations[_budgetCache!]![this] = length;
      return result;
    } catch (failure) {
      error = failure;
      final cancelled = _closed || _cancel.isCancelled;
      _cancel.cancel();
      registry.store.removeListener(_observeBinding);
      await _deleteCopy();
      progress.value = (
        cancelled ? MediaWorkPhase.cancelled : MediaWorkPhase.failed,
        0,
        -1,
      );
      rethrow;
    } finally {
      done.complete();
      _consuming = null;
    }
  }

  Future<void> _deleteCopy() async {
    try {
      final copy = _copy;
      if (copy != null) {
        if (await copy.exists()) await copy.delete();
        await _budgetCache?.forget(_copyCacheFile ?? copy);
      }
    } finally {
      // A failed delete leaves a narrowly recognized orphan for cache cleanup.
      _copyLease?.release();
      _copyLease = null;
      if (_budgetCache != null) _reservations[_budgetCache!]?.remove(this);
      _budgetCache = null;
    }
  }

  Future<void> cancel() => close(cancelled: true);

  Future<void> close({bool cancelled = false}) =>
      _closing ??= _close(cancelled);

  /// The comment composer still owns its picker copy after an upload attempt.
  Future<void> _closeCopyPreservingSelection() =>
      _closing ??= _close(false, releaseSelection: false);

  Future<void> _close(bool cancelled, {bool releaseSelection = true}) async {
    _closed = true;
    registry.store.removeListener(_observeBinding);
    _cancel.cancel();
    await _preparationSettled;
    await _consuming;
    await _deleteCopy();
    if (releaseSelection) {
      await _selected?._release();
    } else if (identical(_selected?._session, this)) {
      _selected!._session = null;
    }
    progress.value = (
      cancelled ? MediaWorkPhase.cancelled : MediaWorkPhase.closed,
      0,
      -1,
    );
  }
}
