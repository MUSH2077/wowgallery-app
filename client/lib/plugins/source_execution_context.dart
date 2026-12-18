part of 'source_registry.dart';

/// Live host state used to capture source authorization without reading secrets.
abstract interface class _SourceContextAccess {
  SourceStore get store;
  PluginPackages get packages;
  String Function()? get uiLocale;
  int accountVersion(String id);
}

/// Immutable identity and authorization state; navigation does not participate.
class _SourceExecutionSnapshot {
  _SourceExecutionSnapshot({
    required this.instanceId,
    required this.pluginId,
    required this.role,
    required this.enabled,
    required this.pluginEnabled,
    required this.account,
    required this.activation,
    required this.configuration,
    required this.credentials,
    required this.proxy,
  });
  final String instanceId, pluginId, activation, configuration, proxy;
  final SourcePluginRole role;
  final bool enabled, pluginEnabled;
  final int account, credentials;

  // A guarded plugin call advances its own credential revision after writes.
  // Other identity and connection fields must remain fixed throughout it.
  String get bindingKey => jsonEncode([
    instanceId,
    pluginId,
    enabled,
    pluginEnabled,
    account,
    activation,
    configuration,
    proxy,
    if (role != SourcePluginRole.content) role.name,
  ]);
  String get mediaKey => jsonEncode([bindingKey, credentials]);
}

/// Shared capture and comparison vocabulary for guarded source operations.
class _SourceExecutionContexts {
  _SourceExecutionContexts(this._source);
  final _SourceContextAccess _source;
  final _packageFingerprints = Expando<String>();
  final _credentialWrites = <String, ({String binding, int first, int last})>{};

  void invalidate(String id) => _credentialWrites.remove(id);

  // Record only a bridge write that passed the executor's revision checks.
  // A direct/external secret change breaks the contiguous trusted range.
  void didWriteCredentials(SourceInstance instance, int previousRevision) {
    final current = capture(instance);
    if (current.credentials != previousRevision + 1) return;
    final previous = _credentialWrites[instance.id];
    _credentialWrites[instance.id] = (
      binding: current.bindingKey,
      first:
          previous?.binding == current.bindingKey &&
              previous?.last == previousRevision
          ? previous!.first
          : previousRevision,
      last: current.credentials,
    );
  }

  SourceInstance? _find(String id) => _source.store.executionInstanceOrNull(id);

  // Media reads require the same live binding as store.find, but must not
  // traverse every saved page and search history on each authorization check.
  SourceInstance requireInstance(String id) =>
      _find(id) ?? (throw StateError('No element'));

  // Invalidation also runs for disabled or already removed instances.
  String invalidationContext(String id) {
    final instance = _find(id);
    return instance == null
        ? jsonEncode([
            id,
            _source.accountVersion(id),
            _source.store.secrets.revision(id),
            SystemProxyManager.instance.contextKey,
          ])
        : capture(instance).mediaKey;
  }

  _SourceExecutionSnapshot capture(SourceInstance instance) =>
      _SourceExecutionSnapshot(
        instanceId: instance.id,
        pluginId: instance.pluginId,
        role: instance.role,
        enabled: instance.enabled,
        pluginEnabled: _source.packages.isEnabled(instance.pluginId),
        account: _source.accountVersion(instance.id),
        activation: _source.packages.activationContext(instance.pluginId),
        configuration: jsonEncode(instance.config),
        credentials: _source.store.secrets.revision(instance.id),
        proxy: SystemProxyManager.instance.contextKey,
      );

  bool isCurrent(
    _SourceExecutionSnapshot snapshot, {
    bool includeCredentials = true,
  }) {
    final instance = _find(snapshot.instanceId);
    if (instance == null) return false;
    final current = capture(instance);
    return current.enabled &&
        current.pluginEnabled &&
        current.bindingKey == snapshot.bindingKey &&
        (!includeCredentials || current.credentials == snapshot.credentials);
  }

  bool canAdvanceCredentials(_SourceExecutionSnapshot snapshot) {
    if (!isCurrent(snapshot, includeCredentials: false)) return false;
    final revision = _source.store.secrets.revision(snapshot.instanceId);
    if (revision == snapshot.credentials) return true;
    final writes = _credentialWrites[snapshot.instanceId];
    return writes != null &&
        writes.binding == snapshot.bindingKey &&
        snapshot.credentials >= writes.first &&
        revision == writes.last;
  }

  void checkInstanceSnapshot(SourceInstance instance) {
    final current = _find(instance.id);
    if (current == null ||
        current.pluginId != instance.pluginId ||
        current.role != instance.role ||
        current.enabled != instance.enabled ||
        jsonEncode(current.config) != jsonEncode(instance.config)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
  }

  String executionContext(String id, SourcePackage source) {
    final current = _find(id);
    if (current == null) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    SourceInstanceDirectory.requireBinding(source.manifest, current);
    final snapshot = capture(current);
    if (!snapshot.enabled || !snapshot.pluginEnabled) {
      throw const PluginExecutionException('此来源已禁用', code: 'disabled');
    }
    final fingerprint = _packageFingerprints[source] ??= sha256
        .convert(
          utf8.encode(jsonEncode([source.manifest.toJson(), source.source])),
        )
        .toString();
    return jsonEncode([snapshot.bindingKey, fingerprint]);
  }

  String specificationContext(String id, SourcePackage source) => jsonEncode([
    executionContext(id, source),
    _source.store.secrets.revision(id),
    _source.uiLocale?.call(),
  ]);
}
