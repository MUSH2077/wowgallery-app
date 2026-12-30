import 'settings_metadata.dart';
import 'settings_template.dart';
import '../../core/error_message.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/localization.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../library/library_backup.dart';
import '../../library/library_providers.dart';
import '../../plugins/source_registry.dart';
import 'source_widgets.dart';
import 'library_backup_preview.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_toast.dart';
import 'source_identity_icon.dart';

class LibraryBackupScreen extends ConsumerStatefulWidget {
  const LibraryBackupScreen({super.key});
  @override
  ConsumerState<LibraryBackupScreen> createState() =>
      _LibraryBackupScreenState();
}

class _LibraryBackupScreenState extends ConsumerState<LibraryBackupScreen> {
  bool _busy = false, _reviewing = false;
  late Future<({LibraryBackupGroups groups, SourceRegistry registry})>
  _inventory;
  Set<String?>? _workPlugins, _creatorPlugins;

  @override
  void initState() {
    super.initState();
    _inventory = _loadGroups();
  }

  static Map<String, String> _instancePlugins(SourceRegistry registry) => {
    for (final instance in registry.store.instances)
      instance.id: instance.pluginId,
  };

  Future<({LibraryBackupGroups groups, SourceRegistry registry})>
  _loadGroups() async {
    final registry = await ref.read(sourceRegistryProvider.future);
    final backup = LibraryBackup(await registry.hostDatabase);
    return (
      groups: await backup.groups(_instancePlugins(registry)),
      registry: registry,
    );
  }

  String? _status;
  bool _statusError = false;
  static const channel = MethodChannel(
    'io.wowgallery.wowgallery/local_storage',
  );
  String _health(LibraryBackupPreview preview, SourceRegistry registry) => [
    ht('hRestoreCounts', [
      preview.count(BackupPreviewSection.newCreators),
      preview.count(BackupPreviewSection.newWorks),
      preview.coversToRefresh,
    ]),
    ht('hOpsBackupHealth'),
    '${ht('hOpsBackupVersion')}: ${HostStrings.value(preview.value['version'])}',
    if (preview.hasManifest)
      '${ht('hOpsBackupTime')}: ${HostStrings.dateValue(jsonMap(preview.value['manifest'])['createdAt'])}',
    if (!preview.hasManifest) ht('hOpsBackupLegacy'),
    ht('hSourcesAreMissingOrRemovedTheirRecords18', [
      preview.missingSources.length,
    ]),
    for (final id in preview.missingSources) '$id · ${ht('hOpsSourceMissing')}',
    ht('hOpsLocalAuthCheck'),
    for (final id in preview.sourceIds.where(
      (id) => !preview.missingSources.contains(id),
    ))
      '${registry.store.metadata(id)?.name ?? id} · ${_authorization(registry, id)}',
    ht('hOpsBackupHealthHint'),
  ].join('\n');
  String _authorization(SourceRegistry registry, String id) {
    final source = registry.store.metadata(id);
    if (source == null) return ht('hOpsSourceMissing');
    if (!registry.packages.pluginIds.contains(source.pluginId)) {
      return HostStrings.locale.languageCode == 'zh'
          ? '缺少插件'
          : 'Plugin missing';
    }
    if (!source.enabled || !registry.packages.isEnabled(source.pluginId)) {
      return ht('hOpsSourceDisabled');
    }
    if (registry.accountNeedsLogin(id)) return ht('hOpsSignInRequired');
    final description = registry.cachedDescription(id);
    if (description == null) return ht('hOpsAuthUnknown');
    if (description.auth.kind == 'none') return ht('hOpsNoAuth');
    return description.auth.data['statusLabel'] as String? ??
        ht('hOpsAuthUnknown');
  }

