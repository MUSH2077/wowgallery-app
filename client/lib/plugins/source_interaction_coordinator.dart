part of 'source_registry.dart';

/// Existing source operations and persistence used by interaction confirmation.
abstract interface class _SourceInteractionAccess {
  _SourceExecutionContexts get _contexts;
  _SourceImageSearchSessions get _imageSearch;
  _SourceOperationExecutor get _execution;
  Future<void>? get _cacheDisposal;
  SourceStore get store;
  GalleryState get gallery;
  InteractionJournal get interactionJournal;
  int accountVersion(String id);
  SourceDescription? cachedDescription(String id);
  String? _knownIdentity(String id, String field);
  Future<SourceDescription> describe(SourceInstance instance);
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  });
  Future<String> interactionAccount(String id, String credential);
  Future<Map<String, dynamic>?> pendingInteraction(
    String id,
    String credential,
    String operation,
    String entity,
  );
  bool interactionBusy(String instance, String scope, String id);
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  });
  Future<Map<String, dynamic>> _validatedSpecification(
    SourceInstance instance,
    SourcePackage source,
    PluginCancellation? cancellation,
  );
  Future<Map<String, dynamic>> _executeCall(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
    Map<String, dynamic>? specification,
    bool confirmedMutation = false,
  });
}

/// Owns write locks, ordered interaction work, visibility and confirmation state.
class _SourceInteractionCoordinator {
  _SourceInteractionCoordinator(this._source);
  final _SourceInteractionAccess _source;
  final _activeWrites = <String>{};
  final _interactionEpoch = <String, int>{};
  String _newFormAttempt() {
    final random = Random.secure();
    return base64UrlEncode(List<int>.generate(18, (_) => random.nextInt(256)));
  }

  int? version(String id) => _interactionEpoch[id];

  // Account invalidation clears visibility; writes and queues retain their
  // owners until their original finally blocks release them.
  void clearVisibility(String instanceId) {
    if (_visibility.remove(instanceId) != null) _visibilityRevision++;
    _loadingVisibility.removeWhere((key, _) => key.startsWith('$instanceId/'));
  }

  Future<SourceExternalAction> _externalAction(
    String instanceId,
    String actionId,
    ExternalEntity entity, {
    PluginCancellation? cancellation,
  }) async {
    final instance = _source.store.find(instanceId);
    if (!instance.enabled) {
      throw const PluginExecutionException('目标来源已停用', code: 'disabled');
    }
    final description = await _source.descriptionFor(
      instanceId,
      cancellation: cancellation,
    );
    final action = description.externalActions
        .where(
          (a) =>
              a.id == actionId &&
              a.target == entity.target &&
              description.capabilities.supports(a.prepare) &&
              (a.submit == null ||
                  description.capabilities.supports(a.submit!)),
        )
        .firstOrNull;
    if (action == null) {
      throw const PluginExecutionException('目标来源当前不支持此操作', code: 'unsupported');
    }
    return action;
  }

  Future<PreparedExternalAction> prepareExternal(
    String targetId,
    String actionId,
    ExternalEntity entity, {
    PluginCancellation? cancellation,
  }) async {
    final epoch = _source.accountVersion(targetId);
    final configuration = jsonEncode(_source.store.find(targetId).config);
    final action = await _externalAction(
      targetId,
      actionId,
      entity,
      cancellation: cancellation,
    );
    cancellation?.check();
    final form = await _source.call(targetId, action.prepare, {
      'actionId': action.id,
      'entity': entity.toJson(),
    }, cancellation: cancellation);
    final session = PreparedExternalAction(
      targetId: targetId,
      actionId: actionId,
      entity: entity,
      accountEpoch: epoch,
      configuration: configuration,
      form: form,
    );
    _checkExternalSession(session);
    return session;
  }

  void _checkExternalSession(PreparedExternalAction session) {
    if (session.accountEpoch != _source.accountVersion(session.targetId) ||
        session.configuration !=
            jsonEncode(_source.store.find(session.targetId).config)) {
      throw const PluginExecutionException(
        '目标账号或连接已变化，请重新打开操作表单',
        code: 'auth_changed',
      );
    }
  }

