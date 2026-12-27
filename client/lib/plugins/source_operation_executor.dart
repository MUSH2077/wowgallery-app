part of 'source_registry.dart';

/// Guarded source state and existing host effects required by execution.
abstract interface class _SourceOperationAccess {
  _SourceExecutionContexts get _contexts;
  SourceStore get store;
  SourceCapabilityPolicyStore get capabilityPolicies;
  PluginPackages get packages;
  SourceHostBridge get bridge;
  PluginRuntime get runtime;
  GalleryState get gallery;
  String Function()? get uiLocale;
  int accountVersion(String id);
  int _storedAccountVersion(String id);
  int? _interactionVersion(String id);
  bool _hasAuthenticationFailure(String id);
  PluginExecutionException? accountAccessFailure(String id);
  void _checkImageSearchPage(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    PluginCancellation? cancellation,
  );
  Future<Object?> _imageSearchPageHttp(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    PluginCancellation? cancellation,
    void Function() checkExecution,
  );
  Future<Map<String, dynamic>> _uploadImage(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    void Function() checkExecution,
  );
  Future<Map<String, dynamic>> _uploadCommentImage(
    SourceInstance instance,
    SourcePackage source,
    String operation,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    void Function() checkExecution,
  );
  bool _hasCommentUploadAttempt(
    SourceInstance instance,
    String operation,
    Map<String, dynamic> parameters,
  );
  void _rememberIdentity(String id, String field, String value);
  Future<Object?> _imageSearchPreflightHttp(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    PluginCancellation? cancellation,
    void Function() checkExecution,
  );
  void _acceptPlaybackResources(
    String id,
    SourcePackage source,
    String operation,
    Map<String, dynamic> result,
  );
  Future<SourcePackage> package(String id);
  Future<Map<String, dynamic>> _validatedSpecification(
    SourceInstance instance,
    SourcePackage source,
    PluginCancellation? cancellation,
  );
  Future<void> _refresh(
    SourceInstance instance,
    SourcePackage source,
    String operation,
    Map<String, dynamic> auth,
  );
  Future<void> invalidateAccount(
    String id, {
    bool authenticationFailure = false,
    PluginExecutionException? accessFailure,
    PluginCancellation? completingRead,
    int? expectedAccount,
  });
}

typedef _CheckedPlaybackCatalogPackage = ({
  SourcePackage source,
  _SourceExecutionSnapshot snapshot,
  int activationEpoch,
});

/// Owns guarded interpretation, read coalescing and generic operation effects.
class _SourceOperationExecutor {
  _SourceOperationExecutor(this._source);
  final _SourceOperationAccess _source;
  final _acceptedDetails = Expando<String>();
  final _playbackCatalogs =
      Expando<
        ({
          String operation,
          String instance,
          Map<String, dynamic>? Function(SourcePackage) approvedDetail,
          _CheckedPlaybackCatalogPackage? checkedPackage,
          VideoPlaybackTrace trace,
        })
      >();

  // Only the Registry can bind the input map identity. Parameters alone
  // cannot create a trusted detail inside the interpreter request.
  void bindPlaybackCatalog(
    Map<String, dynamic> params,
    String operation,
    String instance,
    Map<String, dynamic>? Function(SourcePackage) approvedDetail, {
    required _CheckedPlaybackCatalogPackage? checkedPackage,
    required VideoPlaybackTrace trace,
  }) {
    _playbackCatalogs[params] = (
      operation: operation,
      instance: instance,
      approvedDetail: approvedDetail,
      checkedPackage: checkedPackage,
      trace: trace,
    );
  }

  String? acceptedDetailContext(Map<String, dynamic> result) =>
      _acceptedDetails[result];
  void copyPlaybackCatalogBinding(
    Map<String, dynamic> original,
    Map<String, dynamic> detached,
  ) {
    _playbackCatalogs[detached] = _playbackCatalogs[original];
  }

