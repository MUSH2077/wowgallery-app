part of 'source_registry.dart';

/// Existing source operations used while loading and validating declarations.
abstract interface class _SourceDescriptionAccess {
  SourceStore get store;
  SourceCapabilityPolicyStore get capabilityPolicies;
  PluginPackages get packages;
  SourceHostBridge get bridge;
  PluginRuntime get runtime;
  _SourceExecutionContexts get _contexts;
  Duration Function()? get mediaResourceClock;
  String Function()? get uiLocale;
  Map<String, PluginLocalization> get messageCatalogs;
  int accountVersion(String id);
  Future<SourcePackage> package(String id);
  SourceDescription? cachedDescription(String id);
  void _checkInstanceSnapshot(SourceInstance instance);
  String _specificationContext(String id, SourcePackage source);
  Future<Map<String, dynamic>> _call(
    SourceInstance instance,
    SourcePackage source,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
    bool validateOnly = false,
  });
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  });
  Future<void> invalidateAccount(String id, {int? expectedAccount});
}

/// Owns declaration cache policy and capability contraction coordination.
class _SourceDescriptionCoordinator {
  _SourceDescriptionCoordinator(this._source);
  final _SourceDescriptionAccess _source;
  final _descriptions = <String, SourceDescription>{};
  final _rawDescriptions = <String, SourceDescription>{};
  final _descriptionContexts = <String, String>{};
  final _playbackDescriptions =
      <
        String,
        ({
          SourceDescription value,
          _SourceExecutionSnapshot snapshot,
          Duration expires,
        })
      >{};
  final _playbackClock = Stopwatch()..start();
  Duration get _now =>
      _source.mediaResourceClock?.call() ?? _playbackClock.elapsed;
  final changes = StreamController<void>.broadcast();
  void _changed() {
    if (!changes.isClosed) changes.add(null);
  }

  void dispose() => unawaited(changes.close());
  final _validatedSpecifications =
      <String, ({String context, Map<String, dynamic> value})>{};

  final _validating = SourceReadCoalescer();
  void clearValidated() {
    _validating.clear();
    _validatedSpecifications.clear();
  }

  void invalidate(String id) {
    _descriptions.remove(id);
    _rawDescriptions.remove(id);
    _descriptionContexts.remove(id);
    _playbackDescriptions.remove(id);
    _validating.clearInstance(id);
    _validatedSpecifications.remove(id);
    _changed();
  }

  SourceDescription _parseDeclaration(
    PluginManifest manifest,
    Map<String, dynamic> value, {
    PluginLocalization? localization,
  }) {
    final description = SourceDescription.fromJson(
      value,
      localization: localization,
      uiLocale: _source.uiLocale,
    );
    SourceInstanceDirectory.validateDescription(
      manifest.role,
      description,
      manifest: manifest,
    );
    _registerImageOptions(description, value);
    return description;
  }

  SourceDescription _parseDeclarationForInstance(
    String instanceId,
    PluginManifest manifest,
    Map<String, dynamic> value, {
    PluginLocalization? localization,
    bool applyPolicy = true,
  }) {
    final raw = _parseDeclaration(manifest, value, localization: localization);
    _rawDescriptions[instanceId] = raw;
    if (!applyPolicy) return raw;
    final policy = _source.capabilityPolicies.policyFor(instanceId);
    if (policy.isDefault) return raw;
    final projectedJson = SourceCapabilityProjector.projectRawJson(
      value,
      raw,
      policy,
    );
    return _parseDeclaration(
      manifest,
      projectedJson,
      localization: localization,
    );
  }

