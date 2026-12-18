import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'creator_library.dart';
import 'plugin_runtime.dart';
import 'source_instance_directory.dart';
import 'source_registry.dart';

class CreatorImportItem {
  CreatorImportItem(this.ref, Map<String, dynamic> creator)
    : creator = jsonMap(jsonDecode(jsonEncode(creator)));
  final CreatorRef ref;
  final Map<String, dynamic> creator;
  factory CreatorImportItem.fromCreator(
    String instanceId,
    Map<String, dynamic> value,
  ) => CreatorImportItem(
    CreatorRef(instanceId, '${value['lookupKey'] ?? value['id'] ?? ''}'),
    value,
  );
}

enum CreatorImportStatus { added, existing, invalid, failed }

class CreatorImportOutcome {
  const CreatorImportOutcome(
    this.item,
    this.status, {
    this.creatorId,
    this.error,
  });
  final CreatorImportItem item;
  final CreatorImportStatus status;
  final String? creatorId;
  final Object? error;
}

class CreatorImportResult {
  CreatorImportResult(Iterable<CreatorImportOutcome> outcomes)
    : outcomes = List.unmodifiable(outcomes);
  final List<CreatorImportOutcome> outcomes;
  int count(CreatorImportStatus status) =>
      outcomes.where((item) => item.status == status).length;
  int get added => count(CreatorImportStatus.added);
  int get existing => count(CreatorImportStatus.existing);
  int get invalid => count(CreatorImportStatus.invalid);
  int get failed => count(CreatorImportStatus.failed);
}

enum CreatorMappingPhase {
  queued,
  matching,
  verifying,
  saving,
  completed,
  missing,
  review,
  partial,
  failed,
  interrupted,
  skipped;

  bool get running => switch (this) {
    queued || matching || verifying || saving => true,
    _ => false,
  };
  bool get needsAttention => switch (this) {
    review || partial || failed || interrupted => true,
    _ => false,
  };
}

enum CreatorMappingIssue {
  background,
  sourceChanged,
  edited,
  access,
  network,
  rateLimit,
}

typedef _ProgressReport =
    void Function(
      CreatorMappingPhase phase, {
      int link,
      int total,
      CreatorMappingIssue? issue,
      String? site,
    });

/// Counts are links inspected in the current record, never network bytes.
typedef CreatorMappingProgress = ({
  CreatorMappingPhase phase,
  CreatorMappingIssue? issue,
  String? site,
  int link,
  int total,
});

class _CreatorRefresh {
  _CreatorRefresh(this.cancellation);
  final PluginCancellation cancellation;
  late final Future<void> future;
}

class CreatorLibraryService extends ChangeNotifier {
  CreatorLibraryService(this.library, this.registry, {DateTime Function()? now})
    : now = now ?? DateTime.now;
  final CreatorLibraryStore library;
  final SourceRegistry registry;
  final DateTime Function() now;
  final Map<String, _CreatorRefresh> _refreshes = {};
  final _admissions = <String, Map<String, dynamic>?>{};
  final _manual = <String>{};
  bool _foreground = false, _draining = false;
  PluginCancellation? _automatic;

  // Only the current batch is retained. Retrying one person replaces their
  // outcome rather than incrementing both the processed and total counts.
  final _progress = <String, CreatorMappingProgress>{};
  Map<String, CreatorMappingProgress> get progress {
    if (_progress.isEmpty) return const {};
    final current = library.items.map((c) => c.id).toSet();
    return Map.unmodifiable({
      for (final e in _progress.entries)
        if (current.contains(e.key)) e.key: e.value,
    });
  }

  CreatorMappingProgress? progressFor(String id) => _progress[id];

  void _begin(String id, CreatorMappingPhase phase) {
    if (!_progress.containsKey(id) &&
        !_progress.values.any((p) => p.phase.running)) {
      _progress.clear();
    }
    _progress[id] = (phase: phase, link: 0, total: 0, issue: null, site: null);
  }

  void _record(
    String id,
    CreatorMappingPhase phase, {
    int link = 0,
    int total = 0,
    CreatorMappingIssue? issue,
    String? site,
  }) {
    if (library.find(id) == null) {
      _progress.remove(id);
    } else {
      _progress[id] = (
        phase: phase,
        link: link,
        total: total,
        issue: issue,
        site: site,
      );
    }
    notifyListeners();
  }

