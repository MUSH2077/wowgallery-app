part of 'source_registry.dart';

/// Ephemeral host proof for inspecting exact tracks. It contains no public
/// transport handles and never authorizes publishing an unchecked file.
final class PreparedVideoSave {
  PreparedVideoSave._(
    this.selection,
    this.catalog,
    this.principalHash,
    this._check,
  );
  final VideoSaveSelection selection;
  final SourceMediaCatalog catalog;
  final String principalHash;
  final void Function(PreparedVideoSave) _check;

  /// Fresh, independent source statements; neither authorizes a complete save.
  SourceMediaDurationObservation? get assetDurationObservation =>
      catalog.saving?.assetDuration;
  SourceMediaDurationObservation? get playbackDurationObservation =>
      catalog.saving?.playbackDuration;

  void checkCurrent() => _check(this);
}

/// Nonlocator metadata for the host's owned-file inspector. This observation
/// grants no transport, native, publication or import/recovery authority.
final class VideoSaveTrackDescription {
  const VideoSaveTrackDescription._(
    this.format,
    this.initializationRange,
    this.indexRange,
  );
  final SourceMediaFormat format;
  final String initializationRange, indexRange;
}

/// A short-lived private offer from one accepted catalog call.
final class _PreparedDashOffer {
  _PreparedDashOffer(
    this._tracks,
    this._byProfile,
    this.expires,
    Duration now,
  ) {
    _timer = Timer(expires - now, discard);
  }

  static const lifetime = Duration(seconds: 10);
  static const maxProfiles = 8;
  final Duration expires;
  late final Timer _timer;
  Map<String, dynamic>? _tracks;
  Map<String, dynamic>? _byProfile;

  void discard() {
    _timer.cancel();
    _tracks = null;
    _byProfile = null;
  }

  Map<String, dynamic>? take(Duration now, String? profileId) {
    if (now >= expires) {
      discard();
      return null;
    }
    final matching = _byProfile?.remove(profileId);
    if (matching is Map<String, dynamic>) return matching;
    final legacyProfile = jsonMap(_tracks?['video'])['profileId'];
    if (profileId != null &&
        legacyProfile != null &&
        legacyProfile != profileId) {
      return null;
    }
    final result = _tracks;
    _tracks = null;
    return result;
  }

  bool hasProfile(Duration now, String? profileId) {
    final profiles = _byProfile;
    if (now >= expires || profiles == null) return false;
    final utc = DateTime.now().millisecondsSinceEpoch;
    bool valid(Object? offer) =>
        offer is Map<String, dynamic> &&
        offer['validUntilMs'] is int &&
        (offer['validUntilMs'] as int) > utc;
    return profileId == null
        ? profiles.values.any(valid)
        : valid(profiles[profileId]);
  }
}

/// Registry operations needed for guarded media reads and playback sessions.
/// Keeping this private preserves the host and plugin public interfaces.
abstract interface class _SourcePlaybackAccess {
  _SourceExecutionContexts get _contexts;
  _SourceOperationExecutor get _execution;
  Future<void>? get _cacheDisposal;
  SourceStore get store;
  PluginPackages get packages;
  SourceHostBridge get bridge;
  PlatformSourceBridge get platform;
  Duration Function()? get mediaResourceClock;
  bool accountNeedsLogin(String id);
  String? _knownIdentity(String id, String field);
  Future<String?> knownInteractionAccount(String id, String credential);
  Future<SourcePackage> package(String id);
  SourceDescription? _playbackDescription(String id, {required bool consume});
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  });
  Future<SourceDescription> _describeForTransport(
    String id, {
    required SourcePackage package,
    required _SourceExecutionSnapshot snapshot,
    required VideoPlaybackTrace trace,
    PluginCancellation? cancellation,
  });
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  });
}

/// Owns guarded catalogs, playback handles and their per-instance lifetimes.
class _SourcePlaybackSessions {
  _SourcePlaybackSessions(this._source);
  final _SourcePlaybackAccess _source;
  late final resources = _PlaybackResources(_source);
  final Map<String, Set<PlaybackSession>> _playbacks = {};
  final _catalogContexts =
      Expando<
        ({_SourceExecutionSnapshot snapshot, PluginCancellation? cancellation})
      >();
  final _preparedDash = Expando<_PreparedDashOffer>();
  final _routeCatalogs =
      Expando<({Map<String, dynamic> raw, Duration requestedAt})>();
  final _preparedDashClock = Stopwatch()..start();
  Duration get _preparedDashNow =>
      _source.mediaResourceClock?.call() ?? _preparedDashClock.elapsed;
  final _acceptedDetails =
      Expando<
        ({
          String encoded,
          String context,
          _SourceExecutionSnapshot snapshot,
          Duration expires,
        })
      >();

  // The host offers bounded media membership and source extensions from the
  // actual accepted detail. UI copies and list summaries have no proof.
  String? _encodeDetail(SourceWork work) {
    final assets = work.assets;
    if (work.type != 'video' ||
        !work.mediaComplete ||
        assets.length > 128 ||
        !work.mediaItems.any((item) => item.hasFormatCatalog)) {
      return null;
    }
    final payload = jsonEncode({
      'id': work.id,
      'extensions': work.extensions,
      'assets': [
        for (final asset in assets)
          {
            'id': asset['id'],
            'formatCatalog': SourceMediaItem.fromJson(asset).hasFormatCatalog,
            'extensions': jsonMap(asset['extensions']),
          },
      ],
    });
    return utf8.encode(payload).length <= 64 * 1024 ? payload : null;
  }

  void acceptDetail(
    SourceWork work,
    String context,
    _SourceExecutionSnapshot snapshot,
  ) {
    try {
      final encoded = _encodeDetail(work);
      if (encoded == null) return;
      _acceptedDetails[work] = (
        encoded: encoded,
        context: context,
        snapshot: snapshot,
        expires: _preparedDashNow + const Duration(seconds: 10),
      );
    } on FormatException {
      // Malformed optional metadata cannot fail the already accepted detail.
    } on JsonUnsupportedObjectError {
      return;
    } on TypeError {
      return;
    }
  }

