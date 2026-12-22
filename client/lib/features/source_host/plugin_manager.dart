import 'source_identity_icon.dart';
import '../../core/error_message.dart';
import '../../core/host_strings.dart';
import '../../core/localization.dart';
import 'settings_template.dart';
import 'dart:async';
import 'package:pub_semver/pub_semver.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../plugins/plugin_packages.dart';
import '../../plugins/distribution_policy.dart';
import '../../plugins/plugin_repositories.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/plugin_updates.dart';
import '../../core/design_tokens.dart';
import '../../shared/widgets/wow_containers.dart';
import 'source_widgets.dart';
import 'source_branding.dart';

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
        {'key': 'url', 'label': ht('hSignedIndexUrl376')},
      ],
    };
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => SettingsFormDialog(
        title: ht('hAddPluginRepository481'),
        fields: jsonMaps(form()['fields']),
        submitLabel: ht('hLoadRepository187'),
        present: form,
      ),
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
      setState(
        () => _message = ht('hPluginInstalledNewRequestsUseTheUpdated102'),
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
    if (mounted) setState(() => _message = ht('hBundledPluginsUpdated357'));
  }

  Future<void> _disable(String id, bool enabled) async {
    await _registry!.packages.setEnabled(id, enabled);
    if (!enabled) {
      await (await ref.read(sourceDownloadsProvider.future)).pausePlugin(id);
    }
    _registry!.invalidateMedia();
    ref.invalidate(sourceBrandingProvider);
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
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
          : ListView(
              padding: wowScrollPadding(context, const EdgeInsets.all(12)),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (_message != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(renderHostStatus(_message!)),
                  ),
                Text(ht('hInstalledPlugins572')),
                for (final id in _registry!.packages.pluginIds)
                  FutureBuilder<SourcePackage?>(
                    future: _registry!.packages.active(id),
                    builder: (context, snapshot) {
                      final manifest = snapshot.data?.manifest;
                      return ListTile(
                        title: Text(
                          manifest?.nameFor(uiLocaleCode(HostStrings.locale)) ??
                              id,
                        ),
                        subtitle: Text(
                          '${manifest?.version ?? ht('rExtraUninstalled28')} · ${manifest?.publisher ?? ''}${_registry!.packages.updateFailures[id] == null ? '' : '\n${renderHostStatus(_registry!.packages.updateFailures[id]!)}'}',
                        ),
                        leading: SourceIdentityIcon.branding(
                          manifest?.branding,
                          enabled: _registry!.packages.isEnabled(id),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Semantics(
                              label: ht('hPluginEnabledToggle', [
                                manifest?.nameFor(
                                      uiLocaleCode(HostStrings.locale),
                                    ) ??
                                    id,
                              ]),
                              child: Switch(
                                value: _registry!.packages.isEnabled(id),
                                onChanged: _busy
                                    ? null
                                    : (value) =>
                                          _run(() => _disable(id, value)),
                              ),
                            ),
                            PopupMenuButton<String>(
                              enabled: !_busy,
                              onSelected: (value) => _run(() async {
                                if (value == 'restorePublisher') {
                                  return _restorePublisher(id);
                                }
                                if (value == 'revoke') {
                                  await _revoke(
                                    _registry!.packages.installedPublisher(id)!,
                                  );
                                } else if (value == 'update') {
                                  await _installBundled(id);
                                } else if (value == 'rollback') {
                                  final afterActivation = ref.read(
                                    _afterActivationProvider,
                                  );
                                  await _registry!.packages.rollback(id);
                                  return afterActivation(
                                    _registry!,
                                    _repositories!,
                                  );
                                } else {
                                  await _disable(id, false);
                                  await _registry!.packages.uninstall(id);
                                }
                                _registry!.invalidateMedia();
                                ref.invalidate(sourceBrandingProvider);
                              }),
                              itemBuilder: (context) => [
                                if (_registry!.packages.installedPublisher(id)
                                    case final String publisher
                                    when publisher != DistributionPolicy.base &&
                                        publisher != DistributionPolicy.legacy)
                                  PopupMenuItem(
                                    value: 'revoke',
                                    child: Text(ht('hDisablePublisher')),
                                  ),
                                if (_registry!.packages.pendingBundled
                                    .containsKey(id))
                                  PopupMenuItem(
                                    value: 'update',
                                    child: Text(ht('hUpdateBundledPlugins218')),
                                  ),
                                if (_registry!.packages.hasPublisherRecovery(
                                  id,
                                ))
                                  PopupMenuItem(
                                    value: 'restorePublisher',
                                    child: Text(ht('hRestorePublisher')),
                                  )
                                else
                                  PopupMenuItem(
                                    value: 'rollback',
                                    child: Text(
                                      ht('hRollBackToPreviousVersion253'),
                                    ),
                                  ),
                                PopupMenuItem(
                                  value: 'uninstall',
                                  child: Text(
                                    ht('hUninstallUpdateKeepConfiguration548'),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                const Divider(),
                Text(ht('hRepoList')),
                if (!_repositories!.urls.contains(PluginRepositories.official))
                  ListTile(
                    leading: const Icon(Icons.extension_outlined),
                    title: Text(ht('hEnableOfficial')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _busy ? null : () => _run(_enableOfficial),
                  ),
                if (_repositories!.urls.isNotEmpty)
                  SwitchListTile(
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
                for (final url in _repositories!.urls)
                  Card.outlined(
                    child: Column(
                      children: [
                        ListTile(
                          title: Text(
                            url == PluginRepositories.official
                                ? ht('hOfficialExtensions')
                                : url,
                          ),
                          subtitle: _errors[url] == null
                              ? null
                              : Text(renderHostStatus(_errors[url]!)),
                          trailing: IconButton(
                            tooltip: ht('hCheckForUpdates271'),
                            icon: const Icon(Icons.refresh),
                            onPressed: _busy
                                ? null
                                : () => _run(() async {
                                    try {
                                      await _fetch(url);
                                    } catch (error) {
                                      _errors[url] = error is FormatException
                                          ? error.message
                                          : ht('hRepositoryUnavailable93');
                                      rethrow;
                                    }
                                  }),
                          ),
                        ),
                        Wrap(
                          children: [
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _run(() => _remove(url)),
                              child: Text(ht('hRemoveRepository')),
                            ),
                            if (_indices[url] != null)
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _run(
                                        () => _revoke(_indices[url]!.publisher),
                                      ),
                                child: Text(ht('hDisablePublisher')),
                              ),
                          ],
                        ),
                        if (_indices[url] != null)
                          for (final item in _indices[url]!.plugins)
                            ListTile(
                              title: Text('${item['name'] ?? item['id']}'),
                              subtitle: Text(
                                ht('hVersion41', [item['version']]),
                              ),
                              trailing: FilledButton.tonal(
                                onPressed: _busy
                                    ? null
                                    : () => _run(
                                        () =>
                                            _install(url, _indices[url]!, item),
                                      ),
                                child: Text(ht('hInstallUpdate38')),
                              ),
                            ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