  Future<Map<String, dynamic>> submitExternal(
    PreparedExternalAction session,
    Map<String, dynamic> values,
  ) async {
    _checkExternalSession(session);
    final targetId = session.targetId,
        actionId = session.actionId,
        entity = session.entity;
    final lock = jsonEncode([
      targetId,
      'external',
      entity.target,
      entity.ref.toJson(),
    ]);
    if (!_activeWrites.add(lock)) {
      throw const PluginExecutionException('此对象正在处理', code: 'write_busy');
    }
    try {
      final action = await _externalAction(targetId, actionId, entity);
      _checkExternalSession(session);
      if (action.submit == null) {
        throw const PluginExecutionException('此操作只读', code: 'unsupported');
      }
      final result = await _source.call(targetId, action.submit!, {
        'values': values,
        'actionId': action.id,
        'entity': entity.toJson(),
      });
      return result;
    } finally {
      _activeWrites.remove(lock);
    }
  }

  Future<String> interactionAccount(String id, String credential) async {
    if (!SourceHostBridge.credentialFields.contains(credential)) {
      throw const PluginExecutionException('互动账号字段不受支持', code: 'plugin');
    }
    final value =
        _source._knownIdentity(id, credential) ??
        await _source.store.secrets.read(id, credential);
    return sha256.convert(utf8.encode('$credential:${value ?? ''}')).toString();
  }

  /// Stable known identity without an extra authentication request. Web login
  /// identities may be verified in memory without being stored as credentials.
  Future<String?> knownInteractionAccount(String id, String credential) async {
    if (!SourceHostBridge.credentialFields.contains(credential)) {
      throw const PluginExecutionException('互动账号字段不受支持', code: 'plugin');
    }
    final value =
        _source._knownIdentity(id, credential) ??
        await _source.store.secrets.read(id, credential);
    if (value == null || value.isEmpty) return null;
    return sha256.convert(utf8.encode('$credential:$value')).toString();
  }

  Future<String> _interactionKey(
    String id,
    String credential,
    String operation,
    String entity,
  ) async => _source.interactionJournal.key(
    id,
    await _source.interactionAccount(id, credential),
    operation,
    entity,
  );
  Future<Map<String, dynamic>?> pendingInteraction(
    String id,
    String credential,
    String operation,
    String entity,
  ) async => _source.interactionJournal.read(
    await _interactionKey(id, credential, operation, entity),
  );
  bool interactionBusy(String instance, String scope, String id) =>
      _activeWrites.contains(jsonEncode([instance, scope, id]));

  final Map<String, Future<void>> _interactionQueues = {};

