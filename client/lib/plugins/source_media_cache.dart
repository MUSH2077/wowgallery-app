part of 'source_registry.dart';

class _MissingThumbnail implements Exception {
  const _MissingThumbnail(this.fallback);
  final Map<String, dynamic> fallback;
}

typedef _CachedMediaResource = ({
  String kind,
  String locator,
  String asset,
  String descriptor,
  String mimeType,
  String? declaredMimeType,
  _SourceExecutionSnapshot snapshot,
  PluginManifest manifest,
  int activationEpoch,
  int generation,
});

/// Existing operations used by authorized media reads and cache revalidation.
abstract interface class _SourceMediaAccess {
  HostDiagnostics get diagnostics;
  SourceDescription? cachedDescription(String id);
  Future<SourceWork> getWork(WorkRef ref, {PluginCancellation? cancellation});
  DiagnosticOutcome diagnosticOutcome(Object error);
  String diagnosticErrorCode(Object error);
  _SourceExecutionContexts get _contexts;
  SourceStore get store;
  PluginPackages get packages;
  SourceHostBridge get bridge;
  Duration Function()? get mediaResourceClock;
  PlatformSourceBridge get platform;
  Future<SourcePackage> package(String id);
  Future<HostCacheManager> prepareCache();
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  });
  Future<void> invalidateAccount(String id);
}

/// Owns media request/cache state and deletion notifications, not library files.
class _SourceMediaCache {
  _SourceMediaCache(this._source) {
    _source.store.addListener(_acceptedSourceChanged);
  }
  static const _maxAcceptedResources = 128;
  final _acceptedStates = <String, ({String metadata, Object token})>{};
  String _acceptedMetadata(String id) {
    final value = _source.store.metadata(id);
    return jsonEncode(
      value == null
          ? null
          : [value.pluginId, value.enabled, value.configurationJson],
    );
  }

  void _acceptedSourceChanged() {
    for (final entry in _fingerprintBindings.entries.toList()) {
      final instance = _source.store.executionInstanceOrNull(entry.key);
      final binding = instance == null
          ? null
          : _source._contexts.capture(instance).bindingKey;
      if (binding != entry.value) {
        _fingerprintGenerations.update(
          entry.key,
          (value) => value + 1,
          ifAbsent: () => 1,
        );
        _fingerprintBindings[entry.key] = binding;
      }
    }
    _acceptedStates.removeWhere((id, state) {
      if (_acceptedMetadata(id) == state.metadata) return false;
      _cards.clear(id);
      return true;
    });
  }

  final _SourceMediaAccess _source;
  final _clock = Stopwatch()..start();
  Duration get _now => _source.mediaResourceClock?.call() ?? _clock.elapsed;
  var _acceptedWorks = Expando<_AcceptedWorkResources>();
  bool hasAcceptedWork(SourceWork work) => _acceptedWorks[work] != null;
  void forgetAcceptedWork(SourceWork work) => _acceptedWorks[work] = null;

  String? _workDigest(SourceWork work) {
    try {
      if (work.assets.length > 128) return null;
      final encoded = utf8.encode(jsonEncode(work.data));
      if (encoded.length > 256 * 1024) return null;
      return sha256.convert(encoded).toString();
    } catch (_) {
      return null;
    }
  }

  void acceptWork(SourceWork work, String context) {
    try {
      _acceptWork(work, context);
      final assets = work.data['assets'];
      if (work is! _PreviewCover &&
          assets is List &&
          hasAcceptedWork(work) &&
          _source.cachedDescription(work.instanceId)?.reuseImagePreviews ==
              true) {
        _viewerDetails[assets] = work;
      }
    } on TypeError {
      // Optional malformed metadata must not turn a successful detail read
      // into a new error. Live resolution remains responsible for its result.
      forgetAcceptedWork(work);
    } on FormatException {
      forgetAcceptedWork(work);
    }
  }

  void _acceptWork(SourceWork work, String context) {
    final digest = _workDigest(work);
    if (digest == null) return;
    final resources = <String, String>{};
    final ids = <String>{};
    var bytes = 0;
    for (final asset in work.assets) {
      if (!SourceMediaItem.fromJson(asset).imageSupported) continue;
      final id = asset['id'];
      if (id is! String || !ids.add(id)) return;
      final variants = jsonMaps(asset['variants']);
      if (variants.length > 16) return;
      for (final variant in variants) {
        final quality = variant['quality'];
        if (!const ['medium', 'large', 'original'].contains(quality)) continue;
        final raw = jsonMap(variant['resource']);
        try {
          final resource = _validatedMediaResource(
            raw,
            quality: quality as String,
          );
          if (!SourceMediaItem.fromJson({
            'mimeType': resource.mimeType,
          }).imageSupported) {
            continue;
          }
        } on PluginExecutionException {
          continue;
        }
        final key = jsonEncode([id, quality]);
        if (resources.containsKey(key)) return;
        final encoded = jsonEncode(raw);
        bytes += utf8.encode(encoded).length;
        if (resources.length >= _maxAcceptedResources || bytes > 64 * 1024) {
          return;
        }
        resources[key] = encoded;
      }
    }
    if (resources.isEmpty) return;
    if (!_acceptedStates.containsKey(work.instanceId)) {
      if (_acceptedStates.length >= 128) {
        _acceptedStates.remove(_acceptedStates.keys.first);
      }
      _acceptedStates[work.instanceId] = (
        metadata: _acceptedMetadata(work.instanceId),
        token: Object(),
      );
    }
    _acceptedWorks[work] = _AcceptedWorkResources(
      work.ref,
      _acceptedStates[work.instanceId]!.token,
      _source.packages.activationRevision,
      digest,
      context,
      _source._contexts.capture(
        _source._contexts.requireInstance(work.instanceId),
      ),
      _now + const Duration(seconds: 30),
      resources,
    );
  }