  bool hasAcceptedDetail(SourceWork work) => _acceptedDetails[work] != null;

  /// Holds a detached, single-use catalog on the exact verified detail object.
  /// Stream URLs stay in the playback module and retain the original lifetime.
  void acceptRouteCatalog(
    SourceWork work,
    AssetRef ref,
    SourcePackage source,
    Map<String, dynamic> raw,
    Duration requestedAt,
  ) {
    if (raw['workId'] != ref.work.id ||
        raw['assetId'] != ref.id ||
        (raw['preparedPlayback'] is! Map &&
            jsonMap(raw['preparedPlaybackByProfile']).isEmpty) ||
        raw['sourcePreview'] == true ||
        raw['sourceEncrypted'] == true ||
        _preparedDashNow >= requestedAt + _PreparedDashOffer.lifetime ||
        _playbackDetail(work, ref, source) == null) {
      return;
    }
    try {
      final encoded = jsonEncode(raw);
      if (utf8.encode(encoded).length > 256 * 1024) return;
      _routeCatalogs[work] = (
        raw: jsonMap(jsonDecode(encoded)),
        requestedAt: requestedAt,
      );
    } on JsonUnsupportedObjectError {
      // Optional preparation can never fail the underlying detail.
    }
  }

  SourceDescription? _descriptionFromDetail(
    SourceWork? work,
    AssetRef ref,
    SourcePackage source, {
    required bool consume,
  }) {
    if (work == null ||
        VideoPlaybackTrace.skipPlaybackDescriptionReuse ||
        VideoPlaybackTrace.skipLoadedPlaybackDetail ||
        !source.manifest.requiredHostCapabilities.contains(
          'media.playbackDetailReuse',
        ) ||
        _playbackDetail(work, ref, source) == null) {
      return null;
    }
    return _source._playbackDescription(ref.work.instanceId, consume: consume);
  }

  Future<SourceDescription> descriptionForPlayback(
    SourceWork work,
    AssetRef ref, {
    PluginCancellation? cancellation,
  }) async {
    final id = ref.work.instanceId;
    final trace = VideoPlaybackTrace('player_description');
    SourceDescription? reused;
    if (hasAcceptedDetail(work) &&
        !VideoPlaybackTrace.skipPlaybackDescriptionReuse) {
      final pending = _source.package(_source.store.find(id).pluginId);
      final source = await (cancellation?.wait(pending) ?? pending);
      cancellation?.check();
      reused = _descriptionFromDetail(work, ref, source, consume: false);
    }
    final description =
        reused ?? await _source.descriptionFor(id, cancellation: cancellation);
    trace.mark('ready', kind: reused == null ? 'live' : 'reused');
    return description;
  }

  Map<String, dynamic>? _playbackDetail(
    SourceWork work,
    AssetRef ref,
    SourcePackage source,
  ) {
    final proof = _acceptedDetails[work];
    if (proof == null ||
        _preparedDashNow >= proof.expires ||
        work.id != ref.work.id ||
        work.instanceId != ref.work.instanceId ||
        !_source._contexts.isCurrent(proof.snapshot) ||
        _source._contexts.executionContext(ref.work.instanceId, source) !=
            proof.context) {
      return null;
    }
    try {
      if (_encodeDetail(work) != proof.encoded) return null;
      final saved = jsonMap(jsonDecode(proof.encoded));
      final matching = jsonMaps(
        saved['assets'],
      ).where((item) => item['id'] == ref.id).toList();
      if (matching.length != 1 || matching.single['formatCatalog'] != true) {
        return null;
      }
      return {
        ...saved,
        'assets': [matching.single],
      };
    } on FormatException {
      return null;
    } on JsonUnsupportedObjectError {
      return null;
    } on TypeError {
      return null;
    }
  }

  // Addresses stay in this Registry's private proof store; durable selections
  // and the exposed preparation contain only metadata. No transfer starts here.
  final _savePreparations =
      Expando<
        ({
          SourceDashMedia media,
          void Function() check,
          void Function() executionCheck,
        })
      >();

  /// Local execution continuity only. Trusted credential renewal may advance;
  /// resource requests still use the original strict preparation guard.
  void checkVideoSaveExecutionCurrent(PreparedVideoSave prepared) {
    final proof = _savePreparations[prepared];
    if (proof == null) {
      throw const PluginExecutionException('保存检查已失效', code: 'auth_changed');
    }
    proof.executionCheck();
  }

  Future<PreparedVideoSave> reprepareVideoSave(
    PreparedVideoSave original, {
    PluginCancellation? cancellation,
  }) async {
    checkVideoSaveExecutionCurrent(original);
    final fresh = await prepareVideoSave(
      original.selection,
      expectedPrincipalHash: original.principalHash,
      cancellation: cancellation,
    );
    checkVideoSaveExecutionCurrent(original);
    fresh.checkCurrent();
    return fresh;
  }

  void _checkPreparedSave(PreparedVideoSave prepared) {
    final proof = _savePreparations[prepared];
    if (proof == null) {
      throw const PluginExecutionException('保存检查已失效', code: 'auth_changed');
    }
    proof.check();
  }

  VideoSaveTrackDescription videoSaveTrackDescription(
    PreparedVideoSave prepared,
    SourceMediaKind kind,
  ) {
    _checkPreparedSave(prepared);
    final media = _savePreparations[prepared]!.media;
    final selected = prepared.selection.choose(prepared.catalog);
    final track = switch (kind) {
      SourceMediaKind.video => media.video,
      SourceMediaKind.audio => media.audio,
      _ => null,
    };
    final format = kind == SourceMediaKind.video
        ? selected.video
        : selected.audio;
    if (track == null || format == null) {
      throw const PluginExecutionException('保存条目没有所选轨道', code: 'media');
    }
    _checkPreparedSave(prepared);
    return VideoSaveTrackDescription._(
      format,
      track.initializationRange,
      track.indexRange,
    );
  }