  /// Keep entity confirmation ordered while each control owns its waiting state.
  Future<void> queueInteraction(
    String instance,
    String scope,
    String id,
    Future<void> Function() perform,
  ) async {
    final key = jsonEncode([instance, scope, id]);
    final account = _source.accountVersion(instance);
    final previous = _interactionQueues[key];
    final done = Completer<void>();
    _interactionQueues[key] = done.future;
    try {
      await previous;
      if (account != _source.accountVersion(instance)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      await perform();
    } finally {
      done.complete();
      if (identical(_interactionQueues[key], done.future)) {
        _interactionQueues.remove(key);
      }
    }
  }

  Future<Map<String, dynamic>> confirmPendingReply(
    String instanceId,
    String id,
    String? parentId,
    String createdId,
  ) async {
    final account = _source.accountVersion(instanceId);
    final description = await _source.describe(_source.store.find(instanceId));
    final editor = description.commentEditor;
    final operation = editor['confirmOperation'];
    if (operation is! String) {
      throw const PluginExecutionException('此来源不支持回复核对', code: 'unsupported');
    }
    final key = await _interactionKey(
      instanceId,
      '${editor['accountCredential'] ?? 'userId'}',
      '${editor['operation'] ?? 'sendComment'}',
      '$id:${parentId ?? ''}',
    );
    if (account != _source.accountVersion(instanceId)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    final pending = _source.interactionJournal.read(key);
    if (pending == null || pending['createdId'] != createdId) {
      return {'confirmed': false, 'message': '待核对记录已变化，请重新加载'};
    }
    final lock = jsonEncode([instanceId, 'work', id]);
    if (!_activeWrites.add(lock)) {
      throw const PluginExecutionException('此内容正在处理，请稍候', code: 'write_busy');
    }
    _source.gallery.notifyInteraction();
    try {
      final result = await _source.call(instanceId, operation, {
        'id': id,
        if (parentId != null) 'parentId': parentId,
        if (pending['rootId'] is String) 'rootId': pending['rootId'],
        'createdId': createdId,
      });
      if (account != _source.accountVersion(instanceId)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      if (result['confirmed'] == true &&
          result['createdId'] == createdId &&
          jsonEncode(_source.interactionJournal.read(key)) ==
              jsonEncode(pending)) {
        await _source.interactionJournal.clear(key);
        if (account != _source.accountVersion(instanceId)) {
          throw const PluginExecutionException(
            '账号已变化，请重新加载',
            code: 'auth_changed',
          );
        }
        return {...result, 'draftHash': pending['draftHash']};
      }
      return {...result, 'confirmed': false};
    } finally {
      _activeWrites.remove(lock);
      _source.gallery.notifyInteraction();
    }
  }

  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    // Capture the wire request before package and credential lookups can yield.
    final detached = jsonMap(jsonDecode(jsonEncode(parameters)));
    _source._execution.copyPlaybackCatalogBinding(parameters, detached);
    parameters = detached;
    final epoch = _source.accountVersion(instanceId);
    final interactionEpoch = _interactionEpoch[instanceId] ?? 0;
    final version = _source.gallery.mutation(instanceId)['version'];
    final instance = _source.store.find(instanceId);
    final requestContext = _source._contexts.capture(instance);
    final source = await _source._execution.packageForOperation(
      instance,
      operation,
      parameters,
      cancellation,
      stage: 'interaction',
    );
    if (operation == 'imageSearch' &&
        source.manifest.imageSearchProvider?.structuredEnabled == false) {
      _source._imageSearch.checkReviewAdmission(
        instance,
        source,
        parameters,
        cancellation,
      );
    }
    final raw = operation == 'describe' || operation.endsWith('Auth')
        ? null
        : await _source._validatedSpecification(instance, source, cancellation);
    final description = raw == null ? null : SourceDescription.fromJson(raw);
    _source._execution.checkCapability(
      instanceId,
      description,
      operation,
      parameters,
    );
    final visibility = jsonMap(raw?['visibility']);
    final workPage = description?.isWorkPage(operation, parameters) == true;
    String? visibilityWarning;
    if (visibility['operation'] is String && workPage) {
      try {
        await _loadVisibility(instanceId, visibility, cancellation);
      } catch (error) {
        if (error is PluginExecutionException && error.code == 'cancelled') {
          rethrow;
        }
        visibilityWarning = '账号黑名单读取失败；当前规则未更新，请在设置中重试';
      }
    }
    final action = description?.interactions
        .where((v) => v.operation == operation)
        .firstOrNull;
    final form = description?.actions
        .where(
          (v) =>
              v['confirmedWrite'] == true &&
              '${v['operation'] ?? v['id']}' == operation,
        )
        .firstOrNull;
    void checkForm() {
      if (form == null) return;
      cancellation?.check();
      _checkFormSnapshot(requestContext);
    }

    checkForm();
    if (form != null) {
      for (final entry in jsonMap(form['normalizers']).entries) {
        if (parameters[entry.key] is! String) continue;
        final value = parameters[entry.key] as String;
        if (entry.value == 'trimLines') {
          parameters[entry.key] = value
              .split('\n')
              .map((v) => v.trim())
              .join('\n')
              .trim();
        }
        if (entry.value == 'underscoreWhitespace') {
          parameters[entry.key] = value.trim().replaceAll(RegExp(r'\s+'), '_');
        }
      }
    }
    final editor = description?.commentEditor ?? const <String, dynamic>{};
    final replyWrite =
        editor.isNotEmpty &&
        operation == '${editor['operation'] ?? 'sendComment'}';
    final guarded = action != null || replyWrite || form != null;
    // A validateOnly declaration may be the guest version. Reject disabled
    // mutations using the current account declaration, not guest defaults.
    final commentWrite = replyWrite || operation == 'sendComment';
    final live =
        _source.cachedDescription(instanceId) ??
        (commentWrite
            ? await _source.descriptionFor(
                instanceId,
                cancellation: cancellation,
              )
            : null);
    if (commentWrite &&
        live != null &&
        SourceComments(live, '${parameters['id'] ?? ''}').send != operation) {
      throw const PluginExecutionException('此操作当前不可用', code: 'unsupported');
    }
    final liveBindings = live?.boundActions
        .where((a) => a.operation == operation)
        .toList();
    if (live != null &&
        (live.interactions.any((a) => a.operation == operation && !a.enabled) ||
            liveBindings != null &&
                liveBindings.isNotEmpty &&
                liveBindings.every((a) => !a.enabled))) {
      throw const PluginExecutionException('此操作当前不可用', code: 'unsupported');
    }
    final identity = description?.auth.data['identityOperation'];
    if (identity is String &&
        identity != operation &&
        (guarded ||
            description!.interactions.any((v) => v.read == operation))) {
      await _source._executeCall(
        instanceId,
        identity,
        {},
        specification: raw,
        cancellation: cancellation,
      );
      checkForm();
    }
    final scope = action?.scope ?? '${form?['scope'] ?? 'work'}';
    final id = '${parameters['id'] ?? ''}';
    final lock = jsonEncode([instanceId, scope, id]);
    String? key;
    bool formSettled = false;
    Map<String, dynamic>? formPending;
    Map<String, dynamic> formReceipt = {};
    PluginExecutionException pendingChangedError() =>
        const PluginExecutionException('待核对记录已变化，请重新加载', code: 'pending_write');
    final readKeys = <SourceInteraction, String>{};
    for (final interaction
        in description?.interactions.where((v) => v.read == operation) ??
            <SourceInteraction>[]) {
      readKeys[interaction] = await _interactionKey(
        instanceId,
        interaction.accountCredential,
        interaction.operation,
        id,
      );
    }
    if (epoch != _source.accountVersion(instanceId)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    if (guarded) {
      if (!_activeWrites.add(lock)) {
        throw const PluginExecutionException('此内容正在处理，请稍候', code: 'write_busy');
      }
      _interactionEpoch[instanceId] = (_interactionEpoch[instanceId] ?? 0) + 1;
      try {
        key = await _interactionKey(
          instanceId,
          action?.accountCredential ??
              form?['accountCredential'] as String? ??
              '${editor['accountCredential'] ?? 'userId'}',
          operation,
          replyWrite ? '$id:${parameters['parentId'] ?? ''}' : id,
        );
        checkForm();
        if (_source.interactionJournal.read(key) != null) {
          throw const PluginExecutionException(
            '上次操作结果待核对，请先重新读取或在原站核对',
            code: 'pending_write',
          );
        }
        final rootId = parameters['rootId'];
        final pending = <String, dynamic>{
          'status': 'sending',
          if (form != null) '_hostAttempt': _newFormAttempt(),
          if (form != null)
            'confirmation': {
              for (final field
                  in (form['confirmationParameters'] as List? ?? []))
                '$field': parameters['$field'],
            },
          if (form != null)
            'confirmationHashes': {
              for (final field in (form['confirmationHashes'] as List? ?? []))
                '$field': sha256
                    .convert(utf8.encode('${parameters['$field'] ?? ''}'))
                    .toString(),
            },
          if (replyWrite)
            'draftHash': sha256
                .convert(utf8.encode('${parameters['text'] ?? ''}'.trim()))
                .toString(),
          if (replyWrite &&
              parameters['parentId'] is String &&
              rootId is String &&
              rootId.isNotEmpty &&
              rootId.length <= 128)
            'rootId': rootId,
          'requested': parameters['value'],
          'startedAt': DateTime.now().toUtc().toIso8601String(),
        };
        if (form != null) {
          formPending = pending;
          if (!await _source.interactionJournal.replaceIfMatches(
            key,
            null,
            pending,
            checkCurrent: checkForm,
          )) {
            throw pendingChangedError();
          }
        } else {
          await _source.interactionJournal.save(key, pending);
        }
        checkForm();
      } catch (_) {
        _activeWrites.remove(lock);
        rethrow;
      }
      _source.gallery.notifyInteraction();
    }
    try {
      checkForm();
      if (epoch != _source.accountVersion(instanceId)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      final result = await _source._executeCall(
        instanceId,
        operation,
        parameters,
        specification: raw,
        confirmedMutation: guarded,
        cancellation: cancellation,
      );
      checkForm();
      if (form != null) {
        result.remove('_hostPendingFingerprint');
        result.remove('_hostAttempt');
        formReceipt = {
          if (const {
            'acknowledged',
            'notNeeded',
            'unconfirmed',
          }.contains(result['writeStatus']))
            'writeStatus': result['writeStatus'],
          if (result['createdId'] is String &&
              (result['createdId'] as String).isNotEmpty)
            'createdId': result['createdId'],
        };
        // Persist the original response receipt before cleanup can fail.
        if (result['confirmed'] == true && formReceipt.isNotEmpty) {
          final pending = {
            ...formPending!,
            ...formReceipt,
            'status': 'unknown',
          };
          if (!await _source.interactionJournal.replaceIfMatches(
            key!,
            formPending,
            pending,
            checkCurrent: checkForm,
          )) {
            throw pendingChangedError();
          }
          formPending = pending;
          checkForm();
        }
      }
      if (operation == visibility['operation'] ||
          form?['read'] == visibility['operation'] &&
              result['confirmed'] == true) {
        final filter = SourceVisibility.fromJson(result);
        if (epoch == _source.accountVersion(instanceId)) {
          _setVisibility(instanceId, filter);
        }
      }
      final hostWarnings = <String>[
        if (visibilityWarning != null) visibilityWarning,
      ];
      final filter = _visibility[instanceId];
      if (filter != null && filter.unsupported.isNotEmpty && workPage) {
        hostWarnings.add('${filter.unsupported.length} 条账号黑名单规则暂不支持，保留原文但未执行');
      }
      if (hostWarnings.isNotEmpty) {
        result['sourceWarning'] = {
          for (final key in ['warning', 'warningKey', 'warningArgs'])
            if (result[key] != null) key: result[key],
        };
        result['hostWarnings'] = hostWarnings
            .map((v) => {...ErrorMessage.capture(v).toJson(), 'fallback': v})
            .toList();
        result['warning'] = [
          result['warning'],
          ...hostWarnings,
        ].whereType<String>().join('\n');
      }
      if (epoch + (operation == 'completeAuth' ? 1 : 0) !=
          _source.accountVersion(instanceId)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      if (guarded) {
        final valid = action != null
            ? action.accepts(result[action.stateKey])
            : form != null || '${result['createdId'] ?? ''}'.isNotEmpty;
        if (result['confirmed'] == true && valid) {
          if (action != null) {
            for (final linked in description!.interactions.where(
              (v) => v.scope == action.scope && v.read == action.read,
            )) {
              _patchInteraction(instanceId, id, linked, result);
            }
          }
          if (form != null) {
            final removed = await _source.interactionJournal.clearIfMatches(
              key!,
              formPending!,
              checkCurrent: checkForm,
            );
            // A stale result must not resurrect an already settled form.
            formSettled = removed;
            checkForm();
            if (!removed || _source.interactionJournal.read(key) != null) {
              throw pendingChangedError();
            }
          } else {
            await _source.interactionJournal.clear(key!);
          }
          checkForm();
          if (epoch != _source.accountVersion(instanceId)) {
            throw const PluginExecutionException(
              '账号已变化，请重新加载',
              code: 'auth_changed',
            );
          }
          if (form != null) {
            _patchConfirmedForm(
              instanceId,
              id,
              description!,
              operation,
              result,
            );
          }
          _source.gallery.didMutate(instanceId, operation);
        } else {
          result['confirmed'] = false;
          final pending = <String, dynamic>{
            ...?(formPending ?? _source.interactionJournal.read(key!)),
            'status': 'unknown',
            'requested': parameters['value'],
            if (result['createdId'] != null) 'createdId': result['createdId'],
            ...formReceipt,
          };
          if (form != null) {
            if (!await _source.interactionJournal.replaceIfMatches(
              key!,
              formPending!,
              pending,
              checkCurrent: checkForm,
            )) {
              throw pendingChangedError();
            }
            formPending = pending;
          } else {
            await _source.interactionJournal.save(key!, pending);
          }
          checkForm();
        }
      } else if (description != null &&
          interactionEpoch == (_interactionEpoch[instanceId] ?? 0) &&
          version == _source.gallery.mutation(instanceId)['version']) {
        var expectedVersion = version;
        for (final interaction in description.interactions.where(
          (v) => v.read == operation,
        )) {
          if (epoch != _source.accountVersion(instanceId)) {
            throw const PluginExecutionException(
              '账号已变化，请重新加载',
              code: 'auth_changed',
            );
          }
          if (interactionEpoch != (_interactionEpoch[instanceId] ?? 0) ||
              expectedVersion !=
                  _source.gallery.mutation(instanceId)['version']) {
            break;
          }
          if (interaction.accepts(result[interaction.stateKey])) {
            final pendingKey = readKeys[interaction]!;
            if (!_source.interactionBusy(instanceId, interaction.scope, id) &&
                _source.interactionJournal.read(pendingKey) != null) {
              await _source.interactionJournal.clear(pendingKey);
              if (epoch != _source.accountVersion(instanceId)) {
                throw const PluginExecutionException(
                  '账号已变化，请重新加载',
                  code: 'auth_changed',
                );
              }
              if (interactionEpoch != (_interactionEpoch[instanceId] ?? 0) ||
                  expectedVersion !=
                      _source.gallery.mutation(instanceId)['version']) {
                break;
              }
              _source.gallery.didMutate(instanceId, interaction.operation);
              expectedVersion = _source.gallery.mutation(instanceId)['version'];
            }
            if (epoch != _source.accountVersion(instanceId)) {
              throw const PluginExecutionException(
                '账号已变化，请重新加载',
                code: 'auth_changed',
              );
            }
            if (interactionEpoch == (_interactionEpoch[instanceId] ?? 0) &&
                !_source.interactionBusy(instanceId, interaction.scope, id)) {
              _patchInteraction(instanceId, id, interaction, result);
            }
          }
        }
      }
      if (epoch + (operation == 'completeAuth' ? 1 : 0) !=
          _source.accountVersion(instanceId)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
      if (form != null) {
        result['_hostAttempt'] = formPending!['_hostAttempt'];
      }
      if (form != null && result['confirmed'] != true) {
        checkForm();
        if (jsonEncode(_source.interactionJournal.read(key!)) !=
            jsonEncode(formPending)) {
          throw pendingChangedError();
        }
        result['_hostPendingFingerprint'] = _formFingerprint(
          key,
          requestContext.bindingKey,
          formPending!,
        );
      }
      return result;
    } catch (error) {
      if (guarded && !formSettled) {
        if (form != null) {
          final expected = formPending!;
          await _source.interactionJournal.replaceIfMatches(
            key!,
            expected,
            error is PluginExecutionException && error.code == 'write_rejected'
                ? null
                : {
                    ...expected,
                    ...formReceipt,
                    'status': 'unknown',
                    'requested': parameters['value'],
                  },
          );
        } else if (error is PluginExecutionException &&
            error.code == 'write_rejected') {
          await _source.interactionJournal.clear(key!);
        } else {
          await _source.interactionJournal.save(key!, {
            ...?_source.interactionJournal.read(key),
            'status': 'unknown',
            'requested': parameters['value'],
          });
        }
      }
      rethrow;
    } finally {
      if (guarded) {
        _activeWrites.remove(lock);
        _interactionEpoch[instanceId] =
            (_interactionEpoch[instanceId] ?? 0) + 1;
        _source.gallery.notifyInteraction();
      }
    }
  }

  // Only a settled journal entry can publish an aliased form's result.
  // Never infer a toggle from the original request or an ambiguous receipt.
  void _patchConfirmedForm(
    String instance,
    String id,
    SourceDescription description,
    String operation,
    Map<String, dynamic> result,
  ) {
    if (id.isEmpty || SourceMutation.canonical(operation) != null) return;
    final effect = SourceMutation.resolve(description, operation);
    if (effect == null || result[effect.field] is! bool) return;
    final patch = {effect.field: result[effect.field]};
    if (effect == SourceMutation.favorite) {
      _source.gallery.patch(WorkRef(instance, id), patch);
    } else {
      _source.gallery.patchEntity(instance, effect.scope, id, patch);
    }
  }

  void _patchInteraction(
    String instance,
    String id,
    SourceInteraction action,
    Map<String, dynamic> result,
  ) {
    if (!action.accepts(result[action.stateKey])) return;
    final patch = {
      action.stateKey: result[action.stateKey],
      if (result['stats'] is Map) 'stats': result['stats'],
      if (action.scope == 'creator' && result['followState'] != null)
        'followState': result['followState'],
    };
    if (action.scope == 'creator') {
      _source.gallery.patchEntity(instance, 'creator', id, patch);
    } else {
      _source.gallery.patch(WorkRef(instance, id), patch);
    }
  }

  _SourceExecutionSnapshot _formSnapshot(String instance) {
    final snapshot = _source._contexts.capture(_source.store.find(instance));
    _checkFormSnapshot(snapshot);
    return snapshot;
  }

  void _checkFormSnapshot(_SourceExecutionSnapshot snapshot) {
    if (_source._cacheDisposal != null) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    if (!snapshot.enabled || !snapshot.pluginEnabled) {
      throw const PluginExecutionException('目标来源已停用', code: 'disabled');
    }
    if (!_source._contexts.canAdvanceCredentials(snapshot)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
  }

  String _formFingerprint(
    String key,
    String binding,
    Map<String, dynamic> pending,
  ) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            key,
            binding,
            {...pending}..remove('_hostFingerprint'),
          ]),
        ),
      )
      .toString();

  List<Object?> _formContract(Map<String, dynamic> action) => [
    action['id'],
    action['operation'] ?? action['id'],
    action['scope'] ?? 'work',
    action['confirmedWrite'] == true,
    action['read'],
    action['confirmOperation'],
    action['accountCredential'] ?? 'userId',
    action['confirmationParameters'] ?? const [],
    action['confirmationHashes'] ?? const [],
    action['parameters'] ?? const {},
    if (action.containsKey('mutation')) action['mutation'],
  ];

  Future<Map<String, dynamic>?> pendingForm(
    String instance,
    String id,
    Map<String, dynamic> action,
  ) async {
    action = jsonMap(jsonDecode(jsonEncode(action)));
    final snapshot = _formSnapshot(instance);
    final key = await _interactionKey(
      instance,
      '${action['accountCredential'] ?? 'userId'}',
      '${action['operation'] ?? action['id']}',
      id,
    );
    _checkFormSnapshot(snapshot);
    final pending = _source.interactionJournal.read(key);
    return pending == null
        ? null
        : {
            ...pending,
            '_hostFingerprint': _formFingerprint(
              key,
              snapshot.bindingKey,
              pending,
            ),
          };
  }

  Future<Map<String, dynamic>> confirmPendingForm(
    String instance,
    String id,
    Map<String, dynamic> action, {
    String? expectedFingerprint,
  }) async {
    action = jsonMap(jsonDecode(jsonEncode(action)));
    final snapshot = _formSnapshot(instance);
    void check() => _checkFormSnapshot(snapshot);

    check();
    final key = await _interactionKey(
      instance,
      '${action['accountCredential'] ?? 'userId'}',
      '${action['operation'] ?? action['id']}',
      id,
    );
    check();
    final pending = _source.interactionJournal.read(key);
    if (pending == null) {
      return {'confirmed': expectedFingerprint == null, 'readPerformed': false};
    }
    if (expectedFingerprint != null &&
        expectedFingerprint !=
            _formFingerprint(key, snapshot.bindingKey, pending)) {
      return {
        'confirmed': false,
        'readPerformed': false,
        'message': '待核对记录已变化，请重新加载',
      };
    }
    if (action['confirmOperation'] is! String) {
      return {'confirmed': false, 'readPerformed': false, 'message': '请在原站核对'};
    }
    final lock = jsonEncode([instance, '${action['scope'] ?? 'work'}', id]);
    if (!_activeWrites.add(lock)) {
      throw const PluginExecutionException('此对象正在处理', code: 'write_busy');
    }
    _interactionEpoch[instance] = (_interactionEpoch[instance] ?? 0) + 1;
    try {
      final description = await _source.descriptionFor(instance);
      check();
      final declared = description.actions
          .where((value) => value['id'] == action['id'])
          .firstOrNull;
      if (declared == null ||
          declared['confirmedWrite'] != true ||
          !description.capabilities.supports('${action['confirmOperation']}') ||
          !const DeepCollectionEquality().equals(
            _formContract(declared),
            _formContract(action),
          )) {
        throw const PluginExecutionException(
          '当前来源不再支持此核对，请重新打开表单',
          code: 'unsupported',
        );
      }
      if (jsonEncode(pending) !=
          jsonEncode(_source.interactionJournal.read(key))) {
        return {
          'confirmed': false,
          'readPerformed': false,
          'message': '待核对记录已变化，请重新加载',
        };
      }
      final result = await _source
          .call(instance, '${action['confirmOperation']}', {
            ...jsonMap(pending['confirmation']),
            'id': id,
            if (pending['createdId'] != null) 'createdId': pending['createdId'],
          });
      check();
      for (final entry in jsonMap(pending['confirmationHashes']).entries) {
        if (result[entry.key] is! String ||
            sha256.convert(utf8.encode('${result[entry.key]}')).toString() !=
                entry.value) {
          result['confirmed'] = false;
        }
      }
      if (jsonEncode(pending) !=
          jsonEncode(_source.interactionJournal.read(key))) {
        return {
          ...result,
          'confirmed': false,
          'readPerformed': true,
          'message': '待核对记录已变化，请重新加载',
        };
      }
      if (result['confirmed'] == true) {
        final removed = await _source.interactionJournal.clearIfMatches(
          key,
          pending,
          checkCurrent: check,
        );
        check();
        if (!removed || _source.interactionJournal.read(key) != null) {
          return {
            ...result,
            'confirmed': false,
            'readPerformed': true,
            'message': '待核对记录已变化，请重新加载',
          };
        }
        _patchConfirmedForm(
          instance,
          id,
          description,
          '${declared['operation'] ?? declared['id']}',
          result,
        );
        _source.gallery.didMutate(
          instance,
          '${action['operation'] ?? action['id']}',
        );
        check();
        final spec = description.visibility;
        if (action['read'] == spec['operation']) {
          _setVisibility(instance, SourceVisibility.fromJson(result));
        }
      }
      return {...result, 'readPerformed': true};
    } finally {
      _activeWrites.remove(lock);
      _interactionEpoch[instance] = (_interactionEpoch[instance] ?? 0) + 1;
      _source.gallery.notifyInteraction();
    }
  }

  final Map<String, SourceVisibility> _visibility = {};
  int _visibilityRevision = 0;

  void _setVisibility(String instance, SourceVisibility visibility) {
    _visibility[instance] = visibility;
    _visibilityRevision++;
  }

  final Map<String, Future<void>> _loadingVisibility = {};
  bool hidden(SourceWork work) =>
      _source.gallery.hidden(work) ||
      (_visibility[work.instanceId]?.hides(work) ?? false);
  Future<void> _loadVisibility(
    String instance,
    Map<String, dynamic> spec,
    PluginCancellation? cancellation,
  ) async {
    if (_visibility.containsKey(instance)) return;
    final account = _source.accountVersion(instance);
    for (final key in (spec['requiresCredentials'] as List? ?? [])) {
      if ((await _source.store.secrets.read(instance, '$key') ?? '').isEmpty) {
        return;
      }
    }
    if (account != _source.accountVersion(instance)) return;
    final cacheKey = '$instance/$account';
    final future = _loadingVisibility.putIfAbsent(
      cacheKey,
      () => _source
          ._executeCall(instance, '${spec['operation']}', {})
          .then((result) {
            if (account == _source.accountVersion(instance)) {
              _setVisibility(instance, SourceVisibility.fromJson(result));
            }
          })
          .whenComplete(() {
            _loadingVisibility.remove(cacheKey);
          }),
    );
    await (cancellation?.wait(future) ?? future);
  }
}