  bool mappingPending(String id) =>
      _admissions.containsKey(id) || _refreshes.containsKey(id);

  void setForeground(bool value) {
    _foreground = value;
    if (value) {
      unawaited(_drainAdmissions());
    } else {
      for (final task in _refreshes.values) {
        task.cancellation.cancel(reason: PluginCancellationReason.background);
      }
    }
  }

  /// Called only for records just committed by an admission operation.
  void mapNewCreator(String id, Map<String, dynamic>? selected) {
    if (mappingPending(id)) return;
    _begin(id, CreatorMappingPhase.queued);
    _admissions[id] = selected;
    notifyListeners();
    unawaited(_drainAdmissions());
  }

  /// Explicit user selection only. Queue one check per existing author and
  /// share the serial admission worker. Never retry a started request on resume.
  void refreshSelected(Iterable<String> ids) {
    final chosen = ids
        .toSet()
        .where((id) => library.find(id) != null && !mappingPending(id))
        .toList();
    if (chosen.isEmpty) return;
    if (!_progress.values.any((p) => p.phase.running) &&
        chosen.any((id) => !_progress.containsKey(id))) {
      _progress.clear();
    }
    for (final id in chosen) {
      _begin(id, CreatorMappingPhase.queued);
      _manual.add(id);
      _admissions[id] = null;
    }
    notifyListeners();
    unawaited(_drainAdmissions());
  }

  Future<void> _drainAdmissions() async {
    if (!_foreground || _draining) return;
    _draining = true;
    try {
      while (_foreground && _admissions.isNotEmpty) {
        final id = _admissions.keys.first;
        final selected = _admissions.remove(id);
        final manual = _manual.remove(id);
        final creator = library.find(id);
        if (creator == null ||
            (!manual && !library.mapNewCreators && selected == null) ||
            _refreshes.containsKey(id) ||
            !manual && creator.checkedAt != null) {
          if (!_refreshes.containsKey(id)) {
            _record(id, CreatorMappingPhase.skipped);
          }
          continue;
        }
        final snapshot = jsonEncode(creator.toJson());
        final context = _sourceContext;
        final token = _automatic = PluginCancellation();
        try {
          await refresh(
            id,
            force: manual,
            selected: selected,
            cancellation: token,
          );
        } catch (_) {
          // Retain a safe status for the next visit. Source errors may contain
          // private request details and are not written into the author record.
          try {
            await library.updateIfUnchanged(
              id,
              snapshot,
              {'mappingAttemptFailed': true},
              undoable: false,
              isCurrent: () =>
                  identical(_automatic, token) &&
                  !_refreshes.containsKey(id) &&
                  context == _sourceContext,
            );
          } catch (error, stack) {
            if (kDebugMode) {
              debugPrint(
                'Could not save author mapping status: ${error.runtimeType}',
              );
              debugPrintStack(stackTrace: stack);
            }
          }
        } finally {
          _automatic = null;
        }
      }
    } finally {
      _draining = false;
    }
  }

  String get _sourceContext => _contextWith();
  String _contextWith({Map<String, String> prior = const {}}) => jsonEncode([
    library.settings['mappingProvider'],
    for (final instance in registry.store.instances)
      if (instance.role == SourcePluginRole.content)
        prior[instance.id] ?? registry.browseSessionContext(instance.id),
  ]);

  LibraryCreator? imported(CreatorRef ref, Map<String, dynamic> creator) {
    final existing = library.forRef(ref);
    if (existing != null) return existing;
    try {
      return library.owner(account(ref.instanceId, creator));
    } on FormatException {
      return null;
    }
  }

  bool canImport(CreatorImportItem item) {
    if (item.ref.instanceId.trim().isEmpty ||
        item.ref.id.trim().isEmpty ||
        item.ref.id.trim() == 'null') {
      return false;
    }
    try {
      final candidate = account(item.ref.instanceId, item.creator);
      return candidate.bound &&
          candidate.creatorId.trim().isNotEmpty &&
          candidate.creatorId.trim() != 'null';
    } on FormatException {
      return false;
    }
  }