  Map<String, dynamic>? _acceptedResource(
    SourceWork work,
    AssetRef ref,
    SourcePackage source,
  ) {
    final accepted = _acceptedWorks[work];
    if (accepted == null || ref.variantId != null) return null;
    if (!identical(
          _acceptedStates[work.instanceId]?.token,
          accepted.instanceToken,
        ) ||
        accepted.activationRevision != _source.packages.activationRevision ||
        accepted.ref.instanceId != ref.work.instanceId ||
        accepted.ref.id != ref.work.id ||
        work.instanceId != accepted.ref.instanceId ||
        work.id != accepted.ref.id ||
        _now >= accepted.expires ||
        _workDigest(work) != accepted.digest ||
        !_source._contexts.canAdvanceCredentials(accepted.snapshot) ||
        _source._contexts.executionContext(ref.work.instanceId, source) !=
            accepted.context) {
      _acceptedWorks[work] = null;
      return null;
    }
    final encoded = accepted.resources[jsonEncode([ref.id, ref.quality])];
    return encoded == null ? null : jsonMap(jsonDecode(encoded));
  }

  final Map<String, Future<File>> _media = {};
  final Map<String, File> _cachedMedia = {};
  final Map<String, String> _cachedMediaContexts = {};
  final Map<String, _CachedMediaResource> _cachedMediaResources = {};
  // Null means the plugin did not declare actual quality. SDK defaults and
  // requested/outer variant labels cannot prove which bytes were returned.
  final Map<String, String?> _cachedMediaQualities = {};
  // Secondary index mapping mediaKey -> (locator -> cacheKey) so identical
  // authorized resources requested under different refs (e.g. creator avatar
  // via WorkRef vs CreatorRef) share one cached file without re-downloading.
  final Map<String, Map<String, String>> _cachedByLocator = {};

  void _indexCachedMedia(
    String key,
    String mediaKey,
    String assetId,
    _CachedMediaResource resource,
  ) {
    final locator = resource.locator;
    if (assetId != 'avatar' || locator.isEmpty) return;
    (_cachedByLocator[mediaKey] ??= <String, String>{})[locator] = key;
  }

  void _removeCachedMedia(String key) {
    final context = _cachedMediaContexts.remove(key);
    final resource = _cachedMediaResources.remove(key);
    _cachedMedia.remove(key);
    _cachedMediaQualities.remove(key);
    if (context != null && resource != null && resource.locator.isNotEmpty) {
      final byLocator = _cachedByLocator[context];
      if (byLocator != null && byLocator[resource.locator] == key) {
        byLocator.remove(resource.locator);
        if (byLocator.isEmpty) _cachedByLocator.remove(context);
      }
    }
  }

  String _mediaCacheKey(AssetRef ref) =>
      '${ref.work.instanceId}/${ref.work.id}/${ref.id}/${ref.quality}${ref.variantId == null ? '' : '/${ref.variantId}'}';

  String? _locatorFromHint(Map<String, dynamic>? hint) {
    if (hint == null) return null;
    final locator = hint['locator'];
    return locator is String && locator.isNotEmpty ? locator : null;
  }

  String? _lookupCachedKeyByLocator(
    String mediaKey,
    String assetId,
    String? locator, {
    String? expectedKind,
  }) {
    if (assetId != 'avatar' || locator == null || locator.isEmpty) return null;
    final candidateKey = _cachedByLocator[mediaKey]?[locator];
    if (candidateKey == null) return null;
    final resource = _cachedMediaResources[candidateKey];
    if (resource == null || resource.locator != locator) return null;
    if (expectedKind != null && resource.kind != expectedKind) return null;
    if (_cachedMediaContexts[candidateKey] != mediaKey) return null;
    return candidateKey;
  }

  final _fingerprintBindings = <String, String?>{};
  final _fingerprintGenerations = <String, int>{};
  final _fingerprintManifests =
      <String, ({int epoch, String digest, PluginManifest manifest})>{};

  PluginManifest _fingerprintManifest(
    String id,
    int epoch,
    PluginManifest value,
  ) {
    final existing = _fingerprintManifests[id];
    final digest = sha256
        .convert(utf8.encode(jsonEncode(value.toJson())))
        .toString();
    if (existing != null &&
        existing.epoch == epoch &&
        existing.digest == digest) {
      return existing.manifest;
    }
    // Installed package reads create fresh manifest objects. Share the already
    // verified static declaration within one activation epoch, across assets.
    // Authorized fallback can change the actual declaration without committing
    // a new activation epoch. Never substitute a different manifest's grants.
    _fingerprintManifests[id] = (epoch: epoch, digest: digest, manifest: value);
    return value;
  }

  int _fingerprintGeneration(_SourceExecutionSnapshot snapshot) {
    final id = snapshot.instanceId;
    if (_fingerprintBindings[id] != snapshot.bindingKey) {
      if (_fingerprintBindings.containsKey(id)) {
        _fingerprintGenerations.update(
          id,
          (value) => value + 1,
          ifAbsent: () => 1,
        );
      }
      // Account/plugin/proxy revisions can advance without a store notification.
      // Pin the binding of this new read before its first asynchronous wait.
      _fingerprintBindings[id] = snapshot.bindingKey;
    }
    return _fingerprintGenerations[snapshot.instanceId] ?? 0;
  }