  Future<Map<String, dynamic>> validatedSpecification(
    SourceInstance instance,
    SourcePackage source,
    PluginCancellation? cancellation,
  ) async {
    _source._checkInstanceSnapshot(instance);
    final context = _source._specificationContext(instance.id, source);
    final saved = _validatedSpecifications[instance.id];
    if (saved?.context == context) {
      cancellation?.check();
      return jsonMap(jsonDecode(jsonEncode(saved!.value)));
    }
    // Share only the running validation, never a completed declaration
    // unless the plugin expressly permits it. Each caller gets its own map.
    final result = await _validating.run(
      instance.id,
      context,
      (token) => _source._call(
        instance,
        source,
        'describe',
        {},
        validateOnly: true,
        cancellation: token,
      ),
      cancellation: cancellation,
    );
    final description = _parseDeclaration(source.manifest, result);
    if (description.performance.cacheValidatedDescription &&
        context == _source._specificationContext(instance.id, source)) {
      _validatedSpecifications[instance.id] = (
        context: context,
        value: jsonMap(jsonDecode(jsonEncode(result))),
      );
    }
    return result;
  }

  // An unrelated installation must not clear the current source's tracks,
  // search fields or user actions. Epoch also distinguishes disable/re-enable
  // and rollback to the same version.
  String _descriptionContext(String id, {int? account}) {
    final metadata = _source.store.metadata(id);
    if (metadata == null) throw StateError('No element');
    final policy = _source.capabilityPolicies.policyFor(id);
    return jsonEncode([
      metadata.pluginId,
      _source.packages.activationEpoch(metadata.pluginId),
      metadata.enabled,
      account ?? _source.accountVersion(id),
      metadata.configurationJson,
      if (!policy.isDefault) policy.toJson(),
      _source.capabilityPolicies.revision(id),
    ]);
  }

  SourceDescription? cachedDescription(String id) {
    if (!_descriptions.containsKey(id) || _source.store.metadata(id) == null) {
      return null;
    }
    return _descriptionContexts[id] == _descriptionContext(id)
        ? _descriptions[id]
        : null;
  }

  SourceDescription? cachedRawDescription(String id) {
    if (!_rawDescriptions.containsKey(id) ||
        _source.store.metadata(id) == null) {
      return null;
    }
    return _rawDescriptions[id];
  }

  SourceDescription? playbackDescription(String id, {required bool consume}) {
    final proof = consume
        ? _playbackDescriptions.remove(id)
        : _playbackDescriptions[id];
    if (proof == null ||
        _now >= proof.expires ||
        !_source._contexts.isCurrent(proof.snapshot) ||
        !identical(cachedDescription(id), proof.value)) {
      return null;
    }
    return proof.value;
  }

  Future<SourceDescription> specification(
    String instanceId, {
    PluginCancellation? cancellation,
    bool applyCapabilityPolicy = true,
  }) async {
    final instance = _source.store.find(instanceId);
    // Settings must remain accessible when an account expires or a plugin is disabled.
    final active =
        instance.enabled && _source.packages.isEnabled(instance.pluginId);
    final loading = active
        ? _source.package(instance.pluginId)
        : _source.packages.active(instance.pluginId);
    final source = await (cancellation?.wait(loading) ?? loading);
    if (source == null) {
      throw const PluginExecutionException('插件未安装', code: 'disabled');
    }
    SourceInstanceDirectory.requireBinding(source.manifest, instance);
    if (active) {
      return _parseDeclarationForInstance(
        instanceId,
        source.manifest,
        await validatedSpecification(instance, source, cancellation),
        localization: source.manifest.localization,
        applyPolicy: applyCapabilityPolicy,
      );
    }
    final cancel = CancelToken();
    return _parseDeclarationForInstance(
      instanceId,
      source.manifest,
      jsonMap(
        await _source.runtime.execute(
          runtime: source.runtime,
          source: source.source,
          request: {
            'instanceId': instance.id,
            'uiLocale': _source.uiLocale?.call() ?? 'en',
            'operation': 'describe',
            'config': instance.config,
            'parameters': {},
            'validateOnly': true,
          },
          host: (op, args) =>
              _source.bridge.call(source.manifest, instance, op, args, cancel),
          cancellation: cancellation,
          onCancel: () => cancel.cancel(),
        ),
      ),
      localization: source.manifest.localization,
      applyPolicy: applyCapabilityPolicy,
    );
  }

