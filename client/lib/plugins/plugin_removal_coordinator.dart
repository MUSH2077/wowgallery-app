import 'dart:convert';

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

  Future<void> remove() async {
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
        registry.messageCatalogs.remove(id);
      },
    );
  }
}