  Future<void> _perform({LibraryBackupScope? scope}) async {
    setState(() {
      _busy = true;
      _status = null;
      _statusError = false;
    });
    try {
      final registry = await ref.read(sourceRegistryProvider.future);
      final backup = LibraryBackup(await registry.hostDatabase);
      if (scope != null) {
        final value = await backup.export(scope: scope);
        if (!mounted) return;
        final saved = await channel.invokeMethod<bool>('exportSettings', {
          'json': jsonEncode(value),
          'name': 'wowgallery-library.json',
        });
        if (mounted && saved == true) {
          showWowToast(
            context,
            ht('hLibraryBackupExported495'),
            tone: WowToastTone.success,
          );
        }
      } else {
        final raw = await channel.invokeMethod<String>('importSettings');
        if (raw == null || !mounted) {
          return;
        }
        if (raw.length > 32 * 1024 * 1024) {
          throw FormatException(ht('hLibraryBackupExceedsTheMbLimit493'));
        }
        await _restore(backup, jsonMap(jsonDecode(raw)), registry);
      }
    } catch (error) {
      if (mounted) {
        final message = switch (error) {
          FormatException() => error.message,
          LibraryBackupEmptyScope() => ht('hLocalBackupEmpty'),
          _ => ht('hLibraryBackupFailedCheckTheFileOr494'),
        };
        setState(() {
          _status = message;
          _statusError = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _reviewing = false;
        });
      }
    }
  }

  String _sourceContext(SourceRegistry registry) {
    final instances = registry.store.instances.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    return jsonEncode([
      for (final source in instances)
        [source.id, source.name, registry.browseSessionContext(source.id)],
    ]);
  }