  String _localContext(SourceInstance instance) => jsonEncode([
    instance.id,
    instance.config,
    instance.enabled,
    _source.packages.activationContext(instance.pluginId),
    _source.packages.activationEpoch(instance.pluginId),
    _source.accountVersion(instance.id),
    _source.store.secrets.revision(instance.id),
    _source.capabilityPolicies.revision(instance.id),
    _source.uiLocale?.call(),
  ]);

  Future<SourceDescription> localSpecification(
    String id, {
    PluginCancellation? cancellation,
    bool applyCapabilityPolicy = true,
  }) async {
    final instance = _source.store.find(id);
    final context = _localContext(instance);
    final source = await _source.packages.inspect(instance.pluginId);
    if (source == null) {
      throw const PluginExecutionException('插件未安装', code: 'disabled');
    }
    SourceInstanceDirectory.requireBinding(source.manifest, instance);
    _source._checkInstanceSnapshot(instance);
    if (context != _localContext(instance)) {
      throw const PluginExecutionException(
        'Source changed during local declaration',
        code: 'auth_changed',
      );
    }
    final cached = _validatedSpecifications[id];
    final reuse =
        cached != null &&
        instance.enabled &&
        _source.packages.isEnabled(instance.pluginId) &&
        cached.context == _source._specificationContext(id, source);
    final cancel = CancelToken();
    cancellation?.check();
    final value = reuse
        ? jsonMap(jsonDecode(jsonEncode(cached.value)))
        : jsonMap(
            await _source.runtime.execute(
              runtime: source.runtime,
              source: source.source,
              request: {
                'instanceId': id,
                'uiLocale': _source.uiLocale?.call() ?? 'en',
                'operation': 'describe',
                'config': instance.config,
                'parameters': {},
                'validateOnly': true,
              },
              cancellation: cancellation,
              onCancel: () => cancel.cancel(),
              host: (operation, arguments) {
                if (operation != 'credentials') {
                  throw const PluginExecutionException(
                    'Local declarations cannot perform I/O',
                    code: 'metadata_io',
                  );
                }
                _source._checkInstanceSnapshot(instance);
                return _source.bridge.call(
                  source.manifest,
                  instance,
                  operation,
                  arguments,
                  cancel,
                );
              },
            ),
          );
    cancellation?.check();
    _source._checkInstanceSnapshot(instance);
    if (context != _localContext(instance)) {
      throw const PluginExecutionException(
        'Source changed during local declaration',
        code: 'auth_changed',
      );
    }
    return _parseDeclarationForInstance(
      id,
      source.manifest,
      value,
      localization: source.manifest.localization,
      applyPolicy: applyCapabilityPolicy,
    );
  }

  Future<SourceDescription> localPluginSpecification(
    String pluginId, {
    PluginCancellation? cancellation,
  }) async {
    final context = _source.packages.activationEpoch(pluginId);
    final source = await _source.packages.inspect(pluginId);
    cancellation?.check();
    if (source == null) {
      throw const PluginExecutionException('插件未安装', code: 'disabled');
    }
    final value = await _source.runtime.execute(
      runtime: source.runtime,
      source: source.source,
      request: {
        'operation': 'describe',
        'validateOnly': true,
        'config': {},
        'parameters': {},
        'uiLocale': _source.uiLocale?.call() ?? 'en',
      },
      cancellation: cancellation,
      host: (operation, arguments) async {
        if (operation == 'credentials') return <String, dynamic>{};
        throw const PluginExecutionException(
          'Local declarations cannot perform I/O',
          code: 'metadata_io',
        );
      },
    );
    cancellation?.check();
    if (context != _source.packages.activationEpoch(pluginId)) {
      throw const PluginExecutionException(
        'Source changed during local declaration',
        code: 'auth_changed',
      );
    }
    return _parseDeclaration(
      source.manifest,
      jsonMap(value),
      localization: source.manifest.localization,
    );
  }

