import 'package:flutter/services.dart';
import 'source_identity_icon.dart';
import 'source_switcher.dart';
import 'settings_location.dart';
import '../../core/error_message.dart';
import '../../core/host_strings.dart';
import '../../core/localization.dart';
import 'settings_template.dart';
import 'dart:async';
import 'package:go_router/go_router.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../plugins/plugin_packages.dart';
import '../../plugins/plugin_removal_coordinator.dart';
import '../../plugins/distribution_policy.dart';
import '../../plugins/plugin_repositories.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/plugin_updates.dart';
import '../../core/design_tokens.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_toast.dart';
import 'source_widgets.dart';
import 'source_branding.dart';

part 'local_plugin_install.dart';

// Activation can outlive the settings route. Clear persistent state even
// when the route is gone, and refresh only the still-live provider scope.
final _afterActivationProvider = Provider((ref) {
  return (SourceRegistry registry, PluginRepositories repositories) async {
    try {
      await repositories.invalidateUpdates();
    } finally {
      if (ref.mounted) {
        registry.invalidateMedia();
        ref.invalidate(sourceBrandingProvider);
        ref.invalidate(sourceDescriptionProvider);
        ref.invalidate(pluginUpdatesProvider);
      }
    }
  };
});

class PluginManager extends ConsumerStatefulWidget {
  const PluginManager({super.key});
  @override
  ConsumerState<PluginManager> createState() => _PluginManagerState();
}