  Future<void> _restore(
    LibraryBackup backup,
    Map<String, dynamic> value,
    SourceRegistry registry,
  ) async {
    LibraryBackupPreview? previous;
    while (mounted) {
      final sourceContext = _sourceContext(registry);
      final preview = await backup.preview(
        value,
        registry.store.instances.map((s) => s.id).toSet(),
      );
      if (!mounted) return;
      setState(() => _reviewing = true);
      final accept = await showLibraryBackupPreview(
        context: context,
        preview: preview,
        previous: previous,
      );
      if (!mounted) return;
      setState(() => _reviewing = false);
      if (accept != true) return;
      final works = await ref.read(localFavoritesProvider.future);
      final creators = await ref.read(creatorLibraryProvider.future);
      try {
        await backup.restore(
          preview.value,
          expectedFingerprint: preview.fingerprint,
          isPreviewCurrent: () => sourceContext == _sourceContext(registry),
          onCommitted: () async {
            await works.reload();
            await creators.reload();
            registry.gallery.notifyInteraction();
          },
        );
      } on LibraryBackupPreviewChanged {
        previous = preview;
        continue;
      }
      if (mounted) {
        setState(() {
          _inventory = _loadGroups();
          _status =
              '${ht('hLibraryBackupMergedAccountsPermissionsAndDownloads496')}\n${_health(preview, registry)}';
        });
      }
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    return SourceScaffold(
      title: ht('hLibraryBackupAndRestore498'),
      index: 4,
      showNavigation: false,
      body: SettingsPageBody(
        children: [
          FutureBuilder(
            future: _inventory,
            builder: (context, snapshot) {
              final inventory = snapshot.data;
              if (inventory == null) {
                if (snapshot.hasError) {
                  return SettingsStatusBanner(
                    tone: SettingsBannerTone.danger,
                    message: ht('hLibraryBackupFailedCheckTheFileOr494'),
                    actionLabel: ht('hRetryContinue660'),
                    onAction: _busy
                        ? null
                        : () => setState(() => _inventory = _loadGroups()),
                  );
                }
                return const Padding(
                  padding: EdgeInsets.only(bottom: WowDesignTokens.space16),
                  child: LinearProgressIndicator(),
                );
              }
              final (groups: groups, registry: registry) = inventory;
              final works = groups.works.keys.toSet();
              final authors = groups.creators.keys.toSet();
              final selectedWorks = _workPlugins?.intersection(works) ?? works;
              final selectedAuthors =
                  _creatorPlugins?.intersection(authors) ?? authors;
              final selectedWorkItems = selectedWorks.fold<int>(
                0,
                (sum, key) => sum + (groups.works[key] ?? 0),
              );
              final selectedAuthorItems = selectedAuthors.fold<int>(
                0,
                (sum, key) => sum + (groups.creators[key] ?? 0),
              );
              return SettingsGroup(
                ht('hSeparateLibraryBackup185'),
                footer: ht('hLocalBackupScopeHint'),
                trailing: WowStatusBadge(
                  label:
                      '${HostStrings.number(selectedWorkItems)} · ${HostStrings.number(selectedAuthorItems)}',
                  color: tokens.accent,
                ),
                children: [
                  _BackupPluginGroup(
                    key: const PageStorageKey('backup-works'),
                    title: ht('hOpsWorks'),
                    icon: Icons.photo_library_outlined,
                    counts: groups.works,
                    selected: selectedWorks,
                    registry: registry,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _workPlugins = value),
                  ),
                  _BackupPluginGroup(
                    key: const PageStorageKey('backup-authors'),
                    title: ht('hOpsCreators'),
                    icon: Icons.people_outline_rounded,
                    counts: groups.creators,
                    selected: selectedAuthors,
                    registry: registry,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _creatorPlugins = value),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(WowDesignTokens.space16),
                    child: FilledButton.icon(
                      icon: const Icon(Icons.file_upload_outlined),
                      label: Text(ht('hExportLibraryBackup164')),
                      onPressed:
                          _busy ||
                              snapshot.connectionState !=
                                  ConnectionState.done ||
                              selectedWorks.isEmpty && selectedAuthors.isEmpty
                          ? null
                          : () => _perform(
                              scope: LibraryBackupScope(
                                workPlugins: selectedWorks,
                                creatorPlugins: selectedAuthors,
                                instancePlugins: _instancePlugins(registry),
                              ),
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
          SettingsGroup(
            ht('hImport166'),
            children: [
              ListTile(
                leading: const Icon(Icons.merge_outlined),
                title: Text(ht('hMergeAndRestoreLibraryBackup239')),
                subtitle: Text(
                  ht('hPreviewCountsConflictsAndMissingSourcesBefore534'),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: _busy ? null : () => _perform(),
              ),
            ],
          ),
          if (_busy && !_reviewing)
            const Padding(
              padding: EdgeInsets.only(bottom: WowDesignTokens.space12),
              child: LinearProgressIndicator(),
            ),
          if (_status != null)
            SettingsStatusBanner(
              tone: _statusError
                  ? SettingsBannerTone.danger
                  : SettingsBannerTone.success,
              message: renderHostStatus(_status!),
            ),
        ],
      ),
    );
  }
}

class _BackupPluginGroup extends ConsumerWidget {
  const _BackupPluginGroup({
    required this.title,
    required this.icon,
    required this.counts,
    required this.selected,
    required this.registry,
    required this.onChanged,
    super.key,
  });

  final String title;
  final IconData icon;
  final Map<String?, int> counts;
  final Set<String?> selected;
  final SourceRegistry registry;
  final ValueChanged<Set<String?>>? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = counts.keys.toList()
      ..sort((a, b) => (a ?? '').compareTo(b ?? ''));
    final all = selected.isNotEmpty && selected.length == groups.length;
    final state = selected.isEmpty
        ? false
        : all
        ? true
        : null;
    return ExpansionTile(
      leading: Checkbox(
        tristate: true,
        value: state,
        semanticLabel: title,
        onChanged: groups.isEmpty || onChanged == null
            ? null
            : (_) => onChanged!(all ? {} : groups.toSet()),
      ),
      title: Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: WowDesignTokens.space8),
          Flexible(child: Text(title)),
        ],
      ),
      subtitle: Text(
        groups.isEmpty
            ? ht('hBackupNoDetails')
            : ht('hLocalBackupPluginCount', [selected.length, groups.length]),
      ),
      childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      children: [
        for (final plugin in groups) _pluginTile(context, ref, plugin),
      ],
    );
  }

  Widget _pluginTile(BuildContext context, WidgetRef ref, String? plugin) {
    final manifest = plugin == null
        ? null
        : inspectedManifest(ref, registry, plugin);
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: manifest == null
          ? Icon(Icons.extension_outlined, color: scheme.onSurfaceVariant)
          : SourceIdentityIcon.branding(manifest.branding, size: 28),
      title: Text(
        manifest?.nameFor(uiLocaleCode(HostStrings.locale)) ??
            plugin ??
            ht('hLocalBackupUnknownPlugin'),
      ),
      trailing: WowStatusBadge(
        label: '${counts[plugin]}',
        color: selected.contains(plugin)
            ? scheme.primary
            : scheme.onSurfaceVariant,
      ),
      selected: selected.contains(plugin),
      onTap: onChanged == null
          ? null
          : () => onChanged!({
              ...selected.where((id) => id != plugin),
              if (!selected.contains(plugin)) plugin,
            }),
    );
  }
}
