part of 'source_registry.dart';

/// Public metadata only. Stored credentials are not proof of a valid session.
enum SourceAccountState { anonymous, partial, configured, needsLogin, verified }

class SourceAccountSummary {
  const SourceAccountSummary({
    this.name = '',
    this.id = '',
    this.state = SourceAccountState.anonymous,
    this.hasSavedFields = false,
    this.avatarUrl,
    this.level,
  });

  final String name, id;
  final SourceAccountState state;
  final bool hasSavedFields;
  final String? avatarUrl;
  final int? level;
  bool get configured =>
      state == SourceAccountState.configured ||
      state == SourceAccountState.verified;
}

Set<String> sourceCredentialKeys(SourceDescription description) {
  final auth = description.auth.data;
  final explicit = auth['credentialKeys'];
  return {
    if (explicit is List) ...explicit.whereType<String>(),
    if (auth['requiredFields'] case final List required)
      ...required.whereType<String>(),
    if (explicit is! List)
      for (final field in description.settings.fields)
        if (field['secret'] == true) '${field['key']}',
  };
}

extension SourceCapabilityState on SourceRegistry {
  /// Local configuration only. Service selection and input review remain
  /// separate, and the upload path checks again before handing off bytes.
  Future<bool> imageServiceConfigured(
    String id,
    SourceImageSearchProvider? provider,
  ) async {
    final instance = store.metadata(id);
    if (instance == null ||
        !instance.enabled ||
        instance.role != SourcePluginRole.imageSearch ||
        !packages.isEnabled(instance.pluginId)) {
      return false;
    }
    final scope = browseSessionContext(id);
    final epoch = packages.activationEpoch(instance.pluginId);
    final revision = store.secrets.revision(id);
    for (final key in provider?.requiredCredentials ?? const <String>[]) {
      if ((await store.secrets.read(id, key))?.trim().isNotEmpty != true) {
        return false;
      }
    }
    return scope == browseSessionContext(id) &&
        epoch == packages.activationEpoch(instance.pluginId) &&
        revision == store.secrets.revision(id);
  }

  /// Called by settings and the personal hub. Only the latter may request
  /// live account info. Never reuse a public identity across a session change.
  Future<SourceAccountSummary> accountSummary(
    String id,
    SourceDescription description, {
    bool refresh = false,
    PluginCancellation? cancellation,
  }) async {
    final scope = browseSessionContext(id);
    final epoch = packages.activationEpoch(store.find(id).pluginId);
    void check() {
      cancellation?.check();
      if (_cacheDisposal != null ||
          scope != browseSessionContext(id) ||
          epoch != packages.activationEpoch(store.find(id).pluginId)) {
        throw const PluginExecutionException(
          'Account changed',
          code: 'auth_changed',
        );
      }
    }

    final auth = description.auth.data;
    final keys = sourceCredentialKeys(
      description,
    ).where(SourceHostBridge.credentialFields.contains).toSet();
    final required =
        (auth['requiredFields'] as List?)?.whereType<String>().toSet() ?? {};
    // Read one consistent credential revision. A same-account renewal may
    // finish during the read, in which case the new revision can be used.
    Future<Map<String, String>> read() async {
      check();
      final revision = store.secrets.revision(id);
      final values = <String, String>{};
      for (final key in {...keys, 'accountName', 'userId', 'uid', 'username'}) {
        final value = (await store.secrets.read(id, key) ?? '').trim();
        check();
        if (value.isNotEmpty) values[key] = value;
      }
      if (revision != store.secrets.revision(id)) return const {};
      return values;
    }

    final initialRevision = store.secrets.revision(id);
    var values = await read();
    if (initialRevision != store.secrets.revision(id)) values = await read();
    check();
    final hasSaved = keys.any(values.containsKey);
    final complete = required.isNotEmpty
        ? required.every(values.containsKey)
        : keys.any(
            (key) =>
                !const {
                  'accountName',
                  'userId',
                  'uid',
                  'username',
                  'expiresAt',
                  'accountTier',
                }.contains(key) &&
                values.containsKey(key),
          );
    final name = values['accountName'] ?? values['username'] ?? '';
    final accountId = values['userId'] ?? values['uid'] ?? '';
    final expired = accountNeedsLogin(id) || accountAccessFailure(id) != null;
    final local = SourceAccountSummary(
      name: expired ? '' : name,
      id: expired ? '' : accountId,
      hasSavedFields: hasSaved,
      state: expired
          ? SourceAccountState.needsLogin
          : complete
          ? SourceAccountState.configured
          : hasSaved
          ? SourceAccountState.partial
          : SourceAccountState.anonymous,
    );
    if (!refresh || expired) return local;
    const op = 'accountInfo';
    if (!description.capabilities.supports(op)) return local;
    try {
      final info = await call(id, op, const {}, cancellation: cancellation);
      check();
      final remoteName = '${info['name'] ?? info['displayName'] ?? ''}'.trim();
      final remoteId = '${info['id'] ?? ''}'.trim();
      final avatar = '${info['avatarUrl'] ?? ''}'.trim();
      final level = info['level'];
      if (remoteId.isEmpty && remoteName.isEmpty) return local;
      return SourceAccountSummary(
        name: remoteName.isEmpty ? name : remoteName,
        id: remoteId.isEmpty ? accountId : remoteId,
        state: SourceAccountState.verified,
        hasSavedFields: hasSaved,
        avatarUrl: avatar.isEmpty ? null : avatar,
        level: level is num && level > 0 ? level.toInt() : null,
      );
    } catch (_) {
      check();
      if (accountNeedsLogin(id)) {
        return SourceAccountSummary(
          state: SourceAccountState.needsLogin,
          hasSavedFields: hasSaved,
        );
      }
      return local;
    }
  }
}