  Future<SourceDescription> descriptionFor(
    String instanceId, {
    PluginCancellation? cancellation,
    ({SourcePackage package, _SourceExecutionSnapshot snapshot})?
    checkedPackage,
    VideoPlaybackTrace? transportTrace,
    ({SourceDescription description, _SourceExecutionSnapshot snapshot})?
    verifiedDetail,
  }) async {
    final instance = _source.store.find(instanceId);
    final account = _source.accountVersion(instance.id);
    final context = _descriptionContext(instance.id);
    final previous = _source.cachedDescription(instance.id);
    final snapshot =
        verifiedDetail?.snapshot ?? _source._contexts.capture(instance);
    final expires = _now + const Duration(seconds: 5);
    cancellation?.check();
    final SourceDescription description;
    if (verifiedDetail != null) {
      if (!_source._contexts.isCurrent(snapshot)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      description = verifiedDetail.description;
    } else {
      // Only reuse the bytes already checked in this open operation. The live
      // describe call below still follows the normal execution and auth path.
      final reuse =
          checkedPackage != null &&
          checkedPackage.snapshot.instanceId == instanceId &&
          checkedPackage.package.manifest.id == instance.pluginId &&
          _source._contexts.isCurrent(checkedPackage.snapshot);
      final clock = transportTrace == null || !VideoPlaybackTrace.enabled
          ? null
          : (Stopwatch()..start());
      final source = reuse
          ? checkedPackage.package
          : await _source.package(instance.pluginId);
      transportTrace?.mark(
        'description_package_ready',
        count: clock?.elapsedMilliseconds,
        kind: reuse ? 'reused' : 'live',
      );
      clock?.reset();
      Future<Map<String, dynamic>> describe() =>
          _source.call(instance.id, 'describe', {}, cancellation: cancellation);
      final raw =
          await (transportTrace?.transportDescription(describe) ?? describe());
      transportTrace?.mark(
        'description_live_ready',
        count: clock?.elapsedMilliseconds,
      );
      description = _parseDeclarationForInstance(
        instance.id,
        source.manifest,
        raw,
        localization: _source.messageCatalogs[instance.pluginId],
      );
      transportTrace?.mark('description_parsed');
    }
    if (account != _source.accountVersion(instance.id)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    if (context == _descriptionContext(instance.id)) {
      if (previous != null &&
          (!description.capabilities.operations.containsAll(
                previous.capabilities.operations,
              ) ||
              !description.capabilities.entries
                  .map((entry) => entry['id'])
                  .toSet()
                  .containsAll(
                    previous.capabilities.entries.map((entry) => entry['id']),
                  ))) {
        final expectedContext = _descriptionContext(
          instance.id,
          account: account + 1,
        );
        await _source.invalidateAccount(instance.id, expectedAccount: account);
        if (_source.accountVersion(instance.id) != account + 1 ||
            expectedContext != _descriptionContext(instance.id)) {
          throw const PluginExecutionException(
            '账号已变化，请重新加载',
            code: 'auth_changed',
          );
        }
      }
      _descriptions[instance.id] = description;
      _descriptionContexts[instance.id] = _descriptionContext(instance.id);
      _playbackDescriptions.remove(instanceId);
      // A permission contraction, account change or renewal must go through a
      // new live description before it can produce a playback declaration.
      if (description.performance.reusePlaybackDescription &&
          _now < expires &&
          _source._contexts.isCurrent(snapshot)) {
        _playbackDescriptions[instanceId] = (
          value: description,
          snapshot: snapshot,
          expires: expires,
        );
      }
      _changed();
    }
    return description;
  }

  Future<SourceDescription?> acceptDetailDescription(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> raw,
    _SourceExecutionSnapshot snapshot,
  ) async {
    final SourceDescription description;
    try {
      description = _parseDeclarationForInstance(
        instance.id,
        source.manifest,
        raw,
        localization: _source.messageCatalogs[instance.pluginId],
      );
    } on FormatException {
      // An invalid optional declaration falls back to the ordinary live read.
      return null;
    } on TypeError {
      return null;
    }
    if (!description.performance.reusePlaybackDescription) return null;
    return descriptionFor(
      instance.id,
      verifiedDetail: (description: description, snapshot: snapshot),
    );
  }
}
