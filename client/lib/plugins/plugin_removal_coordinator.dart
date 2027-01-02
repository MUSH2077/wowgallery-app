import 'dart:convert';

import 'distribution_policy.dart';
import 'host_bridge.dart';
import 'plugin_packages.dart';
import 'source_auth.dart';
import 'source_downloads.dart';
import 'source_registry.dart';

/// Local-only preview. Do not run describe or trigger package recovery just
/// to render a destructive action (damaged installs must remain removable).
class PluginRemovalPreview {
  PluginRemovalPreview(this.registry, this.queue, this.id)
    : epoch = registry.packages.activationEpoch(id),
      instances = {
        for (final s in registry.store.instances)
          if (s.pluginId == id) s.id: s.name,
      } {
    tasks = _tasks();
  }

  final SourceRegistry registry;
  final SourceDownloadQueue queue;
  final String id;
  final int epoch;
  final Map<String, String> instances;
  late final Set<String> tasks;
  Set<String> _tasks() => {
    for (final item in queue.value)
      if (instances.containsKey(item.ref.work.instanceId) &&
          const {'queued', 'running', 'paused'}.contains(item.status))
        item.id,
  };

  void _check() {
    final current = PluginRemovalPreview(registry, queue, id);
    if (epoch != current.epoch ||
        instances.length != current.instances.length ||
        instances.entries.any((e) => current.instances[e.key] != e.value) ||
        tasks.length != current.tasks.length ||
        !tasks.containsAll(current.tasks)) {
      throw StateError('来源或任务已改变，请重新确认');
    }
  }

  Future<void> remove({bool deleteSettings = false}) async {
    await registry.store.pendingSaves;
    await registry.packages.removePackage(
      id,
      epoch: epoch,
      instances: instances.keys.toList(),
      checkCurrent: _check,
      stop: (ids) async {
        await registry.store.pendingSaves;
        if (registry.store.instances.any(
          (s) => s.pluginId == id && !ids.contains(s.id),
        )) {
          throw StateError('来源已变化，请重试');
        }
        await queue.stopForRemoval(id, ids);
        await _clearAccess(ids);
        registry.messageCatalogs.remove(id);
      },
    );
    // Only purge settings after file removal commits. On failure the
    // retained-source list remains a recovery path without reinstalling.
    if (deleteSettings && instances.isNotEmpty) {
      await _purge(
        instances.keys.toSet(),
        registry.packages.activationEpoch(id),
      );
    }
  }

  void _checkRetained(Set<String> ids, int expectedEpoch) {
    final packages = registry.packages;
    if (packages.activationEpoch(id) != expectedEpoch ||
        packages.pluginIds.contains(id) ||
        packages.isRemoving(id) ||
        packages.bundled.containsKey(id) ||
        DistributionPolicy.baseIds.contains(id)) {
      throw StateError('插件状态已改变，请重新确认');
    }
    for (final key in ids) {
      final item = registry.store.findOrNull(key);
      if (item == null || item.pluginId != id || item.name != instances[key]) {
        throw StateError('来源已改变，请重新确认');
      }
    }
  }

  /// Remove just one saved source, including a retired site with no package.
  Future<void> forget(String instanceId) async {
    final ids = {instanceId};
    await registry.store.pendingSaves;
    _check();
    _checkRetained(ids, epoch);
    await queue.stopForRemoval(id, [instanceId], entirePlugin: false);
    _checkRetained(ids, epoch);
    await _purge(ids, epoch, revoke: true);
  }

  Future<void> _purge(
    Set<String> ids,
    int expectedEpoch, {
    bool revoke = false,
  }) => registry.packages.writePluginState(() async {
    void check() => _checkRetained(ids, expectedEpoch);
    check();
    if (revoke) await _clearAccess(ids.toList());
    for (final instance in ids) {
      check();
      await registry.appearance.removeInstance(instance);
      await registry.bottomBars.removeInstance(instance);
      await registry.tabBars.removeInstance(instance);
      await registry.capabilityPolicies.removeInstance(instance);
    }
    await registry.store.removeInstances(ids, checkCurrent: check);
  });

  Future<void> _clearAccess(List<String> ids) async {
    final store = registry.store;
    final prefs = store.preferences;
    const pending = SourceAuthentication.pendingKey;
    final raw = prefs.getString(pending);
    if (raw != null) {
      Object? session;
      try {
        session = jsonDecode(raw);
      } on FormatException {
        // An unidentifiable return cannot be attributed to this plugin.
      }
      if (session is Map &&
          ids.contains(session['instanceId']) &&
          !await prefs.remove(pending)) {
        throw StateError('登录状态清理失败');
      }
    }
    for (final instance in ids) {
      final current = store.findOrNull(instance);
      if (current != null && current.pluginId != id) {
        throw StateError('来源归属已改变');
      }
      await registry.invalidateAccount(instance);
      await store.secrets.clearInstance(
        instance,
        SourceHostBridge.credentialFields,
      );
    }
  }
}