  Future<PlaybackSession> openVideoSaveInspection(
    PreparedVideoSave prepared,
  ) async {
    _checkPreparedSave(prepared);
    final proof = _savePreparations[prepared]!;
    final id = prepared.selection.ref.work.instanceId;
    final source = await _source.package(_source.store.find(id).pluginId);
    _checkPreparedSave(prepared);
    bool current() {
      try {
        _checkPreparedSave(prepared);
        return true;
      } on PluginExecutionException {
        return false;
      }
    }

    Future<void> authorize() async {
      _checkPreparedSave(prepared);
      await _source.package(source.manifest.id);
      _checkPreparedSave(prepared);
    }

    final session = await PlaybackSession.openDashInspection(
      http: _source.bridge.http,
      media: proof.media,
      authorize: authorize,
      isCurrent: current,
      checkUri: (uri) =>
          _source.bridge.checkUri(source.manifest, _source.store.find(id), uri),
    );
    try {
      _checkPreparedSave(prepared);
    } catch (_) {
      await session.close();
      rethrow;
    }
    _trackSession(id, session, current);
    return session;
  }

  Future<Map<SourceMediaKind, VideoSaveObject>> inspectVideoSaveObjects(
    PreparedVideoSave prepared,
  ) => _readVideoSaveInspection(
    prepared,
    (session, media, check) => VideoSaveObjectProbe.read(
      session: session,
      media: media,
      checkCurrent: check,
    ),
  );

  Future<bool> matchesVideoSaveObjects(
    PreparedVideoSave prepared, {
    required Map<SourceMediaKind, VideoSaveTrackEvidence> expected,
    required void Function() checkCurrent,
  }) => _readVideoSaveInspection(
    prepared,
    (session, media, check) => VideoSaveTrackStaging.matchesForPublication(
      session: session,
      media: media,
      expected: expected,
      checkCurrent: check,
    ),
    checkCurrent: checkCurrent,
  );

  Future<T> _readVideoSaveInspection<T>(
    PreparedVideoSave prepared,
    Future<T> Function(
      PlaybackSession session,
      SourceDashMedia media,
      void Function() check,
    )
    read, {
    void Function()? checkCurrent,
  }) async {
    void check() {
      checkCurrent?.call();
      _checkPreparedSave(prepared);
    }

    check();
    final media = _savePreparations[prepared]!.media;
    final session = await openVideoSaveInspection(prepared);
    late final T result;
    try {
      check();
      result = await read(session, media, check);
    } finally {
      await session.close();
    }
    check();
    return result;
  }

  Future<Map<SourceMediaKind, VideoSaveObject>> stageVideoSaveTracks(
    PreparedVideoSave prepared, {
    required VideoSaveWorkspace workspace,
    required VideoSaveStagingBudget budget,
    bool revalidateRetained = false,
  }) async {
    _checkPreparedSave(prepared);
    if (workspace.binding.principalHash != prepared.principalHash ||
        jsonEncode(workspace.binding.selection.toJson()) !=
            jsonEncode(prepared.selection.toJson())) {
      throw const PluginExecutionException(
        '视频暂存任务与当前保存检查不符',
        code: 'auth_changed',
      );
    }
    final media = _savePreparations[prepared]!.media;
    final session = await openVideoSaveInspection(prepared);
    late final Map<SourceMediaKind, VideoSaveObject> objects;
    try {
      final read = revalidateRetained
          ? VideoSaveTrackStaging.readRevalidated
          : VideoSaveTrackStaging.read;
      objects = await read(
        session: session,
        media: media,
        workspace: workspace,
        budget: budget,
        checkCurrent: () => _checkPreparedSave(prepared),
      );
    } finally {
      await session.close();
    }
    _checkPreparedSave(prepared);
    return objects;
  }

  Future<PreparedVideoSave> prepareVideoSave(
    VideoSaveSelection saved, {
    String? expectedPrincipalHash,
    PluginCancellation? cancellation,
  }) async {
    if (expectedPrincipalHash != null &&
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedPrincipalHash)) {
      throw const PluginExecutionException('保存账号记录无效', code: 'query');
    }
    final id = saved.ref.work.instanceId;
    final instance = _source.store.find(id);
    var snapshot = _source._contexts.capture(instance);
    String? identity, identityField;
    void validateBound(
      _SourceExecutionSnapshot bound, {
      bool advanceCredentials = false,
    }) {
      cancellation?.check();
      if (_source._cacheDisposal != null) {
        throw const PluginExecutionException('请求已取消', code: 'cancelled');
      }
      final current = advanceCredentials
          ? _source._contexts.canAdvanceCredentials(bound)
          : _source._contexts.isCurrent(bound);
      if (!current ||
          _source.accountNeedsLogin(id) ||
          identity != null &&
              _source._knownIdentity(id, identityField!) != identity) {
        throw const PluginExecutionException(
          '来源或账号已变化，请重新检查保存条件',
          code: 'auth_changed',
        );
      }
    }

    void check({bool advanceCredentials = false}) {
      validateBound(snapshot, advanceCredentials: advanceCredentials);
      if (advanceCredentials) snapshot = _source._contexts.capture(instance);
    }