  Future<_CachedFingerprintInput?> fingerprintInput(
    AssetRef ref,
    HostCacheManager cache,
    void Function() check,
    Future<bool> Function(Future<bool>) waitAuthorization,
  ) async {
    check();
    if (_closed) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    final key = '${ref.work.instanceId}/${ref.work.id}/${ref.id}/thumbnail';
    final file = _cachedMedia[key], resource = _cachedMediaResources[key];
    if (file == null ||
        resource == null ||
        _cachedMediaQualities[key] != 'thumbnail' ||
        resource.asset !=
            jsonEncode([ref.work.instanceId, ref.work.id, ref.id]) ||
        !p.isWithin(p.absolute(cache.temporary.path), p.absolute(file.path)) ||
        !SourceMediaItem.fromJson({
          'mimeType': resource.mimeType,
        }).imageSupported) {
      return null;
    }
    bool receiptCurrent() =>
        !_closed &&
        resource.generation ==
            (_fingerprintGenerations[ref.work.instanceId] ?? 0) &&
        resource.activationEpoch ==
            _source.packages.activationEpoch(resource.snapshot.pluginId) &&
        _source._contexts.canAdvanceCredentials(resource.snapshot);
    void checkReceipt() {
      check();
      if (!receiptCurrent()) {
        throw const PluginExecutionException(
          '媒体访问上下文已变化',
          code: 'auth_changed',
        );
      }
    }

    checkReceipt();
    final lease = cache.retain(file);
    try {
      Future<void> authorize() async {
        checkReceipt();
        final instance = _source._contexts.requireInstance(ref.work.instanceId);
        if (resource.kind == 'http') {
          _source.bridge.checkUri(
            resource.manifest,
            instance,
            Uri.parse(resource.locator),
          );
        }
        if (!await waitAuthorization(
          _source.platform.canReadCachedMedia(
            resource.manifest,
            instance,
            WorkRef(instance.id, resource.locator),
            resource.kind,
          ),
        )) {
          throw const PluginExecutionException('媒体读取权限已失效', code: 'permission');
        }
        checkReceipt();
      }

      await authorize();
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        lease.release();
        return null;
      }
      checkReceipt();
      return _CachedFingerprintInput(file, lease, authorize, receiptCurrent);
    } catch (_) {
      lease.release();
      rethrow;
    }
  }

  String _resourceDescriptor(MediaResource resource) {
    final keys = resource.headers.keys.toList()..sort();
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              resource.kind,
              resource.locator,
              resource.mimeType,
              resource.quality,
              [
                for (final key in keys) [key, resource.headers[key]],
              ],
            ]),
          ),
        )
        .toString();
  }

  HostCacheManager? _cache;
  final _usedCaches = <HostCacheManager>{};
  final _loads = <Future<File>>{};
  late final _cards = _PreviewCards(this);
  // Gallery presentation patches create a new work but retain the exact
  // live asset list. Bind only that list, never a deserialized copy or ID.
  final _viewerDetails = Expando<SourceWork>();
  SourceWork viewerDetail(SourceWork presented) {
    final assets = presented.data['assets'];
    final detail = assets is List ? _viewerDetails[assets] : null;
    return detail != null &&
            detail.instanceId == presented.instanceId &&
            detail.id == presented.id &&
            identical(detail.data['assets'], assets)
        ? detail
        : presented;
  }

  final _renewed = Expando<SourceWork>();
  late final _thumbnails = SourceReadQueue<File>(
    limit: 4,
    perInstance: 2,
    visibleLimit: (id) => _source.cachedDescription(id)?.visibleThumbnails,
  );
  final _loadSettlements = <Future<File>, Future<void>>{};
  final _loadTokens = <CancelToken, int>{};
  bool _closed = false;
  Future<File> _trackLoad(
    CancelToken token,
    Future<File> Function(CancelToken) action,
  ) {
    if (_closed) {
      return Future.error(
        const PluginExecutionException('请求已取消', code: 'cancelled'),
      );
    }
    _loadTokens.update(token, (n) => n + 1, ifAbsent: () => 1);
    late final Future<File> pending;
    pending = Future<File>.sync(() => action(token)).whenComplete(() {
      _loads.remove(pending);
      _loadSettlements.remove(pending);
      final count = _loadTokens[token] ?? 0;
      if (count <= 1) {
        _loadTokens.remove(token);
      } else {
        _loadTokens[token] = count - 1;
      }
    });
    _loads.add(pending);
    // Observe in the producer's error zone. Disposal can run in another zone;
    // errors on the public request must still reach its original caller.
    _loadSettlements[pending] = pending.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return pending;
  }

  Future<HostCacheManager> _prepareUsedCache() async {
    if (_closed) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    final cache = await _source.prepareCache();
    if (_closed) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    _usedCaches.add(cache);
    return cache;
  }

  CacheLease retainMedia(File file) =>
      _cache?.retain(file) ?? CacheLease(() {});
  Future<HostCacheManager> prepareCache() async {
    if (_closed) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    if (_cache != null) return _cache!;
    final cache = await hostCacheManager;
    if (_closed) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    _usedCaches.add(cache);
    if (_cache == null) {
      _cache = cache;
      cache.onDeleted.add(_cacheDeleted);
    }
    return cache;
  }

  void _cacheDeleted(String path) {
    final keys = _cachedMedia.entries
        .where((e) => p.equals(p.normalize(e.value.path), p.normalize(path)))
        .map((e) => e.key)
        .toList();
    for (final key in keys) {
      _removeCachedMedia(key);
      _media.removeWhere((candidate, _) => candidate.startsWith('$key#'));
    }
    PaintingBinding.instance.imageCache.evict(FileImage(File(path)));
  }

  Future<void> dispose() async {
    _closed = true;
    _thumbnails.close();
    for (final token in _loadTokens.keys.toList()) {
      token.cancel(PluginCancellationReason.disposed);
    }
    _source.store.removeListener(_acceptedSourceChanged);
    _cards.clear();
    _acceptedStates.clear();
    _acceptedWorks = Expando<_AcceptedWorkResources>();
    _cache?.onDeleted.remove(_cacheDeleted);
    // Original callers retain their own success/error. Closing waits for all
    // leases and abandoned-file metadata to finish before draining disk writes.
    await Future.wait(_loadSettlements.values.toList());
    await flushOwnership();
  }

  Future<void> flushOwnership() {
    final caches = _usedCaches.toList();
    return settleSourceClosures({
      for (var index = 0; index < caches.length; index++)
        'cache$index': () => caches[index].flushOwnership(),
    });
  }

  void invalidateMedia() {
    _thumbnails.cancel();
    _fingerprintManifests.clear();
    _cards.clear();
    _acceptedStates.clear();
    _acceptedWorks = Expando<_AcceptedWorkResources>();
    _media.clear();
    _cachedMedia.clear();
    _cachedMediaContexts.clear();
    _cachedMediaResources.clear();
    _cachedMediaQualities.clear();
    _cachedByLocator.clear();
  }

  void invalidate(String instanceId) {
    _thumbnails.cancel(instanceId);
    _cards.clear(instanceId);
    _acceptedStates.remove(instanceId);
    _media.removeWhere((key, _) => key.startsWith('$instanceId/'));
    final prefix = '$instanceId/';
    final keys = _cachedMedia.keys
        .where((key) => key.startsWith(prefix))
        .toList();
    for (final key in keys) {
      _removeCachedMedia(key);
    }
    _cachedMediaContexts.removeWhere((key, _) => key.startsWith(prefix));
    _cachedMediaQualities.removeWhere((key, _) => key.startsWith(prefix));
    _cachedMediaResources.removeWhere((key, _) => key.startsWith(prefix));
    _cachedByLocator.removeWhere((_, byLocator) {
      byLocator.removeWhere((_, key) => key.startsWith(prefix));
      return byLocator.isEmpty;
    });
  }

  /// Synchronously returns a hot cached [File] matching [ref] (or its
  /// authorized [hint] locator within the same execution `mediaKey`) when the
  /// owning session snapshot is still valid.
  ///
  /// Defaults to O(1) pure in-memory lookup (`verifyDisk: false`) to avoid
  /// synchronous disk `stat()` jank on the UI thread; callers that require
  /// filesystem confirmation can pass `verifyDisk: true`.
  File? peekCachedMediaSync(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    bool exactQuality = false,
    bool verifyDisk = false,
  }) {
    if (_closed) return null;
    final instance = _source.store.executionInstanceOrNull(ref.work.instanceId);
    if (instance == null || !instance.enabled) return null;
    final snapshot = _source._contexts.capture(instance);
    final activationEpoch = _source.packages.activationEpoch(instance.pluginId);
    final generation = _fingerprintGeneration(snapshot);
    final directKey = _mediaCacheKey(ref);
    final hintLocator = _locatorFromHint(hint);
    final hintKind = hint?['kind'] is String ? hint!['kind'] as String : null;
    final candidateKey = _cachedMedia.containsKey(directKey)
        ? directKey
        : _lookupCachedKeyByLocator(
            snapshot.mediaKey,
            ref.id,
            hintLocator,
            expectedKind: hintKind,
          );
    if (candidateKey == null) return null;
    final file = _cachedMedia[candidateKey];
    final resource = _cachedMediaResources[candidateKey];
    final cachedContext = _cachedMediaContexts[candidateKey];
    final cachedQuality = _cachedMediaQualities[candidateKey];
    if (file == null ||
        resource == null ||
        cachedContext != snapshot.mediaKey ||
        resource.activationEpoch != activationEpoch ||
        resource.generation != generation ||
        !_source._contexts.canAdvanceCredentials(resource.snapshot) ||
        (exactQuality && cachedQuality != ref.quality) ||
        !SourceMediaItem.fromJson({
          'mimeType': resource.mimeType,
        }).imageSupported) {
      return null;
    }
    if (!verifyDisk) return file;
    try {
      return file.existsSync() ? file : null;
    } on FileSystemException {
      return null;
    }
  }

  ({File file, String kind})? _coverCandidate(SourceWork work) {
    final declared = work.declaredMangaCover;
    for (final asset in declared == null ? work.assets : [declared]) {
      for (final quality in ['thumbnail', 'medium', 'large', 'original']) {
        final key = '${work.instanceId}/${work.id}/${asset['id']}/$quality';
        final file = _cachedMedia[key], resource = _cachedMediaResources[key];
        if (file == null ||
            resource == null ||
            !_source._contexts.canAdvanceCredentials(resource.snapshot) ||
            !SourceMediaItem.fromJson({
              'mimeType': resource.mimeType,
            }).imageSupported) {
          continue;
        }
        try {
          if (file.existsSync() && file.lengthSync() <= 8 * 1024 * 1024) {
            return (file: file, kind: resource.kind);
          }
        } on FileSystemException {
          // Cache eviction can remove the candidate between the two checks.
        }
      }
    }
    return null;
  }

  File? cachedCover(SourceWork work) => _coverCandidate(work)?.file;

  String? cachedCoverKind(SourceWork work) => _coverCandidate(work)?.kind;

  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    SourceWork? acceptedWork,
    bool viewer = false,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
    bool exactQuality = false,
    Set<String>? allowedKinds,
    void Function(String?)? onMimeType,
    AnimationPreroll? preroll,
    Future<Map<String, dynamic>?> Function(CancelToken)? recover,
    bool coverOnly = false,
  }) async {
    if (cancellation is ThumbnailReadToken &&
        ref.quality == 'thumbnail' &&
        acceptedWork == null &&
        !fresh &&
        expectedMimeType == null &&
        !exactQuality &&
        onProgress == null &&
        allowedKinds == null &&
        onMimeType == null &&
        preroll == null) {
      final id = ref.work.instanceId;
      final instance = _source._contexts.requireInstance(id);
      final origin = _source._contexts.capture(instance);
      final generation = _fingerprintGeneration(origin);
      // Freeze the address before waiting. A newer authorized hint is a
      // distinct request even when work and quality have not changed.
      final encoded = jsonEncode(hint);
      final identity = (
        origin.bindingKey,
        origin.credentials,
        generation,
        ref.work.id,
        ref.id,
        ref.variantId,
        cancellation.coverOnly,
        encoded,
      );
      return _thumbnails.run(id, identity, cancellation, (token) {
        if (!_source._contexts.isCurrent(origin) ||
            _fingerprintGeneration(origin) != generation) {
          throw const PluginExecutionException(
            '媒体访问权限或账号已变化',
            code: 'auth_changed',
          );
        }
        return media(
          ref,
          hint: hint == null ? null : jsonMap(jsonDecode(encoded)),
          cancellation: token,
          recover: cancellation.recover,
          coverOnly: cancellation.coverOnly,
        );
      });
    }
    final span = _source.diagnostics.begin(
      ref.work.instanceId,
      'readMedia',
      DiagnosticPhase.media,
    );
    final snapshot =
        span != null && _source.store.metadata(ref.work.instanceId) != null
        ? _source._contexts.capture(
            _source._contexts.requireInstance(ref.work.instanceId),
          )
        : null;
    var outcome = DiagnosticOutcome.success, hit = false;
    String? code;
    try {
      return await _readMedia(
        ref,
        recover: recover,
        coverOnly: coverOnly,
        hint: hint,
        acceptedWork: acceptedWork,
        viewer: viewer,
        cancellation: cancellation,
        onProgress: onProgress,
        fresh: fresh,
        expectedMimeType: expectedMimeType,
        exactQuality: exactQuality,
        allowedKinds: allowedKinds == null
            ? null
            : Set.unmodifiable(allowedKinds),
        onMimeType: onMimeType,
        onCacheHit: () => hit = true,
        preroll: preroll,
      );
    } catch (error) {
      outcome = _source.diagnosticOutcome(error);
      code = _source.diagnosticErrorCode(error);
      rethrow;
    } finally {
      _source.diagnostics.end(
        span,
        outcome,
        current:
            snapshot != null &&
            _source._contexts.canAdvanceCredentials(snapshot),
        cacheHit: hit,
        errorCode: code,
        cancellationReason: outcome == DiagnosticOutcome.cancelled
            ? 'unspecified'
            : null,
      );
    }
  }

  Future<File> _readMedia(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    SourceWork? acceptedWork,
    bool viewer = false,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
    required void Function() onCacheHit,
    Future<Map<String, dynamic>?> Function(CancelToken)? recover,
    bool coverOnly = false,
    bool exactQuality = false,
    Set<String>? allowedKinds,
    void Function(String?)? onMimeType,
    AnimationPreroll? preroll,
  }) async {
    void checkKind(String kind) {
      if (allowedKinds != null && !allowedKinds.contains(kind)) {
        throw const PluginExecutionException(
          '目标来源当前不支持此操作',
          code: 'unsupported',
          messageKey: 'rTargetSourceDoesNotSupportThisAction316',
        );
      }
    }

    if (cancellation?.isCancelled == true && acceptedWork != null) {
      _acceptedWorks[acceptedWork] = null;
    }
    final instance = _source._contexts.requireInstance(ref.work.instanceId);
    var snapshot = _source._contexts.capture(instance);
    // Register before the first await: a disable/restore roundtrip while the
    // plugin loads must remain visible even if the final binding is identical.
    final fingerprintGeneration = _fingerprintGeneration(snapshot);
    final activationEpoch = _source.packages.activationEpoch(instance.pluginId);
    void checkCurrent({bool acceptCredentials = false}) {
      if (_closed) {
        throw const PluginExecutionException('请求已取消', code: 'cancelled');
      }
      final valid = acceptCredentials
          ? _source._contexts.canAdvanceCredentials(snapshot)
          : _source._contexts.isCurrent(snapshot);
      if (!valid) {
        throw const PluginExecutionException(
          '媒体访问权限或账号已变化',
          code: 'auth_changed',
        );
      }
    }

    void acceptResolvedCredentials() {
      // Only a successful guarded plugin call may advance this intent's
      // credential revision, for example after its normal token renewal.
      checkCurrent(acceptCredentials: true);
      snapshot = _source._contexts.capture(instance);
    }

    if (!instance.enabled) {
      throw const PluginExecutionException('此来源已禁用', code: 'disabled');
    }
    final waiting = PluginCancellation();
    if (cancellation != null) {
      unawaited(cancellation.whenCancel.then((_) => waiting.cancel()));
      if (cancellation.isCancelled) waiting.cancel();
    }
    final source = await waiting.wait(_source.package(instance.pluginId));
    checkCurrent();
    if (!fresh &&
        expectedMimeType == null &&
        acceptedWork != null &&
        hint == null) {
      hint = _acceptedResource(acceptedWork, ref, source);
      if (viewer && hint == null && _renewed[acceptedWork] != null) {
        hint = _acceptedResource(_renewed[acceptedWork]!, ref, source);
      }
      if (exactQuality && hint?['quality'] != ref.quality) {
        // An accepted detail may carry legacy, unlabelled resources or a
        // differently labelled fallback. Give live resolution a chance to prove
        // quality rather than assuming the detail's requested variant label.
        hint = null;
      }
    }
    final key = _mediaCacheKey(ref);
    final futureKey = '$key#${sha256.convert(utf8.encode(snapshot.mediaKey))}';
    if (!fresh && expectedMimeType == null) {
      // Keep one immutable file/descriptor/context/quality pairing across awaits.
      // A concurrent fresh read can replace this key without changing account.
      final hintLocator = _locatorFromHint(hint);
      final hintKind = hint?['kind'] is String ? hint!['kind'] as String : null;
      final lookupKey = _cachedMedia.containsKey(key)
          ? key
          : _lookupCachedKeyByLocator(
              snapshot.mediaKey,
              ref.id,
              hintLocator,
              expectedKind: hintKind,
            );
      final cached = lookupKey == null ? null : _cachedMedia[lookupKey];
      final resource = lookupKey == null
          ? null
          : _cachedMediaResources[lookupKey];
      final cachedContext = lookupKey == null
          ? null
          : _cachedMediaContexts[lookupKey];
      final cachedQuality = lookupKey == null
          ? null
          : _cachedMediaQualities[lookupKey];
      final exists = cached != null && await cached.exists();
      if (cached != null &&
          cachedContext == snapshot.mediaKey &&
          exists &&
          (!exactQuality || cachedQuality == ref.quality)) {
        if (resource == null ||
            !await waiting.wait(
              _source.platform.canReadCachedMedia(
                source.manifest,
                instance,
                WorkRef(instance.id, resource.locator),
                resource.kind,
              ),
            )) {
          throw const PluginExecutionException('媒体读取权限已失效', code: 'permission');
        }
        waiting.check();
        checkCurrent();
        checkKind(resource.kind);
        onCacheHit();
        onMimeType?.call(resource.declaredMimeType);
        return cached;
      }
      // A quality mismatch is not a reusable strict hit, but the file can still
      // serve browsing and active leases. Re-resolve without deleting it.
      if (lookupKey != null &&
          cached != null &&
          _cachedMedia[lookupKey] == cached &&
          !exists &&
          _cachedMediaContexts[lookupKey] == snapshot.mediaKey) {
        _removeCachedMedia(lookupKey);
        if (lookupKey == key) _media.remove(futureKey);
      }
    }
    Future<File> load(CancelToken token) async {
      String? resolvedQuality;
      final assetKey = jsonEncode([ref.work.instanceId, ref.work.id, ref.id]);
      _CachedMediaResource? resolved;
      Future<File?> reuse(MediaResource resource) async {
        if (fresh ||
            expectedMimeType != null ||
            ref.variantId != null ||
            !SourceMediaItem.fromJson({
              'mimeType': resource.mimeType,
            }).imageSupported) {
          return null;
        }
        // Match both the authorized descriptor and actual quality evidence.
        // Ordinary browsing must not relabel reused unknown bytes as original,
        // since a later strict request could then trust that cached label.
        for (final quality in ['thumbnail', 'medium', 'large', 'original']) {
          final candidate =
              '${ref.work.instanceId}/${ref.work.id}/${ref.id}/$quality';
          final descriptor = _cachedMediaResources[candidate];
          final file = _cachedMedia[candidate];
          if (file == null ||
              _cachedMediaQualities[candidate] != resolvedQuality ||
              descriptor?.asset != assetKey ||
              descriptor?.declaredMimeType != resolved!.declaredMimeType ||
              descriptor?.descriptor != resolved!.descriptor ||
              _cachedMediaContexts[candidate] != snapshot.mediaKey) {
            continue;
          }
          final cache = await _prepareUsedCache();
          waiting.check();
          checkCurrent();
          final CacheLease lease;
          try {
            lease = cache.retain(file);
          } on FileSystemException {
            continue;
          }
          try {
            if (!await file.exists()) continue;
            if (!await waiting.wait(
              _source.platform.canReadCachedMedia(
                source.manifest,
                instance,
                WorkRef(instance.id, resource.locator),
                resource.kind,
              ),
            )) {
              throw const PluginExecutionException(
                '媒体读取权限已失效',
                code: 'permission',
              );
            }
            waiting.check();
            checkCurrent();
            onCacheHit();
            return file;
          } finally {
            lease.release();
          }
        }
        return null;
      }

      // A public snapshot has no signed URL. Give its live head one
      // bounded chance only on a cache miss and before per-work resolution.
      if (hint == null && recover != null) {
        hint = await recover(token);
        waiting.check();
        checkCurrent();
      }
      if (coverOnly && hint == null) {
        throw const PluginExecutionException('暂时没有可用封面', code: 'missing_cover');
      }
      // Wait until after local cache checks. The operation executor shares
      // a cold detail across pages, with independent subscriber cancellation.
      // Skip speculative hydration when three quality variants per page
      // would exceed the receipt's bounded resource count.
      if (viewer &&
          acceptedWork != null &&
          hint == null &&
          acceptedWork.assets.length * 3 <= _maxAcceptedResources) {
        final read = PluginCancellation();
        unawaited(token.whenCancel.then((_) => read.cancel()));
        if (token.isCancelled) read.cancel();
        final detail = await _source.getWork(ref.work, cancellation: read);
        waiting.check();
        acceptResolvedCredentials();
        hint = _acceptedResource(detail, ref, source);
        if (hint != null) _renewed[acceptedWork] = detail;
      }
      final reusePackage =
          !fresh &&
          expectedMimeType == null &&
          (ref.quality == 'thumbnail' || viewer || acceptedWork != null) &&
          _source.cachedDescription(instance.id)?.reuseImagePreviews == true;
      Future<File> fetch(Map<String, dynamic>? candidate) => _loadMedia(
        ref,
        candidate,
        token,
        onProgress,
        checkCurrent,
        acceptResolvedCredentials,
        expectedMimeType,
        (resource, declaredMimeType, manifest) {
          checkKind(resource.kind);
          resolved = (
            kind: resource.kind,
            locator: resource.locator,
            asset: assetKey,
            descriptor: _resourceDescriptor(resource),
            mimeType: resource.mimeType,
            declaredMimeType: declaredMimeType,
            snapshot: snapshot,
            manifest: _fingerprintManifest(
              instance.pluginId,
              activationEpoch,
              manifest,
            ),
            activationEpoch: activationEpoch,
            generation: fingerprintGeneration,
          );
        },
        exactQuality,
        (quality) => resolvedQuality = quality,
        reuse,
        preroll,
        reusePackage &&
                candidate != null &&
                activationEpoch ==
                    _source.packages.activationEpoch(instance.pluginId)
            ? source
            : null,
      );
      late final File file;
      try {
        file = await fetch(hint);
      } on _MissingThumbnail catch (missing) {
        waiting.check();
        checkCurrent();
        file = await fetch(missing.fallback);
      }
      waiting.check();
      checkCurrent();
      if (expectedMimeType == null) {
        final previousContext = _cachedMediaContexts[key];
        final previousResource = _cachedMediaResources[key];
        if (previousContext != null &&
            previousResource != null &&
            previousResource.locator.isNotEmpty) {
          final byLocator = _cachedByLocator[previousContext];
          if (byLocator != null && byLocator[previousResource.locator] == key) {
            byLocator.remove(previousResource.locator);
            if (byLocator.isEmpty) _cachedByLocator.remove(previousContext);
          }
        }
        _cachedMedia[key] = file;
        _cachedMediaContexts[key] = snapshot.mediaKey;
        _cachedMediaResources[key] = resolved!;
        _cachedMediaQualities[key] = resolvedQuality;
        _indexCachedMedia(key, snapshot.mediaKey, ref.id, resolved!);
      }
      onMimeType?.call(resolved!.declaredMimeType);
      return file;
    }

    if (!fresh &&
        cancellation == null &&
        allowedKinds == null &&
        expectedMimeType == null &&
        onMimeType == null) {
      final pending = _media[futureKey];
      if (pending != null) return pending;
      late final Future<File> request;
      request = _trackLoad(CancelToken(), load).whenComplete(() {
        if (identical(_media[futureKey], request)) _media.remove(futureKey);
      });
      _media[futureKey] = request;
      return request;
    }
    return _trackLoad(cancellation ?? CancelToken(), load);
  }

  Future<File> _loadMedia(
    AssetRef ref,
    Map<String, dynamic>? hint,
    CancelToken cancel,
    void Function(int, int)? onProgress,
    void Function() checkContext,
    void Function() acceptResolvedCredentials,
    String? expectedMimeType,
    void Function(MediaResource, String?, PluginManifest) resolved,
    bool exactQuality,
    void Function(String?) resolvedQuality,
    Future<File?> Function(MediaResource) reuse,
    AnimationPreroll? preroll,
    SourcePackage? prepared,
  ) async {
    final instance = _source._contexts.requireInstance(ref.work.instanceId);
    final execution = PluginCancellation();
    void checkCurrent() {
      execution.check();
      checkContext();
    }

    unawaited(cancel.whenCancel.then((_) => execution.cancel()));
    if (cancel.isCancelled) execution.cancel();
    final source = prepared ?? await _source.package(instance.pluginId);
    checkCurrent();
    final raw =
        hint ??
        await _source.call(ref.work.instanceId, 'resolveMedia', {
          'id': ref.id,
          'assetId': ref.id,
          'workId': ref.work.id,
          'quality': ref.quality,
          if (ref.variantId != null) 'variantId': ref.variantId,
          if (ref.variantId != null) 'purpose': 'download',
        }, cancellation: execution);
    execution.check();
    if (hint == null) acceptResolvedCredentials();
    checkCurrent();
    final resource = _validatedMediaResource(raw, quality: ref.quality);
    final actualQuality = raw['quality'] as String?;
    if (exactQuality && (actualQuality == null || actualQuality.isEmpty)) {
      throw const PluginExecutionException(
        '无法确认图片实际质量，请更新来源插件后重试',
        code: 'quality_unverified',
      );
    }
    if (exactQuality && actualQuality != ref.quality) {
      throw const PluginExecutionException(
        '请求的图片质量不可用，请明确选择其他质量',
        code: 'quality',
      );
    }
    resolvedQuality(actualQuality);
    final video = sourceHostPlayableMimeTypes.contains(resource.mimeType);
    if (expectedMimeType != null && resource.mimeType != expectedMimeType) {
      throw const PluginExecutionException('视频格式已变化，请重新选择版本保存', code: 'media');
    }
    if (ref.variantId != null && !video) {
      throw const PluginExecutionException('视频解析返回了不匹配的文件类型', code: 'media');
    }
    final limit = preroll != null && ref.quality == 'animation'
        ? AnimationPreroll.archiveLimit
        : (video ? 512 : 160) * 1024 * 1024;
    final permission = _sourceMediaPermissions[resource.kind]!;
    if (!source.manifest.permissions.contains(permission)) {
      throw const PluginExecutionException('媒体类型超出插件授权', code: 'permission');
    }
    resolved(resource, raw['mimeType'] as String?, source.manifest);
    if (resource.kind != 'http') {
      await _prepareUsedCache();
      return _source.platform.readMedia(
        instance,
        resource,
        cancel,
        onProgress: onProgress,
      );
    }
    var uri = Uri.parse(resource.locator);
    var domainAuth = _source.bridge.checkUri(source.manifest, instance, uri);
    final reused = await reuse(resource);
    checkCurrent();
    if (reused != null) return reused;
    final headers = {...resource.headers};
    if (!domainAuth.allowCredentials) {
      SourceHostBridge.stripCredentialHeaders(headers);
    }
    if (preroll != null && ref.quality == 'animation') {
      headers.removeWhere((name, _) => name.toLowerCase() == 'accept-encoding');
      headers['accept-encoding'] = 'identity';
    }
    final temp = await getTemporaryDirectory();
    final target = File(
      '${temp.path}/source-media-${sha256.convert(utf8.encode('${ref.toJson()}'))}-${DateTime.now().microsecondsSinceEpoch}',
    );
    final cache = await _prepareUsedCache();
    cache.register(
      target,
      CacheCategory.browsing,
      instanceId: ref.work.instanceId,
    );
    final lease = cache.retain(target);
    try {
      for (var count = 0; count < 5; count++) {
        checkCurrent();
        final response = await _source.bridge.http.getUri<ResponseBody>(
          uri,
          options: Options(
            responseType: ResponseType.stream,
            headers: headers,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 600,
          ),
          cancelToken: cancel,
        );
        try {
          checkCurrent();
        } catch (_) {
          await response.data?.stream.listen((_) {}).cancel();
          rethrow;
        }
        final status = response.statusCode ?? 500;
        if (status >= 300 && status < 400) {
          if (!domainAuth.allowRedirects) {
            await response.data!.stream.listen((_) {}).cancel();
            throw const PluginExecutionException(
              '此请求不允许重定向，请核对来源协议',
              code: 'redirect',
            );
          }
          final location = response.headers.value('location');
          if (location == null) {
            throw const PluginExecutionException('媒体重定向缺少地址', code: 'media');
          }
          final next = uri.resolve(location);
          domainAuth = _source.bridge.checkUri(source.manifest, instance, next);
          if (next.origin != uri.origin || !domainAuth.allowCredentials) {
            SourceHostBridge.stripCredentialHeaders(headers);
          }
          await response.data!.stream.listen((_) {}).cancel();
          uri = next;
          continue;
        }
        if (status >= 400) {
          await response.data!.stream.listen((_) {}).cancel();
          // Only an absent CDN rendition may use the plugin's same-origin
          // alternative. Re-enter normal validation without inherited headers.
          if ((status == 404 || status == 410) &&
              !exactQuality &&
              !video &&
              ref.quality == 'thumbnail' &&
              raw['quality'] == 'thumbnail' &&
              raw['thumbnailFallback'] is Map &&
              resource.headers.isEmpty) {
            final fallback = jsonMap(raw['thumbnailFallback']);
            final alternate = Uri.tryParse('${fallback['locator']}');
            if (fallback['kind'] == 'http' &&
                fallback['quality'] == 'original' &&
                fallback['mimeType'] == resource.mimeType &&
                alternate != null &&
                alternate.scheme == 'https' &&
                alternate.hasAuthority &&
                alternate.userInfo.isEmpty &&
                alternate.origin == Uri.parse(resource.locator).origin &&
                alternate.toString() != resource.locator) {
              throw _MissingThumbnail({
                'kind': 'http',
                'locator': alternate.toString(),
                'quality': 'original',
                'mimeType': resource.mimeType,
              });
            }
          }
          throw PluginExecutionException(
            status == 401 ? '媒体认证已过期，请重试' : '媒体读取失败（$status）',
            code: status == 401 ? 'auth' : 'media',
          );
        }
        final total =
            int.tryParse(response.headers.value('content-length') ?? '') ?? -1;
        final encodings = preroll == null
            ? null
            : response.headers['content-encoding'];
        final identityEncoding =
            encodings == null || encodings.singleOrNull == 'identity';
        final etag = preroll == null
            ? null
            : response.headers['etag']?.singleOrNull;
        if (total > limit) {
          await response.data!.stream.listen((_) {}).cancel();
          throw const PluginExecutionException('文件超过当前保存大小限制', code: 'media');
        }
        if (video && status != 200) {
          await response.data!.stream.listen((_) {}).cancel();
          throw const PluginExecutionException('视频保存未返回完整文件', code: 'media');
        }
        if (video &&
            response.headers
                    .value('content-type')
                    ?.split(';')
                    .first
                    .trim()
                    .toLowerCase() !=
                resource.mimeType) {
          await response.data!.stream.listen((_) {}).cancel();
          throw const PluginExecutionException('视频响应格式不匹配，请重试', code: 'media');
        }
        final startup =
            preroll != null &&
                ref.quality == 'animation' &&
                status == 200 &&
                (total < 0 || total > AnimationPreroll.tailLimit)
            ? preroll
            : null;
        preroll?.trace.mark('archive_headers', count: total < 0 ? null : total);
        if (preroll != null && startup == null) {
          preroll.trace.mark(
            'preroll_fallback',
            kind: status != 200 ? 'status' : 'small_archive',
          );
        }
        final String? rangeSkip;
        if (!identityEncoding) {
          rangeSkip = 'encoding';
        } else if (total <= 512 * 1024) {
          rangeSkip = total < 0 ? 'unknown_size' : 'small_archive';
        } else if (etag == null) {
          rangeSkip = 'missing_etag';
        } else {
          rangeSkip = _strongAnimationTag.hasMatch(etag) ? null : 'weak_etag';
        }
        final tail = startup != null && rangeSkip == null
            ? CancelToken()
            : null;
        if (startup != null) {
          startup.guardPublication(() {
            if (cancel.isCancelled) execution.cancel();
            checkCurrent();
          });
          if (tail == null) {
            // This reader consumes just the bytes already flowing into the
            // ordinary cache file. A separate HTTP object cannot supply them.
            startup.trace.mark('preroll_same_response', kind: rangeSkip);
            unawaited(startup.acceptSameResponse());
          } else {
            unawaited(cancel.whenCancel.then((_) => tail.cancel()));
            unawaited(
              _readAnimationTail(uri, headers, total, etag!, tail, () {
                checkCurrent();
                _source.bridge.checkUri(source.manifest, instance, uri);
              }, startup),
            );
          }
        }
        var received = 0;
        final sink = target.openWrite();
        try {
          await for (final chunk in response.data!.stream) {
            checkCurrent();
            if (cancel.isCancelled) {
              throw const PluginExecutionException('下载已取消', code: 'cancelled');
            }
            received += chunk.length;
            if (received > limit) {
              throw const PluginExecutionException('媒体超过当前读取限制', code: 'media');
            }
            sink.add(chunk);
            startup?.add(chunk);
            if (video) await sink.flush();
            onProgress?.call(received, total);
          }
          if (preroll != null &&
              identityEncoding &&
              total >= 0 &&
              status == 200 &&
              received != total) {
            throw const PluginExecutionException('动图下载未完成，请重试', code: 'media');
          }
          await sink.flush();
        } finally {
          tail?.cancel();
          startup?.close();
          await sink.close();
        }
        checkCurrent();
        return target;
      }
      throw const PluginExecutionException('媒体重定向次数过多', code: 'media');
    } catch (error) {
      if (await target.exists()) {
        await target.delete();
      }
      await cache.forget(target);
      if (error is PluginExecutionException && error.code == 'auth') {
        checkCurrent();
        await _source.invalidateAccount(ref.work.instanceId);
      }
      rethrow;
    } finally {
      lease.release();
    }
  }

  static final _strongAnimationTag = RegExp(r'^"[\x21\x23-\x7e]{1,510}"$');

  /// The full download already verified this final URI and its grants. Do not
  /// follow another redirect or combine ranges from a different representation.
  Future<void> _readAnimationTail(
    Uri uri,
    Map<String, String> headers,
    int total,
    String etag,
    CancelToken cancel,
    void Function() checkCurrent,
    AnimationPreroll preroll,
  ) async {
    final start = total - AnimationPreroll.tailLimit;
    final end = total - 1;
    final rangeHeaders = {...headers}
      ..removeWhere(
        (name, _) => {'range', 'if-range'}.contains(name.toLowerCase()),
      )
      ..['range'] = 'bytes=$start-$end'
      ..['if-range'] = etag;
    try {
      checkCurrent();
      final response = await _source.bridge.http.getUri<ResponseBody>(
        uri,
        options: Options(
          responseType: ResponseType.stream,
          headers: rangeHeaders,
          receiveTimeout: const Duration(seconds: 4),
          followRedirects: false,
          validateStatus: (_) => true,
        ),
        cancelToken: cancel,
      );
      final encoding = response.headers.value('content-encoding');
      final body = response.data!;
      if (cancel.isCancelled ||
          response.statusCode != 206 ||
          response.headers.value('etag') != etag ||
          response.headers.value('content-range') !=
              'bytes $start-$end/$total' ||
          encoding != null && encoding != 'identity') {
        await body.stream.listen((_) {}).cancel();
        throw const FormatException('Unverified animation range');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in body.stream) {
        checkCurrent();
        if (cancel.isCancelled ||
            bytes.length + chunk.length > AnimationPreroll.tailLimit) {
          throw const FormatException('Unverified animation range');
        }
        bytes.add(chunk);
      }
      checkCurrent();
      if (cancel.isCancelled || bytes.length != AnimationPreroll.tailLimit) {
        throw const FormatException('Unverified animation range');
      }
      preroll.trace.mark('archive_tail_valid');
      await preroll.acceptTail(bytes.takeBytes(), total);
    } catch (_) {
      if (!cancel.isCancelled) {
        preroll.trace.mark('preroll_fallback', kind: 'range');
      }
      preroll.close();
    }
  }
}

/// Weakly attached only to an accepted detail or list cover. Resources are
/// detached JSON, bounded to 64 KiB, and expire without extending on reads.
class _AcceptedWorkResources {
  _AcceptedWorkResources(
    this.ref,
    this.instanceToken,
    this.activationRevision,
    this.digest,
    this.context,
    this.snapshot,
    this.expires,
    this.resources,
  );
  final WorkRef ref;
  final Object instanceToken;
  final int activationRevision;
  final String digest, context;
  final _SourceExecutionSnapshot snapshot;
  final Duration expires;
  final Map<String, String> resources;
}