  Future<SourcePackage> packageForOperation(
    SourceInstance instance,
    String operation,
    Map<String, dynamic> parameters,
    PluginCancellation? cancellation, {
    required String stage,
    bool allowReuse = true,
  }) {
    Future<SourcePackage> read() {
      final pending = _source.package(instance.pluginId);
      return cancellation?.wait(pending) ?? pending;
    }

    final binding = _playbackCatalogs[parameters];
    if (binding == null ||
        binding.operation != operation ||
        binding.instance != instance.id) {
      return read();
    }
    final checked = binding.checkedPackage;
    if (allowReuse &&
        checked != null &&
        !VideoPlaybackTrace.skipCatalogPackageReuse &&
        checked.snapshot.instanceId == instance.id &&
        checked.snapshot.pluginId == instance.pluginId &&
        checked.activationEpoch ==
            _source.packages.activationEpoch(instance.pluginId) &&
        _source._contexts.isCurrent(checked.snapshot)) {
      cancellation?.check();
      binding.trace.mark('package_reused', kind: stage);
      return Future.value(checked.source);
    }
    if (!VideoPlaybackTrace.enabled) return read();
    binding.trace.mark('package_read_begin', kind: stage);
    return read().then((source) {
      binding.trace.mark('package_read_ready', kind: stage);
      return source;
    });
  }

  final _readRequests = SourceReadCoalescer();
  void clearReads() => _readRequests.clear();
  void invalidateReads(String id, {PluginCancellation? completingRead}) =>
      _readRequests.clearInstance(id, completingRead: completingRead);

  // Use the declaration validated for this request, even when no UI has
  // requested metadata or a policy change has invalidated the UI cache.
  void checkCapability(
    String instanceId,
    SourceDescription? rawDesc,
    String operation,
    Map<String, dynamic> parameters,
  ) {
    final capabilityPolicy = _source.capabilityPolicies.policyFor(instanceId);
    if (!capabilityPolicy.isDefault) {
      if (!capabilityPolicy.allowsOperation(rawDesc, operation)) {
        throw const PluginExecutionException(
          '此功能已被当前实例的能力策略禁用',
          code: 'capability_disabled',
        );
      }
      if (operation == 'browse' && rawDesc != null) {
        final entry = parameters['entry'];
        if (entry is String &&
            capabilityPolicy.resolveBlockedEntries(rawDesc).contains(entry)) {
          throw const PluginExecutionException(
            '此浏览分区已被当前实例的能力策略禁用',
            code: 'capability_disabled',
          );
        }
      }
    }
  }