    check();
    final pending = _source.package(instance.pluginId);
    final source = await (cancellation?.wait(pending) ?? pending);
    check();
    if (!{
          'media.savePreparation',
          'media.dash',
          'media.formatCatalog',
        }.every(source.manifest.requiredHostCapabilities.contains) ||
        !{
          'http',
          'auth',
          'download',
        }.every(source.manifest.permissions.contains) ||
        saved.video.profileId != null &&
            !source.manifest.requiredHostCapabilities.contains(
              'media.formatProfiles',
            )) {
      throw const PluginExecutionException('来源尚未提供受控保存检查', code: 'unsupported');
    }
    final description = await _source.descriptionFor(
      id,
      cancellation: cancellation,
    );
    check(advanceCredentials: true);
    if (!SourceMediaPolicy(
      description,
    ).allows('video', SourceMediaUse.download)) {
      throw const PluginExecutionException('来源尚未提供受控保存检查', code: 'unsupported');
    }
    final operation = description.playback.prepareSaveOperation;
    final identityOperation = description.auth.data['identityOperation'];
    final field = description.auth.data['identityCredential'];
    if (operation == null ||
        !description.capabilities.supports(operation) ||
        !description.playback.containers.contains('application/dash+xml') ||
        identityOperation is! String ||
        identityOperation == operation ||
        !description.capabilities.supports(identityOperation) ||
        field is! String ||
        !SourceHostBridge.credentialFields.contains(field)) {
      throw const PluginExecutionException(
        '来源尚未提供保存所需的身份核验',
        code: 'unsupported',
      );
    }
    final account = await _source.call(
      id,
      identityOperation,
      {},
      cancellation: cancellation,
    );
    check(advanceCredentials: true);
    final verified = account['id'];
    if (verified is! String ||
        verified.isEmpty ||
        _source._knownIdentity(id, field) != verified) {
      throw const PluginExecutionException('未能核验保存账号', code: 'auth');
    }
    identity = verified;
    identityField = field;
    final principal = await _source.knownInteractionAccount(id, field);
    check();
    if (principal == null ||
        expectedPrincipalHash != null && expectedPrincipalHash != principal) {
      throw const PluginExecutionException('保存账号已变化', code: 'auth_changed');
    }
    final raw = await _source.call(id, operation, {
      'workId': saved.ref.work.id,
      'assetId': saved.ref.id,
      'purpose': 'saveInspection',
      'variantId': saved.variantId,
      'selection': {
        'videoFormatId': saved.video.id,
        'audioFormatId': saved.audio?.id,
      },
      if (saved.video.profileId case final profile?) 'profileId': profile,
    }, cancellation: cancellation);
    check(advanceCredentials: true);
    late final SourceMediaCatalog catalog;
    late final SourceDashMedia media;
    try {
      catalog = SourceMediaCatalog.fromJson(
        jsonMap(raw['catalog']),
        ref: saved.ref,
        requestedProfileId: saved.video.profileId,
      );
      final selected = saved.choose(catalog);
      media = SourceDashMedia.fromJson(jsonMap(raw['media']));
      _checkSelectedTracks(selected, media);
      if (media.variantId != saved.variantId ||
          media.duration != saved.duration) {
        throw const PluginExecutionException('保存条目或时长已变化', code: 'media');
      }
    } on FormatException {
      throw const PluginExecutionException('来源返回的保存信息无效或已变化', code: 'protocol');
    } on TypeError {
      throw const PluginExecutionException('来源返回的保存信息无效', code: 'protocol');
    }
    if ((catalog.saving?.assetDuration != null ||
            catalog.saving?.playbackDuration != null) &&
        !source.manifest.requiredHostCapabilities.contains(
          'media.saveDurationObservations',
        )) {
      throw const PluginExecutionException(
        '来源未声明保存时长观察契约',
        code: 'unsupported',
      );
    }
    if (!catalog.savingInspectionAvailable) {
      throw const PluginExecutionException('当前条目未能确认保存条件', code: 'unsupported');
    }
    for (final track in [media.video, if (media.audio != null) media.audio!]) {
      for (final resource in [track.resource, ...track.backupResources]) {
        _source.bridge.checkUri(
          source.manifest,
          _source.store.find(id),
          Uri.parse(resource.locator),
        );
      }
    }
    check();
    final prepared = PreparedVideoSave._(
      saved,
      catalog,
      principal,
      _checkPreparedSave,
    );
    final executionSnapshot = snapshot;
    _savePreparations[prepared] = (
      media: media,
      check: check,
      executionCheck: () =>
          validateBound(executionSnapshot, advanceCredentials: true),
    );
    return prepared;
  }

  void checkMediaCatalogCurrent(SourceMediaCatalog catalog) {
    if (_source._cacheDisposal != null) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    final proof = _catalogContexts[catalog];
    proof?.cancellation?.check();
    if (proof == null ||
        !_source._contexts.canAdvanceCredentials(proof.snapshot) ||
        _source.accountNeedsLogin(proof.snapshot.instanceId)) {
      throw const PluginExecutionException(
        '音画信息已失效，请重新加载',
        code: 'auth_changed',
      );
    }
  }

  Future<SourceMediaCatalog> mediaCatalog(
    AssetRef ref, {
    String? profileId,
    SourceWork? loadedDetail,
    PluginCancellation? cancellation,
  }) async {
    if (profileId != null &&
        (profileId.length > 128 ||
            !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]*$').hasMatch(profileId))) {
      throw const PluginExecutionException('画质选项无效', code: 'query');
    }
    final id = ref.work.instanceId;
    final instance = _source.store.find(id);
    var snapshot = _source._contexts.capture(instance);
    void check({bool advanceCredentials = false}) {
      cancellation?.check();
      if (_source._cacheDisposal != null) {
        throw const PluginExecutionException('请求已取消', code: 'cancelled');
      }
      final valid = advanceCredentials
          ? _source._contexts.canAdvanceCredentials(snapshot)
          : _source._contexts.isCurrent(snapshot);
      if (!valid || _source.accountNeedsLogin(id)) {
        throw const PluginExecutionException(
          '来源或账号已变化，请重新加载音画信息',
          code: 'auth_changed',
        );
      }
      if (advanceCredentials) snapshot = _source._contexts.capture(instance);
    }

    check();
    final packageEpoch = _source.packages.activationEpoch(instance.pluginId);
    final source =
        await (cancellation?.wait(_source.package(instance.pluginId)) ??
            _source.package(instance.pluginId));
    check();
    if (!source.manifest.requiredHostCapabilities.contains(
      'media.formatCatalog',
    )) {
      throw const PluginExecutionException('此来源暂不提供音画规格', code: 'unsupported');
    }
    if (profileId != null &&
        !source.manifest.requiredHostCapabilities.contains(
          'media.formatProfiles',
        )) {
      throw const PluginExecutionException(
        '此来源暂不支持切换画质档位',
        code: 'unsupported',
      );
    }
    final descriptionTrace = VideoPlaybackTrace('catalog_description');
    final cached = profileId == null
        ? _descriptionFromDetail(loadedDetail, ref, source, consume: true)
        : null;
    final description =
        cached ?? await _source.descriptionFor(id, cancellation: cancellation);
    descriptionTrace.mark('ready', kind: cached == null ? 'live' : 'reused');
    check(advanceCredentials: true);
    final operation = description.playback.formatsOperation;
    if (operation == null || !description.capabilities.supports(operation)) {
      throw const PluginExecutionException('此来源暂未提供音画选项', code: 'unsupported');
    }
    final preparePlayback =
        profileId == null &&
        !VideoPlaybackTrace.skipPreparedPlayback &&
        source.manifest.requiredHostCapabilities.contains(
          'media.preparedDashPlayback',
        );
    final requestCredentials = snapshot.credentials;
    if (preparePlayback && cached != null && loadedDetail != null) {
      final route = _routeCatalogs[loadedDetail];
      _routeCatalogs[loadedDetail] = null;
      if (route != null &&
          route.raw['assetId'] == ref.id &&
          _preparedDashNow < route.requestedAt + _PreparedDashOffer.lifetime) {
        try {
          final catalog = _makeCatalog(
            route.raw,
            ref,
            snapshot: snapshot,
            requestCredentials: requestCredentials,
            preparePlayback: true,
            requestedAt: route.requestedAt,
            cancellation: cancellation,
          );
          VideoPlaybackTrace('catalog').mark('route_reused');
          return catalog;
        } on PluginExecutionException catch (error) {
          if (error.code != 'protocol') rethrow;
        }
      }
    }
    final requestedAt = _preparedDashNow;
    final trace = VideoPlaybackTrace('catalog');
    final params = <String, dynamic>{
      'id': ref.id,
      'assetId': ref.id,
      'workId': ref.work.id,
      if (profileId != null) 'profileId': profileId,
      if (preparePlayback) 'preparePlayback': true,
      if (preparePlayback) 'preparePlaybackByProfile': true,
      if (preparePlayback)
        'preparePlaybackProfileLimit': _PreparedDashOffer.maxProfiles,
    };
    if (profileId == null &&
        source.manifest.requiredHostCapabilities.contains(
          'media.playbackDetailReuse',
        )) {
      _source._execution.bindPlaybackCatalog(
        params,
        operation,
        id,
        (activePackage) =>
            loadedDetail == null || VideoPlaybackTrace.skipLoadedPlaybackDetail
            ? null
            : _playbackDetail(loadedDetail, ref, activePackage),
        // Both catalog delegates may use the package checked above while
        // this exact, verified startup request still has the same context.
        // Each delegate still resolves and validates its own specification.
        checkedPackage: cached != null && preparePlayback
            ? (
                source: source,
                snapshot: snapshot,
                activationEpoch: packageEpoch,
              )
            : null,
        trace: trace,
      );
    }
    final raw = await _source.call(
      id,
      operation,
      params,
      cancellation: cancellation,
    );
    check(advanceCredentials: true);
    if (VideoPlaybackTrace.enabled) {
      final timing = jsonMap(raw['_catalogTiming']);
      void mark(String name, Object? value, {String? kind}) {
        if (value is int && value >= 0 && value <= 120000) {
          trace.mark(name, count: value, kind: kind);
        }
      }

      mark(
        'part_verification',
        timing['partVerificationMs'],
        kind: timing['detailReused'] == true ? 'reused' : 'fresh',
      );
      if (timing['directVideoCdnPreferred'] is bool) {
        mark(
          'direct_video_cdn_preferred',
          timing['directVideoCdnPreferred'] == true ? 1 : 0,
        );
      }
      mark('playurl', timing['playurlMs']);
      mark('wbi', timing['wbiMs']);
      if (timing['wbiMs'] is int) {
        final nav = jsonMap(timing['wbiNav']);
        mark(
          'wbi_nav',
          nav['requested'] == true ? 1 : 0,
          kind: timing['identityReused'] == true
              ? 'identity'
              : timing['wbiKeyCacheHit'] == true
              ? 'hit'
              : 'fresh',
        );
        if (nav['requested'] == true) {
          mark('nav_slot', nav['slotMs']);
          mark('nav_http', nav['httpMs']);
          mark('nav_tls_retry', nav['tlsRetries']);
        }
      }
      final playurl = jsonMap(timing['playurlHttp']);
      mark('playurl_slot', playurl['slotMs']);
      mark('playurl_http', playurl['httpMs']);
      mark('playurl_tls_retry', playurl['tlsRetries']);
    }
    trace.mark('ready');
    return _makeCatalog(
      raw,
      ref,
      snapshot: snapshot,
      requestCredentials: requestCredentials,
      preparePlayback: preparePlayback,
      requestedAt: requestedAt,
      profileId: profileId,
      cancellation: cancellation,
    );
  }

  SourceMediaCatalog _makeCatalog(
    Map<String, dynamic> raw,
    AssetRef ref, {
    required _SourceExecutionSnapshot snapshot,
    required int requestCredentials,
    required bool preparePlayback,
    required Duration requestedAt,
    String? profileId,
    PluginCancellation? cancellation,
  }) {
    try {
      final catalog = SourceMediaCatalog.fromJson(
        raw,
        ref: ref,
        requestedProfileId: profileId,
      );
      _catalogContexts[catalog] = (
        snapshot: snapshot,
        cancellation: cancellation,
      );
      final prepared = raw['preparedPlayback'];
      final offeredProfiles = raw['preparedPlaybackByProfile'];
      final byProfile =
          preparePlayback &&
              offeredProfiles is Map<String, dynamic> &&
              offeredProfiles.isNotEmpty &&
              offeredProfiles.length <= _PreparedDashOffer.maxProfiles
          ? Map<String, dynamic>.of(offeredProfiles)
          : null;
      final expires = requestedAt + _PreparedDashOffer.lifetime;
      final now = _preparedDashNow;
      if (preparePlayback &&
          snapshot.credentials == requestCredentials &&
          now < expires &&
          (prepared is Map<String, dynamic> || byProfile != null)) {
        final offer = _PreparedDashOffer(
          prepared is Map<String, dynamic> ? prepared : null,
          byProfile,
          expires,
          now,
        );
        _preparedDash[catalog] = offer;
        unawaited(cancellation?.whenCancelled.then((_) => offer.discard()));
      }
      return catalog;
    } on FormatException {
      throw const PluginExecutionException('来源返回的音画信息无效', code: 'protocol');
    } on TypeError {
      throw const PluginExecutionException('来源返回的音画信息无效', code: 'protocol');
    }
  }

  Future<void> closePlayback([String? instanceId]) async {
    resources.clear();
    final ids = instanceId == null ? _playbacks.keys.toList() : [instanceId];
    for (final id in ids) {
      for (final session in (_playbacks.remove(id) ?? <PlaybackSession>{})) {
        await session.close();
      }
    }
  }

  /// Resolve through the plugin, then give the native player a local handle.
  /// Upstream addresses and credentials remain inside the host transport.
  Future<PlaybackSession> openPlayback(
    AssetRef ref, {
    String? variantId,
    SourceMediaSelection? selection,
    bool automatic = false,
    bool dashRedirectsExhausted = false,
    PluginCancellation? cancellation,
  }) async {
    if (selection != null) {
      checkMediaCatalogCurrent(selection.catalog);
      // Take the choice from the immutable offers again before any await.
      selection = SourceMediaSelection.choose(
        selection.catalog,
        videoId: selection.video.id,
        audioId: selection.audio?.id,
      );
      final identity = {
        ...selection.toJson(),
        if (selection.video.profileId != null)
          'profileId': selection.video.profileId,
      };
      variantId = 'dash-${sha256.convert(utf8.encode(jsonEncode(identity)))}';
    }
    final trace = VideoPlaybackTrace('open');
    final id = ref.work.instanceId;
    final instance = _source.store.find(id);
    var snapshot = _source._contexts.capture(instance);
    bool current() {
      if (cancellation?.isCancelled == true) return false;
      if (selection != null) {
        try {
          checkMediaCatalogCurrent(selection.catalog);
        } on PluginExecutionException {
          return false;
        }
      }
      return _source._contexts.isCurrent(snapshot) &&
          !_source.accountNeedsLogin(id);
    }

    void checkCurrent({bool acceptCredentials = false}) {
      cancellation?.check();
      if (selection != null) checkMediaCatalogCurrent(selection.catalog);
      final valid = acceptCredentials
          ? _source._contexts.canAdvanceCredentials(snapshot)
          : _source._contexts.isCurrent(snapshot);
      if (!valid || _source.accountNeedsLogin(id)) {
        throw const PluginExecutionException(
          '来源或账号已变化，请重新打开视频',
          code: 'auth_changed',
        );
      }
    }

    void acceptResolvedCredentials() {
      checkCurrent(acceptCredentials: true);
      snapshot = _source._contexts.capture(instance);
    }

    checkCurrent();
    final packageTrace = VideoPlaybackTrace('transport_package');
    final loading = _source.package(instance.pluginId);
    final source = await (cancellation?.wait(loading) ?? loading);
    checkCurrent();
    packageTrace.mark('ready');
    final authorizationTrace = VideoPlaybackTrace('transport_description');
    final selectedVariant = variantId ?? ref.variantId;
    // An accepted progressive variant can share the already verified package,
    // just like prepared DASH. Still read live authorization, then look up the
    // receipt again because it could expire or be revoked during that read.
    final acceptedProgressive =
        selection == null &&
        resources.lookup(ref, selectedVariant, source) != null;
    final preparedSelection =
        selection != null &&
        selection.catalog.requestedProfileId == null &&
        source.manifest.requiredHostCapabilities.contains(
          'media.preparedDashPlayback',
        );
    final description = await (preparedSelection || acceptedProgressive
        ? _source._describeForTransport(
            id,
            package: source,
            snapshot: snapshot,
            trace: authorizationTrace,
            cancellation: cancellation,
          )
        : _source.descriptionFor(id, cancellation: cancellation));
    authorizationTrace.mark('ready');
    acceptResolvedCredentials();
    trace.mark('authorized');
    if (selection?.video.profileId != null &&
        !source.manifest.requiredHostCapabilities.contains(
          'media.formatProfiles',
        )) {
      throw const PluginExecutionException(
        '此来源暂不支持画质档位播放',
        code: 'unsupported',
      );
    }
    if (!description.playback.supported ||
        !SourceMediaPolicy(
          description,
        ).allows('video', SourceMediaUse.preview) ||
        !description.capabilities.supports(description.playback.operation)) {
      throw const PluginExecutionException(
        '此插件尚未声明视频播放能力',
        code: 'unsupported',
      );
    }
    final cached =
        selection == null && description.playback.operation == 'resolveMedia'
        ? resources.lookup(ref, selectedVariant, source)
        : null;
    trace.mark(cached == null ? 'resource_miss' : 'resource_hit');
    void checkHttpUri(Uri uri) =>
        _source.bridge.checkUri(source.manifest, _source.store.find(id), uri);

    final hasDashAccess =
        source.manifest.requiredHostCapabilities.contains('media.dash') &&
        source.manifest.permissions.contains('http') &&
        description.playback.containers.contains('application/dash+xml');
    // Only a default choice may negotiate a different container. A picker,
    // continuation or save request still authorizes exactly the selected tracks.
    // Playback MP4 fallback is decoupled from saving/download compliance flags.
    final allowMp4 =
        automatic &&
        hasDashAccess &&
        selection != null &&
        selection.catalog.requestedProfileId == null &&
        selection.catalog.duration != null &&
        selection.catalog.sourcePreview != true &&
        selection.catalog.sourceEncrypted != true &&
        selection.video.width != null &&
        selection.video.height != null &&
        description.playback.containers.contains('video/mp4') &&
        description.playback.data['automaticMp4Fallback'] == true;
    final maxHeight = allowMp4
        ? min(selection.video.width!, selection.video.height!)
        : null;
    final canRecoverRedirects =
        maxHeight != null &&
        description.playback.data['dashRedirectRecovery'] == true;
    // If every locator redirects outside the grant, refresh the same tracks
    // once. Only an opted-in automatic selection may switch to MP4 instead.
    final recoverAsMp4 = dashRedirectsExhausted && canRecoverRedirects;
    if (dashRedirectsExhausted && (selection == null || !hasDashAccess)) {
      throw const PluginExecutionException(
        '此插件尚未声明视频播放能力',
        code: 'unsupported',
      );
    }
    final prepared =
        selection == null || !hasDashAccess || dashRedirectsExhausted
        ? null
        : _takePreparedDash(selection, selectedVariant!, checkHttpUri);
    if (selection != null &&
        source.manifest.requiredHostCapabilities.contains(
          'media.preparedDashPlayback',
        )) {
      trace.mark(prepared == null ? 'prepared_dash_miss' : 'prepared_dash_hit');
    }
    void rejectCached() {
      if (cached != null) resources.reject(cached);
    }

    final raw = prepared != null
        ? null
        : (cached == null ? null : jsonMap(jsonDecode(cached.resource))) ??
              await _source.call(id, description.playback.operation, {
                'id': ref.id,
                'assetId': ref.id,
                'workId': ref.work.id,
                if (selection == null) 'quality': ref.quality,
                'purpose': 'playback',
                if (selection != null) 'selection': selection.toJson(),
                if (maxHeight != null) 'automaticMp4MaxHeight': maxHeight,
                if (recoverAsMp4) 'dashRedirectsExhausted': true,
                if (selection?.video.profileId case final profile?)
                  'profileId': profile,
                if (variantId ?? ref.variantId case final selected?)
                  'variantId': selected,
              }, cancellation: cancellation);
    acceptResolvedCredentials();
    trace.mark('resolved');
    Future<void> authorize() async {
      checkCurrent();
      if (VideoPlaybackTrace.enabled) {
        final authorizationRead = VideoPlaybackTrace('request_package');
        await authorizationRead.packageRead(
          () => _source.package(instance.pluginId),
        );
        authorizationRead.mark('ready');
      } else {
        await _source.package(instance.pluginId);
      }
      checkCurrent();
    }

    late final PlaybackSession session;
    if (dashRedirectsExhausted &&
        raw?['kind'] != (recoverAsMp4 ? 'http' : 'dash')) {
      throw const PluginExecutionException('来源未返回所选分轨媒体', code: 'protocol');
    }
    if (prepared != null || raw?['kind'] == 'dash') {
      if (!hasDashAccess) {
        throw const PluginExecutionException(
          '此插件尚未声明分轨播放能力',
          code: 'unsupported',
        );
      }
      late final SourceDashMedia media;
      try {
        media = prepared ?? SourceDashMedia.fromJson(raw!);
      } on FormatException {
        throw const PluginExecutionException('分轨媒体描述无效', code: 'protocol');
      } on TypeError {
        throw const PluginExecutionException('分轨媒体描述无效', code: 'protocol');
      }
      if (selectedVariant != null && selectedVariant != media.variantId) {
        throw const PluginExecutionException('所选媒体版本已变化，请重新选择', code: 'media');
      }
      if (selection != null) _checkSelectedTracks(selection, media);
      trace.mark(
        'dash_tracks',
        count: media.video.height,
        videoCodec: media.video.codecs,
        audioCodec: media.audio?.codecs,
      );
      session = await PlaybackSession.openDash(
        http: _source.bridge.http,
        media: media,
        authorize: authorize,
        isCurrent: current,
        checkUri: checkHttpUri,
        onFailure: rejectCached,
        recoverRedirects: selection == null || dashRedirectsExhausted
            ? null
            : ({required bool audio}) {
                // A blocked audio CDN says nothing about the video resolution.
                // Refresh the same DASH selection without negotiating lower MP4.
                // The original account, grant and catalog must still be current.
                checkCurrent();
                return openPlayback(
                  ref,
                  selection: selection,
                  automatic: !audio && canRecoverRedirects,
                  dashRedirectsExhausted: true,
                  cancellation: cancellation,
                );
              },
      );
    } else {
      int? fallbackHeight;
      if (selection != null) {
        final height = raw?['fallbackHeight'];
        final rawDuration = raw?['durationMs'];
        final catalogDuration = selection.catalog.duration!.inMilliseconds;
        final durationDrift = rawDuration is int
            ? (rawDuration - catalogDuration).abs()
            : -1;
        final maxDrift = max(3000, (catalogDuration * 0.02).round());
        if (maxHeight == null ||
            raw?['kind'] != 'http' ||
            raw?['mimeType'] != 'video/mp4' ||
            raw?['fallbackFor'] != selectedVariant ||
            raw?['workId'] != ref.work.id ||
            raw?['assetId'] != ref.id ||
            durationDrift < 0 ||
            durationDrift > maxDrift ||
            height is! int ||
            height <= 0 ||
            height > maxHeight) {
          throw const PluginExecutionException('来源未返回所选分轨媒体', code: 'protocol');
        }
        fallbackHeight = height;
        trace.mark('automatic_mp4', count: height);
      }
      final resource = _validatedMediaResource(raw!, quality: ref.quality);
      if (!description.playback.containers.contains(resource.mimeType)) {
        throw const PluginExecutionException(
          '此资源不属于插件声明的播放格式',
          code: 'unsupported',
        );
      }
      final permission = _sourceMediaPermissions[resource.kind]!;
      if (!source.manifest.permissions.contains(permission)) {
        throw const PluginExecutionException(
          '此来源尚未提供受控视频传输',
          code: 'unsupported',
        );
      }
      final transport = resource.kind == 'http'
          ? null
          : await _source.platform
                .openPlaybackTransport(
                  instance,
                  resource,
                  isCurrent: current,
                  cancellation: cancellation,
                )
                .catchError((Object error) {
                  rejectCached();
                  throw error;
                });
      session =
          await PlaybackSession.open(
            http: transport?.http ?? _source.bridge.http,
            resourceUri: transport == null
                ? Uri.parse(resource.locator)
                : PlatformPlaybackTransport.resourceUri,
            mimeType: resource.mimeType,
            automaticMp4Height: fallbackHeight,
            headers: transport == null ? resource.headers : const {},
            isCurrent: current,
            authorize: authorize,
            checkUri: (uri) =>
                transport == null ? checkHttpUri(uri) : transport.checkUri(uri),
            onClose: transport?.close,
            onFailure: rejectCached,
          ).catchError((Object error) async {
            rejectCached();
            await transport?.close();
            throw error;
          });
    }
    try {
      checkCurrent();
    } catch (_) {
      await session.close();
      rethrow;
    }
    _trackSession(id, session, current);
    trace.mark('session_ready', request: session.diagnosticId);
    return session;
  }

  bool hasPreparedPlaybackProfile(
    SourceMediaCatalog catalog,
    String? profileId,
  ) {
    checkMediaCatalogCurrent(catalog);
    return catalog.sourcePreview != true &&
        catalog.sourceEncrypted != true &&
        _preparedDash[catalog]?.hasProfile(_preparedDashNow, profileId) == true;
  }

  SourceDashMedia? _takePreparedDash(
    SourceMediaSelection selection,
    String variant,
    void Function(Uri) checkUri,
  ) {
    final catalog = selection.catalog;
    // Claim each profile before any await. A different profile may still be
    // used by this catalog until the same execution and expiry checks fail.
    final raw = _preparedDash[catalog]?.take(
      _preparedDashNow,
      selection.video.profileId,
    );
    final validUntil = raw?['validUntilMs'];
    if (raw == null ||
        !_source._contexts.isCurrent(_catalogContexts[catalog]!.snapshot) ||
        catalog.sourcePreview == true ||
        catalog.sourceEncrypted == true ||
        validUntil is! int ||
        validUntil <= DateTime.now().millisecondsSinceEpoch) {
      return null;
    }
    try {
      final media = SourceDashMedia.fromJson({
        'kind': 'dash',
        'variantId': variant,
        'durationMs': catalog.duration?.inMilliseconds,
        'video': raw['video'],
        if (raw['audio'] != null)
          'audio': raw['audio']
        else if (catalog.hasAudio == false || raw['hasAudio'] == false)
          'hasAudio': false,
      });
      _checkSelectedTracks(selection, media);
      for (final track in [
        media.video,
        if (media.audio != null) media.audio!,
      ]) {
        for (final resource in [track.resource, ...track.backupResources]) {
          checkUri(Uri.parse(resource.locator));
        }
      }
      return media;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    } on PluginExecutionException {
      return null;
    }
  }

  void _trackSession(
    String id,
    PlaybackSession session,
    bool Function() current,
  ) {
    _playbacks.putIfAbsent(id, () => {}).add(session);
    late Timer watcher;
    watcher = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (session.isClosed || !current()) {
        watcher.cancel();
        unawaited(session.close());
        _playbacks[id]?.remove(session);
      }
    });
    unawaited(
      session.closed.then((_) {
        watcher.cancel();
        _playbacks[id]?.remove(session);
      }),
    );
  }

  void _checkSelectedTracks(
    SourceMediaSelection selection,
    SourceDashMedia media,
  ) {
    (int, int) ratio(String value) {
      final fraction = value.split('/');
      if (fraction.length == 2) {
        return (int.parse(fraction.first), int.parse(fraction.last));
      }
      final decimal = value.split('.');
      return (
        int.parse(decimal.join()),
        decimal.length == 1
            ? 1
            : int.parse('1'.padRight(decimal.last.length + 1, '0')),
      );
    }

    bool rateMatches(String? expected, String? actual) {
      if (expected == null || actual == null) return true;
      final left = ratio(expected), right = ratio(actual);
      if (left.$2 == 0 || right.$2 == 0) return true;
      return ((left.$1 / left.$2) - (right.$1 / right.$2)).abs() <= 0.5;
    }

    // CDN playurl responses may report minor bandwidth or frame-rate jitter
    // between catalog and resolve for the same track. Keep identity, codec,
    // dimensions, profile and HDR strictly checked.
    bool matches(SourceMediaFormat expected, SourceDashTrack actual) =>
        expected.id == actual.id &&
        (expected.profileId == null ||
            expected.profileId == actual.profileId) &&
        (expected.mimeType == null ||
            expected.mimeType == actual.resource.mimeType) &&
        (expected.codecs == null || expected.codecs == actual.codecs) &&
        (expected.width == null || expected.width == actual.width) &&
        (expected.height == null || expected.height == actual.height) &&
        (expected.hdrType == null || expected.hdrType == actual.hdrType) &&
        rateMatches(expected.frameRate, actual.frameRate);

    if (!matches(selection.video, media.video) ||
        (selection.audio == null) != (media.audio == null) ||
        selection.audio != null && !matches(selection.audio!, media.audio!)) {
      throw const PluginExecutionException('所选音画规格已变化，请重新选择', code: 'media');
    }
  }
}
