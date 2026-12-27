part of 'plugin_packages.dart';

/// A pending removal is durable before any file or credential is touched.
/// Completed receipts retain identity and the version floor, never a grant.
extension PluginRemoval on PluginPackages {
  bool isRemoving(String id) =>
      jsonMap(_activePackages[id])['removing'] is List;
  bool needsRestore(String id) =>
      jsonMap(_activePackages[id])['needsRestore'] == true;
  bool wasDeleted(String id) => jsonMap(_activePackages[id])['deleted'] == true;
  String? installedVersion(String id) =>
      jsonMap(_activePackages[id])['version'] as String?;

  bool isRetired(String id) => DistributionPolicy.retiredSite(
    id,
    installedPublisher(id) ?? bundled[id]?.manifest.publisher,
  );
  bool blocked(String id) => isRemoving(id) || wasDeleted(id) || isRetired(id);
  bool canRemove(String id) =>
      !DistributionPolicy.baseIds.contains(id) &&
      !bundled.containsKey(id) &&
      _activePackages.containsKey(id) &&
      !wasDeleted(id);
  bool canRollback(String id) =>
      !blocked(id) &&
      (jsonMap(_activePackages[id])['previous'] is String ||
          bundled.containsKey(id) &&
              hasInstalled(id) &&
              installedVersion(id) != bundled[id]?.manifest.version);

  Future<void> removePackage(
    String id, {
    required int epoch,
    required List<String> instances,
    required Future<void> Function(List<String>) stop,
    void Function()? checkCurrent,
  }) async {
    if (!RegExp(r'^[a-z][a-z0-9_.-]{0,63}$').hasMatch(id) ||
        !canRemove(id) ||
        !_state.removals.add(id)) {
      throw StateError('此插件无法删除或正在清理');
    }
    try {
      final targets = await writePluginState(() async {
        _checkSnapshot();
        if (epoch != activationEpoch(id) || !canRemove(id)) {
          throw StateError('插件状态已改变，请重新确认');
        }
        checkCurrent?.call();
        final installed = _installed;
        final info = jsonMap(installed[id]);
        final ids = <String>{
          ...?(info['removing'] as List?)?.cast<String>(),
          ...instances,
        }.toList()..sort();
        installed[id] = {...info, 'enabled': false, 'removing': ids};
        await _commit(installed);
        return ids;
      });
      // This can wait for playback, credential queues and file writers. Do
      // not hold the shared activation queue while they drain.
      await stop(List.unmodifiable(targets));
      await writePluginState(() async {
        _checkSnapshot();
        if (!isRemoving(id)) throw StateError('插件状态已改变');
        final installed = _installed;
        final info = jsonMap(installed[id]);
        final receipt = _deletionReceipt(info);
        await _removeFiles(id, installed);
        installed[id] = receipt;
        await _commit(installed);
        updateFailures.remove(id);
        pendingBundled.remove(id);
      });
    } finally {
      _state.removals.remove(id);
    }
  }

  Map<String, dynamic> _deletionReceipt(Map<String, dynamic> info) {
    final current = info['version'] as String?;
    final previous = info['previousVersion'] as String?;
    final higher =
        previous != null &&
        (current == null || Version.parse(previous) > Version.parse(current));
    final version = higher ? previous : current;
    return {
      'deleted': true,
      'enabled': false,
      'previousOwner': _owner(info),
      if (info['role'] != null) 'role': info['role'],
      'publisherKey': info['publisherKey'],
      if (version != null) ...{
        'version': version,
        'packageSha256': _archiveFor(info, version, previous: higher),
      },
    };
  }

  // Only the host's immutable installation layout is eligible. Refuse links,
  // foreign references and unexpected files. Never follow paths from a receipt.
  Future<void> _removeFiles(String id, Map<String, dynamic> installed) async {
    for (final other in installed.entries.where((e) => e.key != id)) {
      final info = jsonMap(other.value);
      for (final path in [
        info['path'],
        info['previous'],
        jsonMap(info['publisherRecovery'])['path'],
      ]) {
        if (path is String && path.startsWith('$id/')) {
          throw StateError('其他安装仍在使用此目录');
        }
      }
    }
    Future<FileSystemEntityType> type(String path) =>
        FileSystemEntity.type(path, followLinks: false);
    final folder = Directory('${root.path}/$id');
    if (await type(root.path) == FileSystemEntityType.notFound) return;
    if (await type(root.path) != FileSystemEntityType.directory) {
      throw StateError('插件根目录无效');
    }
    if (await type(folder.path) == FileSystemEntityType.notFound) return;
    if (await type(folder.path) != FileSystemEntityType.directory) {
      throw StateError('插件目录无效');
    }
    final files = <File>[], versions = <Directory>[];
    await for (final version in folder.list(followLinks: false)) {
      if (version is! Directory ||
          !RegExp(r'^\d+\.\d+\.\d+-\d+$').hasMatch(
            version.uri.pathSegments.where((s) => s.isNotEmpty).last,
          )) {
        throw StateError('插件目录中有无法确认归属的内容');
      }
      versions.add(version);
      await for (final child in version.list(followLinks: false)) {
        if (child is! File ||
            !const {
              'main.dart',
              'index.js',
              'manifest.json',
            }.contains(child.uri.pathSegments.last)) {
          throw StateError('安装目录中有无法确认归属的内容');
        }
        files.add(child);
      }
    }
    for (final file in files) {
      if (await type(file.parent.path) != FileSystemEntityType.directory ||
          await type(folder.path) != FileSystemEntityType.directory) {
        throw StateError('插件目录已变化');
      }
      await file.delete();
    }
    for (final version in versions) {
      await version.delete();
    }
    await folder.delete();
  }
}