  Future<Map<String, dynamic>> call(
    SourceInstance instance,
    SourcePackage source,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
    bool validateOnly = false,
    bool authRenewal = false,
    SourceDescription? validatedDescription,
  }) async {
    final transportDescribe = operation == 'describe'
        ? VideoPlaybackTrace.currentTransportDescription
        : null;
    SourceInstanceDirectory.requireOperation(instance.role, operation);
    _source._contexts.checkInstanceSnapshot(instance);
    if (!instance.enabled) {
      throw const PluginExecutionException('此来源已禁用', code: 'disabled');
    }
    if (!validateOnly && !authRenewal) {
      checkCapability(instance.id, validatedDescription, operation, parameters);
    }
    final cancel = CancelToken();
    final account = _source.accountVersion(instance.id);
    final context = _source._contexts.executionContext(instance.id, source);
    var credentialRevision = _source.store.secrets.revision(instance.id);
    final pageContext = operation == 'imageSearchPage'
        ? _source._contexts.capture(instance)
        : null;
    final atomicLogin =
        operation == 'completeAuth' &&
        source.manifest.requiredHostCapabilities.contains('auth.atomicSession');
    final pendingCredentials = <String, String?>{};
    SourceWebSocketLease? socketLease;
    var openedSocket = false;
    void checkExecutionContext() {
      final currentRevision = _source.store.secrets.revision(instance.id);
      if (pageContext != null &&
          credentialRevision != currentRevision &&
          _source._contexts.canAdvanceCredentials(pageContext)) {
        credentialRevision = currentRevision;
      }
      if (account != _source.accountVersion(instance.id) ||
          context != _source._contexts.executionContext(instance.id, source) ||
          credentialRevision != currentRevision) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
    }

    void checkAccount() {
      checkExecutionContext();
      if (operation == 'imageSearchPage') {
        _source._checkImageSearchPage(
          instance,
          source,
          parameters,
          cancellation,
        );
      }
    }

    if (operation == 'imageSearchPage') {
      if (validateOnly) {
        throw const PluginExecutionException(
          'Image search result is invalid or expired',
          code: 'page_grant',
        );
      }
      checkAccount();
    }

    final playback = _playbackCatalogs[parameters];
    final catalogInput =
        !validateOnly &&
            playback?.operation == operation &&
            playback?.instance == instance.id &&
            source.manifest.requiredHostCapabilities.contains(
              'media.playbackDetailReuse',
            )
        ? playback
        : null;
    final approvedDetail = catalogInput?.approvedDetail(source);
    final catalogTrace = catalogInput != null && VideoPlaybackTrace.enabled;
    catalogInput?.trace.mark('runtime_begin');
    var describeBridgeCalls = 0;
    transportDescribe?.mark('describe_runtime_begin');
    final result = jsonMap(
      await _source.runtime
          .execute(
            runtime: source.runtime,
            source: source.source,
            request: {
              'instanceId': instance.id,
              'uiLocale': _source.uiLocale?.call() ?? 'en',
              'operation': operation,
              'config': instance.config,
              if (source.manifest.domainSlots.isNotEmpty)
                'domainSlots': source.manifest.activeDomainSlots(
                  instance.userGrantedDomains,
                  config: instance.config,
                ),
              'parameters': parameters,
              'validateOnly': validateOnly,
              if (approvedDetail != null) '_hostPlaybackDetail': approvedDetail,
              if (!validateOnly &&
                  operation == 'getWork' &&
                  source.manifest.requiredHostCapabilities.contains(
                    'media.playbackDetailReuse',
                  ))
                '_hostPreparePlaybackIdentity': true,
              if (catalogTrace) '_hostPlaybackTiming': true,
              if (catalogTrace && VideoPlaybackTrace.keepOriginalDashCdnOrder)
                '_hostKeepOriginalDashCdnOrder': true,
              if (catalogInput != null &&
                  VideoPlaybackTrace.skipPlaybackWbiReuse)
                '_hostSkipPlaybackWbiReuse': true,
              if (!validateOnly &&
                  _source._hasCommentUploadAttempt(
                    instance,
                    operation,
                    parameters,
                  ))
                '_hostScopedCommentUpload': true,
            },
            host: (op, args) async {
              checkAccount();
              socketLease?.check();
              if (op == 'commentImageUpload' && !validateOnly) {
                if (_source.capabilityPolicies
                    .policyFor(instance.id)
                    .readOnly) {
                  throw const PluginExecutionException(
                    '只读模式已拦截远端上传操作',
                    code: 'capability_disabled',
                  );
                }
                return _source._uploadCommentImage(
                  instance,
                  source,
                  operation,
                  parameters,
                  args,
                  cancel,
                  () {
                    checkAccount();
                    cancellation?.check();
                  },
                );
              }
              if (op == 'imageUpload') {
                if (operation != 'imageSearch' || validateOnly) {
                  throw const PluginExecutionException(
                    'Image upload requires an active search attempt',
                    code: 'upload_grant',
                  );
                }
                return _source._uploadImage(
                  instance,
                  source,
                  parameters,
                  args,
                  cancel,
                  () {
                    checkAccount();
                    cancellation?.check();
                  },
                );
              }
              if (socketLease != null &&
                  (op == 'secretWrite' || op == 'secretDelete')) {
                throw const PluginExecutionException(
                  '账号已变化，请重新加载',
                  code: 'auth_changed',
                );
              }
              if (atomicLogin &&
                  (op == 'secretWrite' || op == 'secretDelete')) {
                final field = '${args['field']}';
                _source.bridge.checkSecretAccess(source.manifest, field);
                pendingCredentials[field] = op == 'secretWrite'
                    ? '${args['value']}'
                    : null;
                return {'ok': true};
              }
              if (op == 'websocket') {
                if (openedSocket) {
                  throw const PluginExecutionException(
                    '插件申请了未知宿主能力',
                    code: 'query',
                  );
                }
                openedSocket = true;
                final revision = credentialRevision;
                socketLease = await _source.bridge.openWebSocketLease(
                  source.manifest,
                  instance,
                  args,
                  cancel,
                  () {
                    checkAccount();
                    _source._contexts.checkInstanceSnapshot(instance);
                    cancellation?.check();
                    if (revision !=
                        _source.store.secrets.revision(instance.id)) {
                      throw const PluginExecutionException(
                        '账号已变化，请重新加载',
                        code: 'auth_changed',
                      );
                    }
                  },
                );
                socketLease!.check();
                return {'ready': true};
              }
              final clear = op == 'http' && args['clearOn401'] == true;
              final httpTiming =
                  op == 'http' &&
                  catalogTrace &&
                  args['profileStartup'] == true;
              if (httpTiming) catalogInput.trace.mark('http_bridge_begin');
              final arguments = op == 'sessionCache'
                  ? {
                      ...args,
                      '_hostContext': jsonEncode([context, credentialRevision]),
                    }
                  : op == 'http' &&
                        (clear ||
                            httpTiming ||
                            args.containsKey('_hostHttpTiming'))
                  ? {
                      ...args,
                      if (clear) 'clearOn401': false,
                      '_hostHttpTiming': httpTiming,
                    }
                  : args;
              final bridgeId = transportDescribe == null
                  ? null
                  : ++describeBridgeCalls;
              final bridgeKind = transportDescribe == null
                  ? null
                  : switch (op) {
                      'credentials' => 'credentials',
                      'http' => 'http',
                      _ => 'other',
                    };
              transportDescribe?.mark(
                'describe_bridge_begin',
                request: bridgeId,
                kind: bridgeKind,
              );
              final result =
                  await (operation == 'imageSearchPage' && op == 'http'
                      ? _source._imageSearchPageHttp(
                          instance,
                          source,
                          parameters,
                          arguments,
                          cancel,
                          cancellation,
                          checkAccount,
                        )
                      : operation == 'imageSearch' && op == 'http'
                      ? _source._imageSearchPreflightHttp(
                          instance,
                          source,
                          parameters,
                          arguments,
                          cancel,
                          cancellation,
                          checkAccount,
                        )
                      : _source.bridge.call(
                          source.manifest,
                          instance,
                          op,
                          arguments,
                          cancel,
                          allowReadOnlyHttpWrite:
                              op == 'http' &&
                              (authRenewal ||
                                  isHostLifecycleOperation(
                                    validatedDescription,
                                    operation,
                                  )),
                        ));
              transportDescribe?.mark(
                'describe_bridge_ready',
                request: bridgeId,
                kind: bridgeKind,
              );
              if (op == 'secretWrite' || op == 'secretDelete') {
                credentialRevision++;
                checkExecutionContext();
              } else {
                checkAccount();
              }
              socketLease?.check();
              if (op == 'secretWrite' || op == 'secretDelete') {
                _source._contexts.didWriteCredentials(
                  instance,
                  credentialRevision - 1,
                );
                if (operation == 'imageSearchPage') checkAccount();
              }
              if (clear &&
                  !atomicLogin &&
                  result is Map &&
                  result['status'] == 401) {
                await _source.bridge.call(
                  source.manifest,
                  instance,
                  'secretDelete',
                  {'field': '${args['authField'] ?? 'accessToken'}'},
                  cancel,
                );
                credentialRevision++;
                checkExecutionContext();
                _source._contexts.didWriteCredentials(
                  instance,
                  credentialRevision - 1,
                );
                if (operation == 'imageSearchPage') checkAccount();
              }
              if (atomicLogin && op == 'credentials' && result is Map) {
                return {...result, ...pendingCredentials}
                  ..removeWhere((key, value) => value == null);
              }
              return result;
            },
            onCancel: () => cancel.cancel(),
            cancellation: cancellation,
          )
          .catchError((Object error) {
            checkAccount();
            if (error is PluginExecutionException) {
              throw error.withLocalization(
                source.manifest.localization,
                source.manifest.id,
              );
            }
            throw error;
          })
          .whenComplete(() async => socketLease?.close()),
    );
    transportDescribe?.mark('describe_runtime_ready');
    checkAccount();
    cancellation?.check();
    if (result['_error'] != null) {
      throw PluginExecutionException(
        '${result['_error']}',
        code: '${result['code'] ?? 'source'}',
        messageKey: result['messageKey'] as String?,
        messageArgs: jsonMap(result['messageArgs']),
      ).withLocalization(source.manifest.localization, source.manifest.id);
    }
    if (atomicLogin && pendingCredentials.isNotEmpty) {
      final previous = credentialRevision;
      await _source.store.secrets.commitSession(
        instance.id,
        pendingCredentials,
        SourceHostBridge.credentialFields,
        () {
          checkAccount();
          cancellation?.check();
        },
      );
      credentialRevision++;
      checkAccount();
      _source._contexts.didWriteCredentials(instance, previous);
      _source.bridge.sessionCache.clearInstance(instance.id);
    }
    if (operation == 'getWork') {
      _acceptedDetails[result] = _source._contexts.executionContext(
        instance.id,
        source,
      );
    }
    _source._acceptPlaybackResources(instance.id, source, operation, result);
    return result;
  }

  Future<Map<String, dynamic>> execute(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
    Map<String, dynamic>? specification,
    bool confirmedMutation = false,
  }) async {
    final transportDescribe = operation == 'describe'
        ? VideoPlaybackTrace.currentTransportDescription
        : null;
    cancellation?.check();
    final instance = _source.store.find(instanceId);
    transportDescribe?.mark('describe_package_begin');
    final source = await packageForOperation(
      instance,
      operation,
      parameters,
      cancellation,
      stage: 'execution',
      allowReuse: !confirmedMutation,
    );
    transportDescribe?.mark('describe_package_ready');
    if (operation == 'imageSearchPage') {
      // Reject forged calls before declarations or auth renewal can do I/O.
      _source._checkImageSearchPage(instance, source, parameters, cancellation);
    }
    specification ??= operation == 'describe' || operation.endsWith('Auth')
        ? null
        : await _source._validatedSpecification(instance, source, cancellation);
    final description = SourceDescription.fromJson(specification ?? {});
    checkCapability(instanceId, description, operation, parameters);
    final write =
        confirmedMutation || requiresIsolatedExecution(description, operation);
    final publicRead =
        !write &&
        source.manifest.requiredHostCapabilities.contains('auth.publicReads') &&
        description.capabilities.supports(operation) &&
        description.auth.isPublicRead(
          operation,
          parameters,
          description.search,
        );
    if (write ||
        _playbackCatalogs[parameters] != null ||
        !description.capabilities.supports(operation) ||
        !description.performance.coalesceReadOperations.contains(operation) ||
        !isDeclaredRead(description, operation)) {
      return _executeOnce(
        instanceId,
        operation,
        parameters,
        specification: specification,
        cancellation: cancellation,
        confirmedMutation: confirmedMutation,
        publicRead: publicRead,
        preparedSource: source,
      );
    }
    final context = _source._contexts.specificationContext(instanceId, source);
    Object? ordered(Object? value) {
      if (value is Map<String, dynamic>) {
        return {
          for (final key in value.keys.toList()..sort())
            key: ordered(value[key]),
        };
      }
      if (value is List) return value.map(ordered).toList();
      return value;
    }

    final readParameters = jsonMap(jsonDecode(jsonEncode(parameters)));
    final key = jsonEncode([
      instanceId,
      context,
      operation,
      ordered(readParameters),
      _source._interactionVersion(instanceId),
      _source.gallery.mutation(instanceId)['version'],
    ]);
    try {
      final result = await _readRequests.run(
        instanceId,
        key,
        (master) => _executeOnce(
          instanceId,
          operation,
          readParameters,
          specification: specification,
          cancellation: master,
          publicRead: publicRead,
          preparedSource: source,
        ),
        cancellation: cancellation,
      );
      // The coalescer detaches each subscriber's map. Seal that exact copy
      // only after its guarded read completed; never retain the content result.
      if (operation == 'getWork') {
        _acceptedDetails[result] = _source._contexts.executionContext(
          instanceId,
          source,
        );
      }
      return result;
    } catch (error) {
      if (identical(error, _source.accountAccessFailure(instanceId))) rethrow;
      if (error is PluginExecutionException &&
          error.code == 'auth' &&
          _source._hasAuthenticationFailure(instanceId)) {
        rethrow;
      }
      if (context !=
          _source._contexts.specificationContext(instanceId, source)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _executeOnce(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
    Map<String, dynamic>? specification,
    bool confirmedMutation = false,
    bool publicRead = false,
    SourcePackage? preparedSource,
  }) async {
    final epoch = _source._storedAccountVersion(instanceId);
    final mutationVersion = _source.gallery.mutation(instanceId)['version'];
    final instance = _source.store.find(instanceId);
    cancellation?.check();
    final SourcePackage source =
        preparedSource ??
        (await (cancellation?.wait(_source.package(instance.pluginId)) ??
            _source.package(instance.pluginId)));
    specification ??= operation == 'describe' || operation.endsWith('Auth')
        ? null
        : await _source._validatedSpecification(instance, source, cancellation);
    final auth = jsonMap(specification?['auth']);
    SourceInstanceDirectory.requireAuthDelegates(instance.role, auth);
    final binding = SourceDescription.fromJson(specification ?? {});
    final refresh = publicRead ? null : auth['refreshOperation'] as String?;
    late Map<String, dynamic> result;
    try {
      if (refresh != null) {
        final reading = _source.store.secrets.read(
          instanceId,
          '${auth['expiryField'] ?? 'expiresAt'}',
        );
        final expiration = DateTime.tryParse(
          await (cancellation?.wait(reading) ?? reading) ?? '',
        );
        if (expiration != null &&
            expiration.isBefore(
              DateTime.now().add(const Duration(seconds: 30)),
            )) {
          final renewal = _source._refresh(instance, source, refresh, auth);
          await (cancellation?.wait(renewal) ?? renewal);
        }
      }
      try {
        cancellation?.check();
        result = await call(
          instance,
          source,
          operation,
          parameters,
          cancellation: cancellation,
          validatedDescription: binding,
        );
      } on PluginExecutionException catch (error) {
        // Uploads require a fresh explicit attempt after any send. Preflight
        // renewal above remains valid, but never replay the entire operation.
        if (error.code != 'auth' ||
            refresh == null ||
            confirmedMutation ||
            !canRepeatAfterAuth(binding, operation)) {
          rethrow;
        }
        cancellation?.check();
        final renewal = _source._refresh(instance, source, refresh, auth);
        await (cancellation?.wait(renewal) ?? renewal);
        result = await call(
          instance,
          source,
          operation,
          parameters,
          cancellation: cancellation,
          validatedDescription: binding,
        );
      }
    } on PluginExecutionException catch (error) {
      if (epoch != _source.accountVersion(instanceId)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      if (operation != 'completeAuth' &&
          operation != 'beginAuth' &&
          ['auth', 'permission', 'forbidden'].contains(error.code)) {
        await _source.invalidateAccount(
          instanceId,
          authenticationFailure: error.code == 'auth',
          accessFailure: error,
          completingRead: cancellation,
          expectedAccount: epoch,
        );
      }
      rethrow;
    }
    if ((_source._storedAccountVersion(instanceId)) != epoch) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    cancellation?.check();
    if (auth['identityOperation'] == operation &&
        SourceHostBridge.credentialFields.contains(
          auth['identityCredential'],
        )) {
      final identity = result['id'];
      if (identity is! String || identity.isEmpty || identity.length > 100) {
        throw const PluginExecutionException('未能核验当前账号身份', code: 'auth');
      }
      _source._rememberIdentity(
        instanceId,
        '${auth['identityCredential']}',
        identity,
      );
    }
    if (operation == 'completeAuth') {
      await _source.invalidateAccount(instanceId);
    }
    final mutation = SourceMutation.resolve(binding, operation);
    if (!confirmedMutation && mutation != null && parameters['id'] != null) {
      final legacy = SourceMutation.canonical(operation) != null;
      final state = result[mutation.field];
      if ((legacy || state is bool) &&
          result['confirmed'] != false &&
          result['ok'] != false) {
        final patch = <String, dynamic>{
          mutation.field: state is bool
              ? state
              : operation == 'editFavorite' || parameters['value'] == true,
        };
        final id = '${parameters['id']}';
        if (mutation == SourceMutation.favorite) {
          _source.gallery.patch(WorkRef(instanceId, id), patch);
        } else {
          _source.gallery.patchEntity(instanceId, mutation.scope, id, patch);
        }
      }
    }
    if (operation == 'getWork' &&
        !binding.interactions.any((v) => v.stateKey == 'isFavorite') &&
        result['isFavorite'] is bool &&
        _source.gallery.mutation(instanceId)['version'] == mutationVersion) {
      _source.gallery.patch(WorkRef(instanceId, '${parameters['id']}'), {
        'isFavorite': result['isFavorite'],
      });
    }
    final externalAction = binding.externalActions
        .where((a) => a.id == parameters['actionId'] && a.submit == operation)
        .firstOrNull;
    if (!confirmedMutation &&
        (mutation != null ||
            binding.capabilities.browseSpecs.any(
              (spec) => (spec['refreshOn'] as List? ?? []).contains(operation),
            ) ||
            externalAction != null)) {
      _source.gallery.didMutate(
        instanceId,
        operation,
        dependencies: externalAction?.refresh ?? const [],
      );
    }
    return result;
  }
}