  String _importName(CreatorRef ref, Map<String, dynamic> creator) {
    for (final value in [creator['displayName'], creator['name'], ref.id]) {
      final name = '${value ?? ''}'.trim();
      if (name.isNotEmpty) return name;
    }
    throw const FormatException('作者资料不完整');
  }

  Future<CreatorImportResult> importCreators(
    List<CreatorImportItem> items,
  ) async {
    final outcomes = <CreatorImportOutcome?>[for (final _ in items) null];
    final candidates = <(String, CreatorAccount)>[];
    final indices = <int>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final existing = imported(item.ref, item.creator);
      if (existing != null) {
        outcomes[i] = CreatorImportOutcome(
          item,
          CreatorImportStatus.existing,
          creatorId: existing.id,
        );
      } else if (!canImport(item)) {
        outcomes[i] = CreatorImportOutcome(item, CreatorImportStatus.invalid);
      } else {
        indices.add(i);
        final a = account(item.ref.instanceId, item.creator);
        candidates.add((_importName(item.ref, item.creator), a));
      }
    }
    if (candidates.isNotEmpty) {
      try {
        final saved = await library.addAccounts(candidates);
        for (var j = 0; j < indices.length; j++) {
          final i = indices[j];
          outcomes[i] = CreatorImportOutcome(
            items[i],
            saved[j].added
                ? CreatorImportStatus.added
                : CreatorImportStatus.existing,
            creatorId: saved[j].id,
          );
        }
      } catch (error) {
        for (final i in indices) {
          outcomes[i] = CreatorImportOutcome(
            items[i],
            CreatorImportStatus.failed,
            error: error,
          );
        }
      }
    }
    return CreatorImportResult(outcomes.cast<CreatorImportOutcome>());
  }

  Future<List<(SourceInstance, SourceDescription)>> sources({
    PluginCancellation? cancellation,
  }) async {
    final enabled = registry.store.instances
        .where(
          (v) =>
              v.enabled &&
              v.role == SourcePluginRole.content &&
              registry.packages.isEnabled(v.pluginId),
        )
        .toList();
    final candidates = registry.packages.pluginIds.isEmpty
        ? enabled
        : (await SourceInstanceDirectory.resolve(
            enabled,
            registry.packages.inspect,
          )).content;
    final result = <(SourceInstance, SourceDescription)>[];
    for (final instance in candidates) {
      cancellation?.check();
      try {
        final spec = await registry.specification(
          instance.id,
          cancellation: cancellation,
        );
        result.add((instance, spec));
      } catch (error) {
        cancellation?.check();
        if (error is PluginExecutionException && error.code == 'cancelled') {
          rethrow;
        }
      }
    }
    return result;
  }

  CreatorAccount account(
    String instanceId,
    Map<String, dynamic> creator, {
    String origin = 'manual',
    String? url,
  }) {
    final identity = SourceCreatorIdentity.fromJson(
      jsonMap(creator['identity']),
    );
    return CreatorAccount.fromJson({
      'id': creatorUuid(),
      'instanceId': instanceId,
      'creatorId':
          '${identity.verified ? creator['id'] ?? creator['lookupKey'] : creator['lookupKey'] ?? creator['id']}',
      'namespace': identity.verified
          ? identity.namespace
          : 'instance:$instanceId',
      'accountId': identity.verified ? identity.id : '${creator['id']}',
      'verified': identity.verified,
      'name': creator['displayName'] ?? creator['name'] ?? creator['id'],
      'url': url ?? creator['profileUrl'] ?? '',
      'origin': origin,
    });
  }

  Future<String> addFromCreator(
    CreatorRef ref,
    Map<String, dynamic> value,
  ) async {
    final existing = imported(ref, value);
    if (existing != null) return existing.id;
    if (!canImport(CreatorImportItem(ref, value))) {
      throw const FormatException('作者资料不完整');
    }
    final a = account(ref.instanceId, value);
    final owner = library.owner(a);
    if (owner != null) return owner.id;
    return library.addAccount(_importName(ref, value), a);
  }

  Future<CreatorAccount> resolve(
    String instanceId,
    String input, {
    PluginCancellation? cancellation,
  }) async {
    final spec = await registry.specification(
      instanceId,
      cancellation: cancellation,
    );
    if (!spec.capabilities.supports('resolveCreator')) {
      throw const FormatException('此来源不支持从主页解析作者，可从原作者页加入');
    }
    final result = await registry.call(instanceId, 'resolveCreator', {
      'url': input,
    }, cancellation: cancellation);
    final creator = jsonMap(result['creator']);
    if (creator.isEmpty) throw const FormatException('未找到唯一作者，请检查主页链接');
    final identity = SourceCreatorIdentity.fromJson(
      jsonMap(creator['identity']),
    );
    if (!identity.verified) {
      throw const PluginExecutionException('尚未核验作者账号，请登录后重试', code: 'auth');
    }
    return account(instanceId, creator);
  }

  Future<List<Map<String, dynamic>>> searchMapping(
    String query, {
    String? provider,
  }) async {
    final available = await sources();
    final chosen = available
        .where(
          (v) =>
              v.$2.creatorIntegration.discoveryOperation != null &&
              (provider == null || v.$1.id == provider),
        )
        .firstOrNull;
    if (chosen == null) throw const FormatException('请先启用一个支持作者映射的来源');
    final result = await registry.call(
      chosen.$1.id,
      chosen.$2.creatorIntegration.discoveryOperation!,
      {'query': query, 'search': true},
    );
    return jsonMaps(
      result['matches'],
    ).map((v) => {...v, 'provider': chosen.$1.id}).toList();
  }

  Future<void> refresh(
    String id, {
    bool force = false,
    Map<String, dynamic>? selected,
    PluginCancellation? cancellation,
  }) {
    if (force || selected != null) {
      _admissions.remove(id);
      _manual.remove(id);
    }
    final existing = _refreshes[id];
    if (existing != null &&
        !existing.cancellation.isCancelled &&
        selected == null) {
      return existing.future;
    }
    existing?.cancellation.cancel();
    final task = _CreatorRefresh(cancellation ?? PluginCancellation());
    _refreshes[id] = task;
    _begin(id, CreatorMappingPhase.matching);
    void report(
      CreatorMappingPhase phase, {
      int link = 0,
      int total = 0,
      CreatorMappingIssue? issue,
      String? site,
    }) {
      if (identical(_refreshes[id], task)) {
        _record(id, phase, link: link, total: total, issue: issue, site: site);
      }
    }

    task.future =
        _refresh(
              id,
              force: force,
              selected: selected,
              cancellation: task.cancellation,
              currentTask: () => identical(_refreshes[id], task),
              report: report,
            )
            .then<void>(
              (_) {
                if (_progress[id]?.phase.running == true) {
                  report(
                    CreatorMappingPhase.interrupted,
                    issue: CreatorMappingIssue.edited,
                  );
                }
              },
              onError: (Object error, StackTrace stack) {
                report(
                  task.cancellation.isCancelled
                      ? CreatorMappingPhase.interrupted
                      : CreatorMappingPhase.failed,
                  issue:
                      task.cancellation.reason ==
                          PluginCancellationReason.background
                      ? CreatorMappingIssue.background
                      : switch (error) {
                          PluginExecutionException(
                            code: 'auth' || 'permission' || 'forbidden',
                          ) =>
                            CreatorMappingIssue.access,
                          PluginExecutionException(code: 'auth_changed') =>
                            CreatorMappingIssue.sourceChanged,
                          PluginExecutionException(
                            code: 'network' || 'timeout',
                          ) =>
                            CreatorMappingIssue.network,
                          PluginExecutionException(code: 'rate_limit') =>
                            CreatorMappingIssue.rateLimit,
                          _ => null,
                        },
                );
                Error.throwWithStackTrace(error, stack);
              },
            )
            .whenComplete(() {
              if (identical(_refreshes[id], task)) {
                _refreshes.remove(id);
                notifyListeners();
              }
            });
    notifyListeners();
    return task.future;
  }

  Future<void> _refresh(
    String id, {
    required bool force,
    Map<String, dynamic>? selected,
    required PluginCancellation cancellation,
    required bool Function() currentTask,
    required _ProgressReport report,
  }) async {
    cancellation.check();
    final before = library.find(id);
    if (before == null) return;
    final last = DateTime.tryParse(before.checkedAt ?? '');
    if (!force &&
        selected == null &&
        last != null &&
        now().difference(last) < const Duration(hours: 24)) {
      report(CreatorMappingPhase.skipped);
      return;
    }
    final snapshot = jsonEncode(before.toJson());
    final original = {
      for (final instance in registry.store.instances)
        if (instance.role == SourcePluginRole.content)
          instance.id: registry.browseSessionContext(instance.id),
    };
    final baseline = _sourceContext;
    var context = baseline;
    String? providerId;
    final verifiedSites = <String>{};
    bool current() =>
        !cancellation.isCancelled && currentTask() && context == _sourceContext;
    bool obsolete() {
      if (current()) return false;
      // A concurrent feed read can revoke a linked site while discovery or
      // resolution is in flight. Its subscriber may see only a cancellation.
      // Require proof of the exact revoked session and never carry data from
      // that site (or a changed mapping provider) across the boundary.
      final changed = original.keys
          .where((id) => registry.browseSessionContext(id) != original[id])
          .toList();
      final revoked = {
        for (final site in changed)
          if (registry.deniedBrowseSession(site, original[site]!))
            site: original[site]!,
      };
      if (!cancellation.isCancelled &&
          currentTask() &&
          providerId != null &&
          revoked.isNotEmpty &&
          !revoked.containsKey(providerId) &&
          !verifiedSites.any(revoked.containsKey) &&
          _contextWith(prior: revoked) == baseline) {
        context = _sourceContext;
        return false;
      }
      final site = changed.firstOrNull;
      report(
        CreatorMappingPhase.interrupted,
        issue: cancellation.reason == PluginCancellationReason.background
            ? CreatorMappingIssue.background
            : revoked.containsKey(site)
            ? CreatorMappingIssue.access
            : CreatorMappingIssue.sourceChanged,
        site: site == null ? null : registry.store.metadata(site)?.name,
      );
      return true;
    }

    final available = await sources(cancellation: cancellation);
    final preferred =
        selected?['provider'] ?? library.settings['mappingProvider'];
    final provider = available
        .where(
          (v) =>
              v.$2.creatorIntegration.discoveryOperation != null &&
              (preferred == null || preferred == v.$1.id),
        )
        .firstOrNull;
    if (provider == null) throw const FormatException('请先启用一个支持作者映射的来源');
    providerId = provider.$1.id;
    final prior = before.mappings
        .where((m) => m['provider'] == provider.$1.id)
        .firstOrNull;
    final seed =
        before.accounts
            .where((v) => v.id == before.primaryAccount && v.url.isNotEmpty)
            .firstOrNull ??
        before.accounts.where((v) => v.url.isNotEmpty).firstOrNull;
    final result = selected == null
        ? await registry.call(
            provider.$1.id,
            provider.$2.creatorIntegration.discoveryOperation!,
            {
              if (prior != null) 'recordId': prior['recordId'],
              if (prior == null && seed != null) 'url': seed.url,
              if (prior == null && seed == null) 'query': before.name,
            },
            cancellation: cancellation,
          )
        : {
            'matches': [selected],
          };
    cancellation.check();
    if (obsolete()) return;
    final matches = jsonMaps(result['matches']);
    if (matches.length != 1 || matches.single['deleted'] == true) {
      if (jsonEncode(library.find(id)?.toJson()) == snapshot) {
        report(CreatorMappingPhase.saving);
        final saved = await library.updateIfUnchanged(id, snapshot, {
          if (matches.isEmpty) 'checkedAt': now().toUtc().toIso8601String(),
          'mappingAttemptFailed': false,
          'warning': matches.length > 1
              ? '找到多个作者候选，请手动搜索映射并选择'
              : '映射未收录、已删除或无法确认；已有账号保留',
        }, isCurrent: current);
        if (!obsolete() && saved) {
          report(
            matches.length > 1
                ? CreatorMappingPhase.review
                : CreatorMappingPhase.missing,
          );
        }
      }
      return;
    }
    final match = matches.single;
    final accounts = List<CreatorAccount>.from(before.accounts);
    final autoMergeIds = <String>{};
    final mappingOwners = library.items
        .where(
          (c) =>
              c.id != id &&
              c.mappings.any(
                (m) =>
                    m['namespace'] == match['namespace'] &&
                    '${m['recordId']}' == '${match['recordId']}',
              ),
        )
        .toList();
    LibraryCreator? blockedMappingOwner;
    for (final owner in mappingOwners) {
      if (library.canAutoMerge(before, owner)) {
        autoMergeIds.add(owner.id);
      } else {
        blockedMappingOwner ??= owner;
      }
    }
    var warning = blockedMappingOwner == null
        ? null
        : '映射已关联作者「${blockedMappingOwner.name}」，请合并或保留共同账号';
    final failures = <String>[];
    final denied = <String>{};
    final links = jsonMaps(match['links']);
    for (final (index, link) in links.indexed) {
      cancellation.check();
      if (obsolete()) return;
      report(
        CreatorMappingPhase.verifying,
        link: index + 1,
        total: links.length,
      );
      String url;
      try {
        url = publicCreatorUrl('${link['url']}');
      } on FormatException {
        continue;
      }
      if (before.rejected.contains(url)) continue;
      final existing = accounts.where((a) => a.url == url).firstOrNull;
      if (existing != null && link['active'] != true) continue;
      final possible = available
          .where(
            (v) =>
                v.$2.creatorIntegration.resolveOperation != null &&
                v.$2.creatorIntegration.accepts(url),
          )
          .toList();
      CreatorAccount next = CreatorAccount.fromJson({
        'id': existing?.id ?? creatorUuid(),
        'url': url,
        'name': Uri.parse(url).host,
        'origin': 'mapping',
        'status': link['active'] != true
            ? 'inactive'
            : possible.isEmpty
            ? 'external'
            : 'choose_instance',
      });
      final chosen = existing?.bound == true
          ? available.where((v) => v.$1.id == existing!.instanceId).toList()
          : possible;
      if (existing?.bound == true && chosen.isEmpty) continue;
      if (link['active'] == true && chosen.length == 1) {
        final site = chosen.single.$1.id;
        if (denied.contains(site)) continue;
        try {
          final blocked = registry.accountAccessFailure(site);
          if (blocked != null) throw blocked;
          final resolved = await resolve(site, url, cancellation: cancellation);
          if (obsolete()) return;
          final revoked = registry.accountAccessFailure(site);
          if (revoked != null) throw revoked;
          verifiedSites.add(site);
          if (!before.acceptsAutoAccount(resolved.copy({'url': url}))) continue;
          if (existing != null && existing.bound && existing.verified) {
            if (existing.identityKey != resolved.identityKey) {
              accounts[accounts.indexOf(existing)] = existing.copy({
                'status': 'identity_changed',
              });
              warning = '主页当前指向不同账号，已保留原绑定，请处理身份变化';
            } else {
              accounts[accounts.indexOf(existing)] = existing.copy({
                'creatorId': resolved.creatorId,
                'name': resolved.name,
                'previousCreatorIds': {
                  ...existing.previousCreatorIds,
                  if (existing.creatorId != resolved.creatorId)
                    existing.creatorId,
                }.toList(),
                if (existing.status != 'conflict') 'status': 'ready',
              });
            }
            continue;
          }
          final same = accounts
              .where((a) => a.identityKey == resolved.identityKey)
              .firstOrNull;
          if (same != null) continue;
          final owners = library.items
              .where(
                (c) =>
                    c.id != id &&
                    c.accounts.any(
                      (a) => a.identityKey == resolved.identityKey,
                    ),
              )
              .toList();
          var hasBlockingConflict = false;
          for (final owner in owners) {
            final sharedOnOwner = owner.accounts.any(
              (a) => a.identityKey == resolved.identityKey && a.shared,
            );
            if (!sharedOnOwner && library.canAutoMerge(before, owner)) {
              autoMergeIds.add(owner.id);
            } else {
              hasBlockingConflict = true;
            }
          }
          next = resolved.copy({
            'id': existing?.id ?? next.id,
            'url': url,
            'origin': existing?.origin ?? 'mapping',
            'status': hasBlockingConflict || blockedMappingOwner != null
                ? 'conflict'
                : 'ready',
          });
          if (next.status == 'conflict') warning = '存在账号关联冲突，请在站点页处理';
        } catch (error) {
          cancellation.check();
          if (obsolete()) return;
          final access =
              registry.accountAccessFailure(site) != null ||
              error is PluginExecutionException &&
                  const {
                    'auth',
                    'permission',
                    'forbidden',
                  }.contains(error.code);
          if (access) denied.add(site);
          final label = registry.store.metadata(site)?.name ?? '站点';
          // Never persist source exception text or raw addresses in warnings.
          final reason = access
              ? '请核对登录与访问权限'
              : error is PluginExecutionException && error.code == 'rate_limit'
              ? '请求过于频繁 (rate limited)'
              : '未能核对站点';
          failures.add('$label · $reason');
          if (existing != null && existing.bound) continue;
          next = next.copy({
            'instanceId': chosen.single.$1.id,
            'status': access ? 'auth' : 'unverified',
          });
        }
      }
      if (existing != null) {
        accounts[accounts.indexOf(existing)] = next;
      } else {
        accounts.add(next);
      }
    }
    // Remote disappearance is evidence, never a destructive local edit.
    final linkStatusByUrl = <String, bool>{};
    for (final l in links) {
      try {
        final normalized = publicCreatorUrl('${l['url']}');
        linkStatusByUrl[normalized] =
            (linkStatusByUrl[normalized] == true) || l['active'] == true;
      } on FormatException {
        continue;
      }
    }
    for (var i = 0; i < accounts.length; i++) {
      final a = accounts[i];
      if (a.origin != 'mapping') continue;
      final active = linkStatusByUrl[a.url];
      if (active == false) {
        accounts[i] = a.copy({'status': a.bound ? 'stale_link' : 'inactive'});
      } else if (active == null) {
        accounts[i] = a.copy({
          'status': a.bound ? 'stale_link' : 'removed_link',
        });
      }
    }
    // Also absorb any pre-existing duplicate creator sharing a verified bound
    // account with this author (e.g. from an earlier refresh before auto-merge).
    for (final a in accounts) {
      if (!a.bound || !a.verified || a.shared) continue;
      for (final other in library.items) {
        if (other.id == id) continue;
        final matchesOther = other.accounts.any(
          (oa) => oa.identityKey == a.identityKey,
        );
        if (!matchesOther) continue;
        final sharedOnOther = other.accounts.any(
          (oa) => oa.identityKey == a.identityKey && oa.shared,
        );
        if (!sharedOnOther && library.canAutoMerge(before, other)) {
          autoMergeIds.add(other.id);
        }
      }
    }
    cancellation.check();
    if (obsolete()) return;
    if (jsonEncode(library.find(id)?.toJson()) != snapshot) return;
    report(CreatorMappingPhase.saving);
    final saved = await library.updateIfUnchanged(
      id,
      snapshot,
      {
        'accounts': accounts.map((v) => v.toJson()).toList(),
        'aliases': {
          ...before.aliases,
          ...List<String>.from(match['aliases'] as List? ?? []),
        }.toList(),
        'mappings': [
          ...before.mappings.where((m) => m['provider'] != provider.$1.id),
          {...match, 'provider': provider.$1.id},
        ],
        'primaryAccount':
            before.primaryAccount ??
            accounts
                .where((a) => a.bound && a.status == 'ready')
                .firstOrNull
                ?.id,
        if (failures.isEmpty) 'checkedAt': now().toUtc().toIso8601String(),
        'mappingAttemptFailed': failures.isNotEmpty,
        'warning':
            [if (warning != null) warning, ...failures].join('\n').isEmpty
            ? null
            : [if (warning != null) warning, ...failures].join('\n'),
      },
      mergeFromIds: autoMergeIds,
      isCurrent: current,
    );
    if (!obsolete() && saved) {
      final updated = library.find(id);
      final finalAccounts = updated?.accounts ?? accounts;
      final finalWarning = updated?.warning ?? warning;
      final review =
          (failures.isEmpty && finalWarning != null) ||
          finalAccounts.any(
            (a) => const {
              'conflict',
              'identity_changed',
              'choose_instance',
            }.contains(a.status),
          );
      report(
        failures.isNotEmpty
            ? CreatorMappingPhase.partial
            : review
            ? CreatorMappingPhase.review
            : CreatorMappingPhase.completed,
        issue: denied.isEmpty ? null : CreatorMappingIssue.access,
        site: denied.isEmpty
            ? null
            : registry.store.metadata(denied.first)?.name,
      );
    }
  }
}
