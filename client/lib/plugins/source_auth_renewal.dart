part of 'source_registry.dart';

/// Existing guarded operations used by shared account renewal.
abstract interface class _SourceAuthAccess {
  SourceStore get store;
  int accountVersion(String id);
  Future<Map<String, dynamic>> _call(
    SourceInstance instance,
    SourcePackage source,
    String operation,
    Map<String, dynamic> parameters, {
    required bool authRenewal,
  });
  Future<void> invalidateAccount(String id, {int? expectedAccount});
}

/// Owns shared renewal futures and verified in-memory identities per instance.
class _SourceAuthRenewal {
  _SourceAuthRenewal(this._source);
  final _SourceAuthAccess _source;
  final _refreshing = <String, Future<void>>{};
  final _verifiedIdentities = <String, Map<String, String>>{};

  String? identity(String id, String field) => _verifiedIdentities[id]?[field];
  void remember(String id, String field, String value) =>
      (_verifiedIdentities[id] ??= {})[field] = value;
  void forgetIdentity(String id) => _verifiedIdentities.remove(id);

  Future<void> refresh(
    SourceInstance instance,
    SourcePackage source,
    String operation,
    Map<String, dynamic> auth,
  ) {
    SourceInstanceDirectory.requireBinding(source.manifest, instance);
    SourceInstanceDirectory.requireOperation(instance.role, operation);
    SourceInstanceDirectory.requireAuthDelegates(instance.role, auth);
    return _refreshing.putIfAbsent(
      instance.id,
      () =>
          () async {
            final epoch = _source.accountVersion(instance.id);
            final field = '${auth['identityCredential'] ?? 'userId'}';
            final before =
                identity(instance.id, field) ??
                await _source.store.secrets.read(instance.id, field);
            void checkAccount() {
              if (epoch != _source.accountVersion(instance.id)) {
                throw const PluginExecutionException(
                  '账号已变化，请重新加载',
                  code: 'auth_changed',
                );
              }
            }

            checkAccount();
            await _source._call(
              instance,
              source,
              operation,
              {},
              authRenewal: true,
            );
            checkAccount();
            final identityOperation = auth['identityOperation'];
            final after =
                identityOperation is String && identityOperation.isNotEmpty
                ? (await _source._call(
                    instance,
                    source,
                    identityOperation,
                    {},
                    authRenewal: true,
                  ))['id']
                : await _source.store.secrets.read(instance.id, field);
            checkAccount();
            if (before == null || before.isEmpty || after != before) {
              await _source.invalidateAccount(
                instance.id,
                expectedAccount: epoch,
              );
              throw const PluginExecutionException(
                '账号已变化，请重新加载',
                code: 'auth_changed',
              );
            }
          }().whenComplete(() {
            _refreshing.remove(instance.id);
          }),
    );
  }
}