class _PluginManagerState extends ConsumerState<PluginManager> {
  SourceRegistry? _registry;
  PluginRepositories? _repositories;
  final Map<String, PluginRepositoryIndex> _indices = {};
  final Map<String, String> _errors = {};
  bool _busy = false;
  String? _message;
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final registry = await ref.read(sourceRegistryProvider.future);
    if (!mounted) return;
    setState(() => _registry = registry);
    _repositories = PluginRepositories(registry.packages, registry.bridge.http);
    await _run(() async {
      if (!_repositories!.autoCheck) return;
      for (final url in _repositories!.urls) {
        try {
          await _fetch(url, promptTrust: false);
        } catch (_) {
          if (mounted) {
            setState(
              () => _errors[url] = ht('hRepositoryUnavailableCheckAgain94'),
            );
          }
        }
      }
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(
          () => _message = error is FormatException
              ? error.message
              : sourceError(error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String message, {String? action}) async =>
      mounted &&
      await showWowConfirmDialog(
        context: context,
        title: title,
        message: message,
        confirmLabel: action ?? ht('hTrustAndContinue554'),
        selectableMessage: true,
      );
  Future<void> _trust(PluginRepositoryIndex index) async {
    if (_registry!.packages.trusts(index.publisher, index.publicKey)) return;
    if (!await _confirm(
      ht('hTrustPluginPublisher555'),
      ht('hPublisherKeyFingerprintPluginsCanUseApproved193', [
        index.publisher,
        PluginPackages.fingerprint(index.publicKey),
      ]),
    )) {
      throw FormatException(ht('hPublisherNotTrustedYet429'));
    }
    await _registry!.packages.trust(index.publisher, index.publicKey);
  }

  Future<void> _fetch(
    String url, {
    bool add = false,
    bool promptTrust = true,
  }) async {
    final index = await _repositories!.fetch(url);
    if (!promptTrust &&
        !_registry!.packages.trusts(index.publisher, index.publicKey)) {
      return;
    }
    if (!mounted) return;
    if (add && url == PluginRepositories.official) {
      // The enable dialog names the pinned publisher before the first request.
      await _registry!.packages.trust(index.publisher, index.publicKey);
    } else {
      await _trust(index);
    }
    if (add) {
      await _repositories!.add(url, index);
      ref.invalidate(pluginUpdatesProvider);
    }
    if (mounted) {
      setState(() {
        _indices[url] = index;
        _errors.remove(url);
      });
    }
  }

  Future<void> _add() async {
    Map<String, dynamic> form() => {
      'label': ht('hAddPluginRepository481'),
      'fields': [
        {'key': 'url', 'label': ht('hSignedIndexUrl376'), 'required': true},
      ],
    };
    final values = await showSettingsFormSheet(
      context: context,
      title: ht('hAddPluginRepository481'),
      fields: jsonMaps(form()['fields']),
      submitLabel: ht('hLoadRepository187'),
      present: form,
    );
    if (values == null) return;
    final url = (values['url'] ?? '').trim();
    if (url == PluginRepositories.official) return _enableOfficial();
    if (url.isEmpty || url == PluginRepositories.legacyOfficial) {
      throw FormatException(ht('hRepositoryUntrusted'));
    }
    if (await _confirm(
      ht('hContactCustom'),
      url,
      action: ht('hVisitRepository'),
    )) {
      await _fetch(url, add: true);
    }
  }

  Future<void> _enableOfficial() async {
    final message = [
      ht('hOfficialContact'),
      PluginRepositories.official,
      ht('hRepoKey'),
      DistributionPolicy.fingerprints[DistributionPolicy.sites]!,
    ].join('\n\n');
    if (await _confirm(
      ht('hEnableOfficial'),
      message,
      action: ht('hConfirmRepository'),
    )) {
      await _fetch(PluginRepositories.official, add: true);
    }
  }

  Future<void> _remove(String url) async {
    if (!await _confirm(
      ht('hRemoveRepository'),
      ht('hKeepInstalled'),
      action: ht('hRemoveRepository'),
    )) {
      return;
    }
    await _repositories!.remove(url);
    _indices.remove(url);
    _errors.remove(url);
    ref.invalidate(pluginUpdatesProvider);
  }

  Future<void> _revoke(String publisher) async {
    if (!await _confirm(
      ht('hDisablePublisher'),
      '$publisher\n\n${ht('hDisablePublisherInfo')}',
      action: ht('hDisablePublisher'),
    )) {
      return;
    }
    final packages = _registry!.packages;
    final ids = packages.pluginIds
        .where((id) => packages.installedPublisher(id) == publisher)
        .toList();
    await packages.revokePublisher(publisher);
    _registry!.invalidateMedia();
    _indices.removeWhere((_, index) => index.publisher == publisher);
    await _repositories!.invalidateUpdates();
    ref.invalidate(pluginUpdatesProvider);
    ref.invalidate(sourceBrandingProvider);
    ref.invalidate(sourceDescriptionProvider);
    for (final id in ids) {
      await (await ref.read(sourceDownloadsProvider.future)).pausePlugin(id);
    }
  }

  Future<void> _restorePublisher(String id) async {
    final packages = _registry!.packages;
    final afterActivation = ref.read(_afterActivationProvider);
    final restored = await packages.restorePreviousPublisher(
      id,
      confirm: (target) => _confirm(
        ht('hRestorePublisher'),
        [
          '${target.nameFor(uiLocaleCode(HostStrings.locale))} · ${target.version}',
          '${packages.installedPublisher(id)} → ${target.publisher}',
          ht('hRestoreLocalPackage'),
          if (target.permissions.isNotEmpty) ht('hAllowedPermissions'),
          ...target.permissions,
          if (target.domains.isNotEmpty) ht('hAllowedDomains'),
          ...target.domains,
        ].join('\n'),
        action: ht('hRestoreVersion'),
      ),
    );
    if (restored) await afterActivation(_registry!, _repositories!);
  }

  Future<void> _install(
    String url,
    PluginRepositoryIndex index,
    Map<String, dynamic> item,
  ) async {
    final afterActivation = ref.read(_afterActivationProvider);
    final attempt = _repositories!.prepareInstall(url, index, item);
    try {
      await attempt(false);
    } on PluginPermissionRequired catch (error) {
      final permissions = error.permissions.where(
        (p) => !p.startsWith('publisher:') && !p.startsWith('domain:'),
      );
      if (!await _confirm(
        ht('hReviewPluginAccess'),
        [
          "${item['name']} · ${item['version']}",
          index.publisher,
          if (_registry!.packages.canTransfer(
            item['id'] as String,
            index.publisher,
          ))
            ht('hChangePublisher'),
          if (error.recoveryUnavailable) ht('hPublisherRecoveryUnavailable'),
          if (permissions.isNotEmpty) ht('hAllowedPermissions'),
          ...permissions,
          if (error.permissions.any((p) => p.startsWith('domain:')))
            ht('hAllowedDomains'),
          ...error.permissions
              .where((p) => p.startsWith('domain:'))
              .map((p) => p.substring(7)),
        ].join('\n'),
        action: ht('hAcceptPlugin'),
      )) {
        return;
      }
      await attempt(true);
    }
    await afterActivation(_registry!, _repositories!);
    if (mounted) {
      showWowToast(
        context,
        _registry!.packages.needsRestore(item['id'] as String)
            ? (HostStrings.locale.languageCode == 'zh'
                  ? '已重新安装，请确认设置后启用'
                  : 'Reinstalled. Review settings before enabling.')
            : ht('hPluginInstalledNewRequestsUseTheUpdated102'),
        tone: WowToastTone.success,
      );
    }
  }

  Future<void> _installBundled(String id) async {
    final package = _registry!.packages.pendingBundled[id];
    if (package == null) return;
    final current = await _registry!.packages.active(id);
    if (current != null &&
        Version.parse(current.manifest.version) >=
            Version.parse(
              SourcePackage.decode(package.bytes).manifest.version,
            )) {
      _registry!.packages.pendingBundled.remove(id);
      return;
    }
    try {
      await _registry!.packages.install(package);
    } on PluginPermissionRequired catch (error) {
      if (!await _confirm(
        ht('hBundledPluginUpdatesRequireNewAccessScopes356'),
        error.permissions.join('\n'),
      )) {
        return;
      }
      await _registry!.packages.install(package, allowNewPermissions: true);
    }
    _registry!.packages.pendingBundled.remove(id);
    _registry!.packages.updateFailures.remove(id);
    _registry!.invalidateMedia();
    ref.invalidate(sourceBrandingProvider);
    ref.invalidate(sourceDescriptionProvider);
    if (mounted) {
      showWowToast(
        context,
        ht('hBundledPluginsUpdated357'),
        tone: WowToastTone.success,
      );
    }
  }

  Future<void> _disable(String id, bool enabled) async {
    final registry = _registry!;
    final packages = registry.packages;
    if (enabled && packages.needsRestore(id)) {
      final epoch = packages.activationEpoch(id);
      final package = await packages.inspect(id);
      if (!mounted) return;
      if (package == null) throw StateError('无法验证插件');
      final role = package.manifest.role;
      List<(String, String)> matching() => [
        for (final item in registry.store.instances)
          if (item.pluginId == id && item.role == role) (item.id, item.name),
      ];
      final retained = matching();
      final zh = HostStrings.locale.languageCode == 'zh';
      if (retained.isNotEmpty &&
          !await _confirm(
            zh ? '沿用原来的来源设置？' : 'Reuse saved source settings?',
            [
              retained.map((v) => v.$2).join(zh ? '、' : ', '),
              zh
                  ? '启用后将沿用这些来源的普通设置。需要重新登录，已暂停的下载不会自动恢复。'
                  : 'Enabling restores these settings. Sign in again to use your account. Downloads stay paused.',
            ].join('\n\n'),
            action: zh ? '沿用并启用' : 'Reuse and enable',
          )) {
        return;
      }
      if (!mounted) return;
      await packages.setEnabled(
        id,
        true,
        restoreEpoch: epoch,
        checkSources: () {
          final current = matching();
          if (current.length != retained.length ||
              !retained.every(current.contains)) {
            throw StateError('来源已变化，请重新确认');
          }
        },
      );
    } else {
      await packages.setEnabled(id, enabled);
    }
    if (!enabled) {
      await (await ref.read(sourceDownloadsProvider.future)).pausePlugin(id);
    }
    _registry!.invalidateMedia();
    ref.invalidate(sourceBrandingProvider);
  }

  Future<void> _removePackage(String id, PluginManifest? manifest) async {
    final registry = _registry!;
    final packages = registry.packages;
    final repositories = _repositories!;
    final refresh = ref.read(_afterActivationProvider);
    final downloads = await ref.read(sourceDownloadsProvider.future);
    if (!mounted || !packages.canRemove(id)) return;
    final preview = PluginRemovalPreview(registry, downloads, id);
    final zh = HostStrings.locale.languageCode == 'zh';
    final label = manifest?.nameFor(uiLocaleCode(HostStrings.locale)) ?? id;
    final names = preview.instances.values.join(zh ? '、' : ', ');
    final count = preview.instances.length;
    final tasks = preview.tasks.length;
    final retry = packages.isRemoving(id);
    final details = [
      [
        id,
        packages.installedVersion(id),
        packages.installedPublisher(id),
      ].whereType<String>().join(' · '),
      zh
          ? '$count 个来源，$tasks 个未完成的下载'
          : '$count sources, $tasks unfinished downloads',
      if (names.isNotEmpty) names,
      zh
          ? '暂停下载，移除本机插件及回退版本，清除本机登录信息和插件授权。保留收藏、历史记录和下载文件。'
          : 'Downloads will pause. Removes the plugin, rollback copies, local sign-in and permissions. Favorites, history and downloaded files stay.',
    ].join('\n\n');
    var deleteSettings = false;
    if (!await showWowConfirmDialog(
          context: context,
          destructive: true,
          title: zh ? '删除插件「$label」？' : 'Delete $label?',
          confirmLabel: retry
              ? (zh ? '重试清理' : 'Retry cleanup')
              : (zh ? '删除插件' : 'Delete plugin'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(details),
              if (count > 0)
                StatefulBuilder(
                  builder: (context, update) => CheckboxListTile(
                    key: ValueKey('plugin-delete-settings:$id'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      zh
                          ? '同时删除这 $count 个来源及其配置'
                          : 'Also delete saved sources ($count) and settings',
                    ),
                    subtitle: Text(
                      zh
                          ? '默认保留。删除后重新安装也无法恢复这些配置。'
                          : 'Kept by default. Reinstalling cannot restore deleted settings.',
                    ),
                    value: deleteSettings,
                    onChanged: (v) => update(() => deleteSettings = v == true),
                  ),
                ),
            ],
          ),
        ) ||
        !mounted) {
      return;
    }
    try {
      await preview.remove(deleteSettings: deleteSettings);
    } finally {
      await refresh(registry, repositories);
    }
    if (mounted) {
      showWowToast(
        context,
        zh ? '已删除插件' : 'Plugin deleted',
        tone: WowToastTone.success,
      );
    }
  }

  Future<void> _forgetSource(String pluginId, String instanceId) async {
    final registry = _registry!;
    final refresh = ref.read(_afterActivationProvider);
    final repos = _repositories!;
    final queue = await ref.read(sourceDownloadsProvider.future);
    if (!mounted) return;
    final preview = PluginRemovalPreview(registry, queue, pluginId);
    final name = preview.instances[instanceId];
    if (name == null) return;
    final zh = HostStrings.locale.languageCode == 'zh';
    if (!await showWowConfirmDialog(
          context: context,
          destructive: true,
          title: zh ? '删除来源「$name」及配置？' : 'Delete $name and its settings?',
          message: zh
              ? '仅删除此来源的配置、登录信息、外观和权限设置，并暂停其下载。保留收藏、历史记录和下载文件。此操作无法撤销。'
              : 'Remove only this source, sign-in, appearance and permission settings. Its downloads pause. Favorites, history and downloaded files stay. This cannot be undone.',
          confirmLabel: zh ? '删除来源及配置' : 'Delete source and settings',
        ) ||
        !mounted) {
      return;
    }
    try {
      await preview.forget(instanceId);
    } finally {
      await refresh(registry, repos);
    }
    if (mounted) {
      showWowToast(
        context,
        zh ? '已删除来源及配置' : 'Source and settings deleted',
        tone: WowToastTone.success,
      );
    }
  }

  Future<void> _showPluginActions(
    BuildContext context,
    String id,
    PluginManifest? manifest,
  ) async {
    final tokens = WowDesignTokens.of(context);
    final packages = _registry!.packages;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final blocked = packages.blocked(id);
    final publisher = packages.installedPublisher(id);
    final canRevoke =
        publisher != null &&
        publisher != DistributionPolicy.base &&
        publisher != DistributionPolicy.legacy;
    final hasBundledUpdate = _registry!.packages.pendingBundled.containsKey(id);
    final hasRecovery = _registry!.packages.hasPublisherRecovery(id);
    final selected = await showWowActionSheet<String>(
      context: context,
      builder: (sheet) => WowActionSheet(
        title: manifest?.nameFor(uiLocaleCode(HostStrings.locale)) ?? id,
        sections: [
          if (!blocked &&
              (hasBundledUpdate || hasRecovery || packages.canRollback(id)))
            WowActionSection(
              children: [
                if (hasBundledUpdate)
                  ListTile(
                    leading: const Icon(Icons.system_update_alt_rounded),
                    title: Text(ht('hUpdateBundledPlugins218')),
                    onTap: () => Navigator.pop(sheet, 'update'),
                  ),
                if (hasRecovery)
                  ListTile(
                    leading: const Icon(Icons.restore_rounded),
                    title: Text(ht('hRestorePublisher')),
                    onTap: () => Navigator.pop(sheet, 'restorePublisher'),
                  )
                else if (packages.canRollback(id))
                  ListTile(
                    leading: const Icon(Icons.history_rounded),
                    title: Text(ht('hRollBackToPreviousVersion253')),
                    onTap: () => Navigator.pop(sheet, 'rollback'),
                  ),
              ],
            ),
          if (canRevoke || packages.canRemove(id))
            WowActionSection(
              destructive: true,
              children: [
                if (canRevoke)
                  ListTile(
                    leading: Icon(Icons.block_rounded, color: tokens.danger),
                    title: Text(
                      ht('hDisablePublisher'),
                      style: TextStyle(color: tokens.danger),
                    ),
                    onTap: () => Navigator.pop(sheet, 'revoke'),
                  ),
                if (packages.canRemove(id))
                  ListTile(
                    key: ValueKey('plugin-delete:$id'),
                    leading: Icon(Icons.delete_outline, color: tokens.danger),
                    title: Text(
                      packages.isRemoving(id)
                          ? (isZh ? '重试清理' : 'Retry cleanup')
                          : (isZh ? '删除插件' : 'Delete plugin'),
                      style: TextStyle(color: tokens.danger),
                    ),
                    onTap: () => Navigator.pop(sheet, 'uninstall'),
                  ),
              ],
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    await _run(() async {
      if (selected == 'restorePublisher') {
        return _restorePublisher(id);
      }
      if (selected == 'revoke') {
        await _revoke(_registry!.packages.installedPublisher(id)!);
      } else if (selected == 'update') {
        await _installBundled(id);
      } else if (selected == 'rollback') {
        final afterActivation = ref.read(_afterActivationProvider);
        await _registry!.packages.rollback(id);
        return afterActivation(_registry!, _repositories!);
      } else if (selected == 'uninstall') {
        return _removePackage(id, manifest);
      } else {
        return;
      }
      _registry!.invalidateMedia();
      ref.invalidate(sourceBrandingProvider);
    });
  }

  Future<void> _showRepositoryActions(BuildContext context, String url) async {
    final tokens = WowDesignTokens.of(context);
    final index = _indices[url];
    final selected = await showWowActionSheet<String>(
      context: context,
      builder: (sheet) => WowActionSheet(
        title: url == PluginRepositories.official
            ? ht('hOfficialExtensions')
            : url,
        sections: [
          WowActionSection(
            destructive: true,
            children: [
              ListTile(
                leading: Icon(Icons.delete_outline, color: tokens.danger),
                title: Text(
                  ht('hRemoveRepository'),
                  style: TextStyle(color: tokens.danger),
                ),
                onTap: () => Navigator.pop(sheet, 'remove'),
              ),
              if (index != null)
                ListTile(
                  leading: Icon(Icons.block_rounded, color: tokens.danger),
                  title: Text(
                    ht('hDisablePublisher'),
                    style: TextStyle(color: tokens.danger),
                  ),
                  onTap: () => Navigator.pop(sheet, 'revoke'),
                ),
            ],
          ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    if (selected == 'remove') {
      await _run(() => _remove(url));
    } else if (selected == 'revoke' && index != null) {
      await _run(() => _revoke(index.publisher));
    }
  }

  final Set<String> _expandedPlugins = {};

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    return SourceScaffold(
      title: ht('hPluginsAndRepositories103'),
      showNavigation: false,
      actions: [
        IconButton(
          tooltip: ht('hAddRepository480'),
          onPressed: _busy || _registry == null ? null : () => _run(_add),
          icon: const Icon(Icons.add),
        ),
      ],
      body: _registry == null
          ? const Center(child: CircularProgressIndicator())
          : ListenableBuilder(
              listenable: _registry!.store,
              builder: (context, _) {
                final pluginIds = _registry!.packages.pluginIds.toList();
                final allInstances = _registry!.store.instances;
                final instancesByPlugin = <String, List<SourceInstance>>{};
                final orphanInstances = <SourceInstance>[];
                for (final instance in allInstances) {
                  if (pluginIds.contains(instance.pluginId)) {
                    instancesByPlugin
                        .putIfAbsent(instance.pluginId, () => [])
                        .add(instance);
                  } else {
                    orphanInstances.add(instance);
                  }
                }
                return SettingsPageBody(
                  children: [
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.only(
                          bottom: WowDesignTokens.space12,
                        ),
                        child: LinearProgressIndicator(),
                      ),
                    if (_message != null)
                      SettingsStatusBanner(
                        tone: SettingsBannerTone.warning,
                        message: renderHostStatus(_message!),
                      ),
                    SettingsGroup(
                      isZh ? '本地插件' : 'Local plugins',
                      children: [
                        SettingsMenuTile(
                          key: const ValueKey('install-local-plugins'),
                          title: isZh ? '从文件安装插件' : 'Install plugins from file',
                          subtitle: isZh
                              ? '选择签名的插件 JSON 文件，无需添加仓库'
                              : 'Select a signed plugin JSON file without subscribing',
                          icon: Icons.file_open_outlined,
                          onTap: _busy ? null : () => _run(_importLocal),
                        ),
                      ],
                    ),
                    SettingAnchor(
                      'app.plugins',
                      child: SettingAnchor(
                        'app.sourceSwitcher',
                        child: SettingsGroup(
                          ht('hInstalledPlugins572'),
                          trailing: TextButton.icon(
                            style: TextButton.styleFrom(
                              minimumSize: Size.zero,
                              padding: const EdgeInsets.symmetric(
                                horizontal: WowDesignTokens.space8,
                                vertical: WowDesignTokens.space4,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.add, size: 18),
                            label: Text(ht('hAddSourceInstance484')),
                            onPressed: _busy
                                ? null
                                : () => showSourceSwitcher(context, _registry!),
                          ),
                          children: [
                            if (pluginIds.isEmpty)
                              WowEmptyState(
                                icon: Icons.extension_outlined,
                                title: ht('hOpsEmpty'),
                              ),
                            for (final id in pluginIds)
                              FutureBuilder<SourcePackage?>(
                                future: _registry!.packages.inspect(id),
                                builder: (context, snapshot) {
                                  final manifest = snapshot.data?.manifest;
                                  final packages = _registry!.packages;
                                  final blocked = packages.blocked(id);
                                  final showMenu =
                                      packages.canRemove(id) ||
                                      packages.pendingBundled.containsKey(id) ||
                                      packages.hasPublisherRecovery(id) ||
                                      packages.canRollback(id);
                                  final status = packages.isRemoving(id)
                                      ? (isZh
                                            ? '清理未完成，请重试'
                                            : 'Cleanup incomplete. Retry from the menu.')
                                      : packages.isRetired(id)
                                      ? (id == 'pixiv-web'
                                            ? (isZh
                                                  ? '已停止维护，可另行安装 Pixiv 并重新登录'
                                                  : 'Retired. Install Pixiv separately and sign in again.')
                                            : (isZh
                                                  ? '只读版已停止维护'
                                                  : 'Read-only edition retired.'))
                                      : null;
                                  final failure =
                                      _registry!.packages.updateFailures[id];
                                  final hasPending = _registry!
                                      .packages
                                      .pendingBundled
                                      .containsKey(id);
                                  final pluginInstances =
                                      instancesByPlugin[id] ?? const [];
                                  final expanded = _expandedPlugins.contains(
                                    id,
                                  );
                                  final pluginEnabled = _registry!.packages
                                      .isEnabled(id);
                                  final pluginName =
                                      manifest?.nameFor(
                                        uiLocaleCode(HostStrings.locale),
                                      ) ??
                                      id;
                                  return Column(
                                    key: ValueKey('plugin-card:$id'),
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      ListTile(
                                        key: ValueKey('plugin-header:$id'),
                                        onTap: () => setState(() {
                                          if (expanded) {
                                            _expandedPlugins.remove(id);
                                          } else {
                                            _expandedPlugins.add(id);
                                          }
                                        }),
                                        title: Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                pluginName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            const SizedBox(
                                              width: WowDesignTokens.space8,
                                            ),
                                            WowStatusBadge(
                                              label: isZh
                                                  ? '${pluginInstances.length} 实例'
                                                  : '${pluginInstances.length}',
                                              color: pluginInstances.isEmpty
                                                  ? tokens.muted
                                                  : tokens.accent,
                                            ),
                                            if (hasPending) ...[
                                              const SizedBox(
                                                width: WowDesignTokens.space4,
                                              ),
                                              WowStatusBadge(
                                                label: ht(
                                                  'hUpdateBundledPlugins218',
                                                ),
                                                color: tokens.accent,
                                              ),
                                            ],
                                          ],
                                        ),
                                        subtitle: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              status ??
                                                  '${manifest?.version ?? packages.installedVersion(id) ?? ht('rExtraUninstalled28')} · ${manifest?.publisher ?? packages.installedPublisher(id) ?? ''}',
                                              style: const TextStyle(
                                                fontFeatures: [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                            if (expanded && status == null)
                                              Text(
                                                ht(
                                                  packages.needsPublisherTrust(
                                                        id,
                                                      )
                                                      ? 'hPluginNoTrust'
                                                      : packages.needsRestore(
                                                          id,
                                                        )
                                                      ? 'hPluginRestore'
                                                      : pluginEnabled
                                                      ? 'hPluginActive'
                                                      : 'hPluginDisabled',
                                                ),
                                              ),
                                            if (failure != null)
                                              Text(
                                                renderHostStatus(failure),
                                                style: TextStyle(
                                                  color: tokens.danger,
                                                ),
                                              ),
                                          ],
                                        ),
                                        leading: SourceIdentityIcon.branding(
                                          manifest?.branding,
                                          enabled: pluginEnabled,
                                        ),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Semantics(
                                              label: ht(
                                                'hPluginEnabledToggle',
                                                [pluginName],
                                              ),
                                              child: Switch(
                                                value: pluginEnabled,
                                                onChanged:
                                                    _busy ||
                                                        blocked ||
                                                        packages
                                                            .needsPublisherTrust(
                                                              id,
                                                            )
                                                    ? null
                                                    : (value) => _run(
                                                        () =>
                                                            _disable(id, value),
                                                      ),
                                              ),
                                            ),
                                            if (showMenu)
                                              IconButton(
                                                key: ValueKey(
                                                  'plugin-actions:$id',
                                                ),
                                                tooltip:
                                                    MaterialLocalizations.of(
                                                      context,
                                                    ).showMenuTooltip,
                                                icon: Icon(
                                                  Icons.more_horiz_rounded,
                                                  color: tokens.muted,
                                                ),
                                                onPressed: _busy
                                                    ? null
                                                    : () => _showPluginActions(
                                                        context,
                                                        id,
                                                        manifest,
                                                      ),
                                              ),
                                            AnimatedRotation(
                                              turns: expanded ? 0.5 : 0.0,
                                              duration: const Duration(
                                                milliseconds: 180,
                                              ),
                                              child: Icon(
                                                Icons.expand_more_rounded,
                                                color: tokens.muted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      AnimatedCrossFade(
                                        duration: const Duration(
                                          milliseconds: 180,
                                        ),
                                        crossFadeState: expanded
                                            ? CrossFadeState.showSecond
                                            : CrossFadeState.showFirst,
                                        firstChild: const SizedBox.shrink(),
                                        secondChild: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            WowDesignTokens.space16,
                                            0,
                                            WowDesignTokens.space16,
                                            WowDesignTokens.space12,
                                          ),
                                          child: Material(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .surfaceContainerHighest
                                                .withValues(alpha: 0.45),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    WowDesignTokens.cardRadius -
                                                        4,
                                                  ),
                                              side: BorderSide(
                                                color: tokens.border.withValues(
                                                  alpha: 0.45,
                                                ),
                                                width: 0.5,
                                              ),
                                            ),
                                            clipBehavior: Clip.antiAlias,
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                if (pluginInstances.isEmpty)
                                                  ListTile(
                                                    dense: true,
                                                    leading: Icon(
                                                      Icons
                                                          .info_outline_rounded,
                                                      size: 18,
                                                      color: tokens.muted,
                                                    ),
                                                    title: Text(
                                                      isZh
                                                          ? '暂未添加此插件的来源实例'
                                                          : 'No instances added yet',
                                                      style: TextStyle(
                                                        color: tokens.muted,
                                                      ),
                                                    ),
                                                  ),
                                                for (final instance
                                                    in pluginInstances)
                                                  ListTile(
                                                    key: ValueKey(
                                                      'plugin-instance:${instance.id}',
                                                    ),
                                                    dense: true,
                                                    leading: SourceIdentityIcon(
                                                      instance.id,
                                                      size: 28,
                                                      heroTag:
                                                          sourceIdentityHeroTag(
                                                            instance.id,
                                                          ),
                                                    ),
                                                    title: Text(instance.name),
                                                    subtitle:
                                                        manifest != null &&
                                                            manifest.role !=
                                                                instance.role
                                                        ? Text(
                                                            isZh
                                                                ? '旧实例类型不匹配，已保留设置'
                                                                : 'Incompatible instance type. Settings retained.',
                                                          )
                                                        : !instance.enabled ||
                                                              !pluginEnabled
                                                        ? Text(
                                                            !pluginEnabled
                                                                ? ht(
                                                                    packages.needsPublisherTrust(
                                                                          id,
                                                                        )
                                                                        ? 'hPluginNoTrust'
                                                                        : packages.needsRestore(
                                                                            id,
                                                                          )
                                                                        ? 'hPluginRestore'
                                                                        : 'hPluginDisabled',
                                                                  )
                                                                : (isZh
                                                                      ? '来源已停用'
                                                                      : 'Source disabled'),
                                                            style: TextStyle(
                                                              color:
                                                                  tokens.danger,
                                                            ),
                                                          )
                                                        : _registry!
                                                              .accountNeedsLogin(
                                                                instance.id,
                                                              )
                                                        ? Text(
                                                            ht(
                                                              'hOpsSignInRequired',
                                                            ),
                                                            style: TextStyle(
                                                              color: tokens
                                                                  .warning,
                                                            ),
                                                          )
                                                        : null,
                                                    trailing: Icon(
                                                      Icons
                                                          .chevron_right_rounded,
                                                      color: tokens.muted,
                                                      size: 18,
                                                    ),
                                                    onTap:
                                                        blocked ||
                                                            manifest != null &&
                                                                manifest.role !=
                                                                    instance
                                                                        .role
                                                        ? null
                                                        : () => context.push(
                                                            '${sourcePath(instance.id)}/settings',
                                                          ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            if (orphanInstances.isNotEmpty)
                              ListTile(
                                title: Text(
                                  isZh
                                      ? '保留的来源与配置'
                                      : 'Retained sources and settings',
                                ),
                              ),
                            for (final instance in orphanInstances)
                              ListTile(
                                key: ValueKey('plugin-instance:${instance.id}'),
                                leading: SourceIdentityIcon(instance.id),
                                title: Text(instance.name),
                                subtitle: Text(
                                  _registry!.packages.wasDeleted(
                                        instance.pluginId,
                                      )
                                      ? ht('rExtraUninstalled28')
                                      : (isZh
                                            ? '缺少插件，已保留来源和入库数据'
                                            : 'Plugin missing. Source and library retained.'),
                                  style: TextStyle(color: tokens.muted),
                                ),
                                trailing: IconButton(
                                  key: ValueKey('plugin-forget:${instance.id}'),
                                  tooltip: isZh
                                      ? '删除来源及配置'
                                      : 'Delete source and settings',
                                  icon: Icon(
                                    Icons.delete_outline,
                                    color: tokens.danger,
                                  ),
                                  onPressed: _busy
                                      ? null
                                      : () => _run(
                                          () => _forgetSource(
                                            instance.pluginId,
                                            instance.id,
                                          ),
                                        ),
                                ),
                                onTap: _busy ? null : () => _run(_importLocal),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SettingsGroup(
                      ht('hRepoList'),
                      children: [
                        if (!_repositories!.urls.contains(
                          PluginRepositories.official,
                        ))
                          ListTile(
                            leading: const Icon(Icons.extension_outlined),
                            title: Text(ht('hEnableOfficial')),
                            trailing: const Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                            ),
                            onTap: _busy ? null : () => _run(_enableOfficial),
                          ),
                        if (_repositories!.urls.isNotEmpty)
                          settingsSwitchTile(
                            title: Text(ht('hAutoCheckPlugins')),
                            subtitle: _repositories!.autoCheck
                                ? null
                                : Text(ht('hRepoManual')),
                            value: _repositories!.autoCheck,
                            onChanged: _busy
                                ? null
                                : (value) => _run(() async {
                                    await _repositories!.setAutoCheck(value);
                                    ref.invalidate(pluginUpdatesProvider);
                                  }),
                          ),
                      ],
                    ),
                    for (final url in _repositories!.urls)
                      WowSurfaceCard(
                        margin: const EdgeInsets.only(
                          bottom: WowDesignTokens.space16,
                        ),
                        padding: EdgeInsets.zero,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ListTile(
                              leading: const Icon(Icons.cloud_outlined),
                              title: Text(
                                url == PluginRepositories.official
                                    ? ht('hOfficialExtensions')
                                    : url,
                              ),
                              subtitle: _errors[url] == null
                                  ? _indices[url] == null
                                        ? null
                                        : Text(_indices[url]!.publisher)
                                  : Text(
                                      renderHostStatus(_errors[url]!),
                                      style: TextStyle(color: tokens.danger),
                                    ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: ht('hCheckForUpdates271'),
                                    icon: const Icon(Icons.refresh),
                                    onPressed: _busy
                                        ? null
                                        : () => _run(() async {
                                            try {
                                              await _fetch(url);
                                            } catch (error) {
                                              _errors[url] =
                                                  error is FormatException
                                                  ? error.message
                                                  : ht(
                                                      'hRepositoryUnavailable93',
                                                    );
                                              rethrow;
                                            }
                                          }),
                                  ),
                                  IconButton(
                                    tooltip: MaterialLocalizations.of(
                                      context,
                                    ).showMenuTooltip,
                                    icon: Icon(
                                      Icons.more_horiz_rounded,
                                      color: tokens.muted,
                                    ),
                                    onPressed: _busy
                                        ? null
                                        : () => _showRepositoryActions(
                                            context,
                                            url,
                                          ),
                                  ),
                                ],
                              ),
                            ),
                            if (_indices[url] != null)
                              for (final item in _indices[url]!.plugins)
                                if (item['id'] is String &&
                                    !DistributionPolicy.retiredSite(
                                      item['id'] as String,
                                      _indices[url]!.publisher,
                                    ) &&
                                    !_registry!.packages.isRemoving(
                                      item['id'] as String,
                                    ) &&
                                    !_registry!.packages.isRetired(
                                      item['id'] as String,
                                    )) ...[
                                  Divider(
                                    height: 0.5,
                                    thickness: 0.5,
                                    indent: WowDesignTokens.space16,
                                    endIndent: WowDesignTokens.space16,
                                    color: tokens.border.withValues(alpha: 0.5),
                                  ),
                                  FutureBuilder<SourcePackage?>(
                                    future: item['id'] is String
                                        ? _registry!.packages.inspect(
                                            item['id'] as String,
                                          )
                                        : null,
                                    builder: (context, installedSnap) {
                                      final installedVersion =
                                          installedSnap.data?.manifest.version;
                                      final remoteVersion =
                                          '${item['version']}';
                                      final upToDate =
                                          installedVersion != null &&
                                          installedVersion == remoteVersion;
                                      return ListTile(
                                        title: Text(
                                          '${item['name'] ?? item['id']}',
                                        ),
                                        subtitle: Text(
                                          installedVersion == null
                                              ? ht('hVersion41', [
                                                  remoteVersion,
                                                ])
                                              : upToDate
                                              ? installedVersion
                                              : '$installedVersion → $remoteVersion',
                                          style: const TextStyle(
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                        trailing: upToDate
                                            ? WowStatusBadge(
                                                label: ht(
                                                  'hInstalledPlugins572',
                                                ),
                                                color: tokens.success,
                                              )
                                            : FilledButton.tonal(
                                                onPressed: _busy
                                                    ? null
                                                    : () => _run(
                                                        () => _install(
                                                          url,
                                                          _indices[url]!,
                                                          item,
                                                        ),
                                                      ),
                                                child: Text(
                                                  ht('hInstallUpdate38'),
                                                ),
                                              ),
                                      );
                                    },
                                  ),
                                ],
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}
