import 'source_identity_icon.dart';
import '../../core/host_strings.dart';
import 'confirmed_settings_dropdown.dart';
import 'download_file_name_setting.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/preferences.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/source_backup.dart';
import '../../shared/widgets/wow_containers.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'network_settings.dart';
import 'source_widgets.dart';
import 'source_switcher.dart';
import '../../plugins/plugin_updates.dart';
import 'creator_library_screen.dart';
import 'library_backup_screen.dart';
import 'settings_template.dart';
import 'video_settings.dart';
import 'privacy_settings.dart';
import 'cache_settings.dart';
import 'gallery_defaults_settings.dart';
import 'diagnostics_settings.dart';
import 'ingestion_settings_screen.dart';
import 'storage_ledger_settings.dart';
import 'library_statistics_settings.dart';
import 'settings_search.dart';
import 'settings_search_catalog.dart';
import 'settings_location.dart';
import '../wowpaper/wowpaper_settings_screen.dart';
import '../../shared/widgets/wow_toast.dart';

enum HostSettingsSection {
  appearance,
  sources,
  browsing,
  search,
  downloads,
  ingestion,
  privacy,
  network,
  library,
  creators,
  backup,
  about,
  storage,
  statistics,
  activity,
  diagnostics,
  capabilities,
}

class HostSettings extends ConsumerWidget {
  const HostSettings({this.section, super.key});
  final HostSettingsSection? section;
  static const labelKeys = {
    HostSettingsSection.appearance: 'hAppearanceAndTheme509',
    HostSettingsSection.sources: 'hInstancesAndPlugins442',
    HostSettingsSection.browsing: 'hBrowsingAndReading333',
    HostSettingsSection.search: 'hGlobalSearch405',
    HostSettingsSection.downloads: 'hDownloadsAndStorage531',
    HostSettingsSection.ingestion: 'hSettingsIngestionTitle',
    HostSettingsSection.privacy: 'hPrivacy',
    HostSettingsSection.network: 'hNetworkAndProxy512',
    HostSettingsSection.library: 'hHistoryAndBlocking315',
    HostSettingsSection.creators: 'hCreatorLibraryAndMappings700',
    HostSettingsSection.backup: 'hBackupAndRestore57',
    HostSettingsSection.about: 'hAboutWowgallery228',
    HostSettingsSection.storage: 'hSettingsStorageTitle',
    HostSettingsSection.statistics: 'hSettingsStatisticsTitle',
    HostSettingsSection.activity: 'hSettingsActivityTitle',
    HostSettingsSection.diagnostics: 'hOpsDiagnostics',
    HostSettingsSection.capabilities: 'hSettingsCapabilitiesTitle',
  };
  static const descriptionKeys = {
    HostSettingsSection.appearance: 'hSystemLightDarkPureBlackAndDynamic524',
    HostSettingsSection.sources:
        'hManageSourceInstancesPluginVersionsAndSigned234',
    HostSettingsSection.browsing: 'hLayoutCardsQualityAndImageReadingFor215',
    HostSettingsSection.search:
        'hParticipatingSourcesSearchHistoryAndCompactPreviews88',
    HostSettingsSection.downloads:
        'hConcurrencyNetworkLimitsFoldersAndNaming74',
    HostSettingsSection.ingestion: 'hSettingsIngestionHint',
    HostSettingsSection.privacy: 'hPrivacyHint',
    HostSettingsSection.network:
        'hSystemProxyManualProxyAndExcludedAddresses525',
    HostSettingsSection.library: 'hBrowsingRecordsLocalTagsAndBlockingRules326',
    HostSettingsSection.creators: 'hCrossSiteAccountLinksMappingSourcesAnd298',
    HostSettingsSection.backup:
        'hImportAndExportSettingsAndDownloadReferences434',
    HostSettingsSection.about: 'hPluginSdkAndThirdPartyLicenses98',
    HostSettingsSection.storage: 'hOpsStorageHint',
    HostSettingsSection.statistics: 'hOpsLocalOnly',
    HostSettingsSection.activity: 'hOpsActivityHint',
    HostSettingsSection.diagnostics: 'hOpsDiagnosticsHint',
    HostSettingsSection.capabilities: 'hOpsCapabilitiesHint',
  };
  static Map<HostSettingsSection, String> get labels => {
    for (final entry in labelKeys.entries) entry.key: ht(entry.value),
  };
  static Map<HostSettingsSection, String> get descriptions => {
    for (final entry in descriptionKeys.entries) entry.key: ht(entry.value),
  };
  static const icons = {
    HostSettingsSection.appearance: Icons.palette_outlined,
    HostSettingsSection.sources: Icons.extension_outlined,
    HostSettingsSection.browsing: Icons.view_comfy_outlined,
    HostSettingsSection.search: Icons.search,
    HostSettingsSection.downloads: Icons.download_outlined,
    HostSettingsSection.ingestion: Icons.offline_pin_outlined,
    HostSettingsSection.privacy: Icons.lock_outline,
    HostSettingsSection.network: Icons.public_outlined,
    HostSettingsSection.library: Icons.history_outlined,
    HostSettingsSection.creators: Icons.people_outline,
    HostSettingsSection.backup: Icons.settings_backup_restore_outlined,
    HostSettingsSection.about: Icons.info_outline,
    HostSettingsSection.storage: Icons.storage_outlined,
    HostSettingsSection.statistics: Icons.bar_chart_outlined,
    HostSettingsSection.activity: Icons.insights_outlined,
    HostSettingsSection.diagnostics: Icons.developer_mode_outlined,
    HostSettingsSection.capabilities: Icons.checklist_outlined,
  };

  static Map<String, List<HostSettingsSection>> get groups => {
    ht('hAppearanceAndBrowsing508'): [
      HostSettingsSection.appearance,
      HostSettingsSection.browsing,
    ],
    ht('hSearchAndConnections475'): [
      HostSettingsSection.search,
      HostSettingsSection.network,
    ],
    ht('hDataAndManagement462'): [
      HostSettingsSection.privacy,
      HostSettingsSection.ingestion,
      HostSettingsSection.downloads,
      HostSettingsSection.library,
      HostSettingsSection.creators,
      HostSettingsSection.backup,
      HostSettingsSection.storage,
      HostSettingsSection.statistics,
      HostSettingsSection.activity,
    ],
    ht('hAbout227'): [
      HostSettingsSection.about,
      HostSettingsSection.diagnostics,
    ],
    ht('hInstancesAndPlugins442'): [
      HostSettingsSection.sources,
      HostSettingsSection.capabilities,
    ],
  };

  Widget _sources(
    BuildContext context,
    WidgetRef ref, {
    String? page,
    bool library = false,
  }) => ref
      .watch(sourceRegistryProvider)
      .when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => SourceFailure(error),
        data: (registry) => Column(
          children: [
            for (final instance in registry.store.instances.where(
              (i) => !library || i.role == SourcePluginRole.content,
            ))
              ListTile(
                leading: SourceIdentityIcon(instance.id),
                title: Text(instance.name),
                subtitle: library
                    ? Text(
                        ht('hHistoryEntriesBlockedEntries25', [
                          jsonMaps(
                            registry.gallery.local(instance.id)['history'],
                          ).length,
                          jsonMaps(
                            registry.gallery.local(instance.id)['blocked'],
                          ).length,
                        ]),
                      )
                    : null,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(
                  library
                      ? '${sourcePath(instance.id)}/history'
                      : '${sourcePath(instance.id)}/settings${page == null ? '' : '/$page'}',
                ),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    switch (section) {
      case HostSettingsSection.storage:
        return const StorageLedgerSettings();
      case HostSettingsSection.statistics:
        return const LibraryStatisticsSettings();
      case HostSettingsSection.activity:
        return const PersonalStatisticsSettings();
      case HostSettingsSection.diagnostics:
        return const DiagnosticsSettings();
      case HostSettingsSection.capabilities:
        return const PluginCapabilityIndex();
      case HostSettingsSection.privacy:
        return const PrivacySettings();
      case HostSettingsSection.ingestion:
        return const IngestionSettingsScreen();
      default:
        break;
    }
    final preferences = ref.watch(localPreferencesProvider);
    Future<void> update(
      LocalAppPreferences Function(LocalAppPreferences) change,
    ) async {
      try {
        await ref.read(localPreferencesProvider.notifier).change(change);
      } catch (error) {
        if (context.mounted) {
          showWowToast(context, sourceError(error), tone: WowToastTone.error);
        }
      }
    }

    final controls = <Widget>[];
    if (section == null) {
      controls.addAll([
        for (final group in groups.entries)
          SettingsGroup(
            group.key,
            children: [
              for (final section in group.value)
                SettingsMenuTile(
                  key: ValueKey('host-settings:${section.name}'),
                  icon: icons[section]!,
                  title: labels[section]!,
                  subtitle: switch (section) {
                    HostSettingsSection.appearance => ht(
                      switch (preferences.theme) {
                        WowThemePreference.system => 'hFollowSystem217',
                        WowThemePreference.light => 'hLight378',
                        WowThemePreference.dark => 'hDark436',
                        WowThemePreference.amoled => 'hPureBlack125',
                      },
                    ),
                    HostSettingsSection.browsing => ht('hLayoutShort'),
                    _ => descriptions[section],
                  },
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => HostSettings(section: section),
                    ),
                  ),
                ),
              if (!kIsWeb &&
                  defaultTargetPlatform == TargetPlatform.android &&
                  group.value.contains(HostSettingsSection.appearance))
                SettingsMenuTile(
                  key: const ValueKey('host-settings:wowpaper'),
                  icon: Icons.wallpaper_outlined,
                  title: ht('hWowPaperSettings'),
                  subtitle: ht('hWowPaperSettingsSubtitle'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const WowPaperSettingsScreen(),
                    ),
                  ),
                ),
            ],
          ),
      ]);
    } else if (section == HostSettingsSection.appearance) {
      controls.addAll([
        SettingAnchor(
          'app.language',
          child: ConfirmedSettingsDropdown<String>(
            key: const ValueKey('locale-preference'),
            value: preferences.localePreference,
            decoration: InputDecoration(
              labelText: hostSettingTitle('app.language'),
            ),
            items: [
              DropdownMenuItem(
                value: 'system',
                child: Text(HostStrings.messages.followSystem),
              ),
              const DropdownMenuItem(value: 'zh-Hans', child: Text('简体中文')),
              const DropdownMenuItem(value: 'en', child: Text('English')),
            ],
            onChanged: (value) =>
                update((current) => current.copyWith(localePreference: value)),
          ),
        ),
        const SizedBox(height: 16),
        SettingAnchor(
          'app.theme',
          child: ConfirmedSettingsDropdown<WowThemePreference>(
            value: preferences.theme,
            decoration: InputDecoration(
              labelText: hostSettingTitle('app.theme'),
            ),
            items: [
              DropdownMenuItem(
                value: WowThemePreference.system,
                child: Text(ht('hFollowSystem217')),
              ),
              DropdownMenuItem(
                value: WowThemePreference.light,
                child: Text(ht('hLight378')),
              ),
              DropdownMenuItem(
                value: WowThemePreference.dark,
                child: Text(ht('hDark436')),
              ),
              DropdownMenuItem(
                value: WowThemePreference.amoled,
                child: Text(ht('hPureBlack125')),
              ),
            ],
            onChanged: (value) =>
                update((current) => current.copyWith(theme: value)),
          ),
        ),
        SettingAnchor(
          'app.dynamicColor',
          child: SwitchListTile(
            title: Text(hostSettingTitle('app.dynamicColor')),
            subtitle: Text(ht('hTheAppFollowsDeviceColorsSourcesRetain595')),
            value: preferences.dynamicColor,
            onChanged: (v) =>
                update((current) => current.copyWith(dynamicColor: v)),
          ),
        ),
        SettingAnchor(
          'app.floatingNav',
          child: SwitchListTile(
            title: Text(hostSettingTitle('app.floatingNav')),
            subtitle: Text(ht('hFloatingNavBarHint')),
            value: preferences.floatingNavigationBar,
            onChanged: (v) =>
                update((current) => current.copyWith(floatingNavigationBar: v)),
          ),
        ),
      ]);
    } else if (section == HostSettingsSection.downloads) {
      controls.addAll([
        SettingAnchor(
          'app.cache',
          child: ListTile(
            leading: const Icon(Icons.storage_outlined),
            title: Text(hostSettingTitle('app.cache')),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const CacheSettings()),
            ),
          ),
        ),
        SettingAnchor(
          'app.downloadConcurrency',
          child: ConfirmedSettingsDropdown<int>(
            value: preferences.downloadConcurrency,
            decoration: InputDecoration(
              labelText: hostSettingTitle('app.downloadConcurrency'),
            ),
            items: [
              for (var n = 1; n <= 4; n++)
                DropdownMenuItem(value: n, child: Text('$n')),
            ],
            onChanged: (v) =>
                update((current) => current.copyWith(downloadConcurrency: v)),
          ),
        ),
        SettingAnchor(
          'app.downloadWifi',
          child: SwitchListTile(
            title: Text(hostSettingTitle('app.downloadWifi')),
            value: preferences.downloadWifiOnly,
            onChanged: (v) =>
                update((current) => current.copyWith(downloadWifiOnly: v)),
          ),
        ),
        SettingAnchor(
          'app.downloadFolder',
          child: SwitchListTile(
            title: Text(hostSettingTitle('app.downloadFolder')),
            subtitle: Text(ht('hSaveSeparatelyBySourceWhenDisabled224')),
            value: preferences.downloadSingleFolder,
            onChanged: (v) =>
                update((current) => current.copyWith(downloadSingleFolder: v)),
          ),
        ),
        SettingAnchor(
          'app.downloadFilename',
          child: DownloadFileNameSetting(
            template: preferences.downloadFileNameTemplate,
            save: (draft) => ref
                .read(localPreferencesProvider.notifier)
                .change(
                  (current) =>
                      current.copyWith(downloadFileNameTemplate: draft),
                ),
          ),
        ),
        SettingAnchor(
          'app.downloadQueue',
          child: ListTile(
            leading: const Icon(Icons.list_alt_outlined),
            title: Text(hostSettingTitle('app.downloadQueue')),
            subtitle: Text(
              ht('hPauseResumeRetryFailuresAndRemoveCompleted619'),
            ),
            onTap: () => context.push('/downloads'),
          ),
        ),
        ListTile(
          title: Text(ht('hImageSaving501')),
          subtitle: Text(ht('hHoldAnImageInDetailOrFullscreen546')),
        ),
      ]);
    } else if (section == HostSettingsSection.network) {
      return SourceScaffold(
        title: ht('hNetworkAndProxy512'),
        index: 4,
        showNavigation: false,
        body: LocalNetworkSettingsView(),
      );
    } else if (section == HostSettingsSection.creators) {
      controls.add(const CreatorLibrarySettings());
    } else if (section == HostSettingsSection.sources) {
      final updates = SettingsLocation.isSearch(context)
          ? []
          : ref.watch(pluginUpdatesProvider).asData?.value ?? [];
      controls.addAll([
        SettingAnchor(
          'app.plugins',
          child: ListTile(
            leading: const Icon(Icons.extension_outlined),
            title: Text(hostSettingTitle('app.plugins')),
            subtitle: Text(
              updates.isNotEmpty
                  ? ht('hPluginUpdatesAvailable17', [updates.length])
                  : ht('hSignedUpdatesPermissionsDisableAndRollback375'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/plugins'),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.image_search_outlined),
          title: Text(ht('hImageSearchTitle')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/image-search'),
        ),
        SettingAnchor(
          'app.sourceSwitcher',
          child: ListTile(
            title: Text(hostSettingTitle('app.sourceSwitcher')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              final registry = ref.read(sourceRegistryProvider).asData?.value;
              if (registry != null) showSourceSwitcher(context, registry);
            },
          ),
        ),
        _sources(context, ref),
      ]);
    } else if (section == HostSettingsSection.browsing) {
      controls.addAll([
        ref
            .watch(sourceRegistryProvider)
            .when(
              data: (registry) => Column(
                children: [
                  for (final reader in [false, true])
                    SettingsMenuTile(
                      title: ht(
                        reader
                            ? 'hImagesAndReading504'
                            : 'hBrowsingAndCards332',
                      ),
                      subtitle: ht(
                        reader
                            ? 'hPreviewQualityReadingDirectionAndHoldTo604'
                            : 'hLayoutColumnsDensityAndCardInformation86',
                      ),
                      icon: reader
                          ? Icons.photo_outlined
                          : Icons.grid_view_outlined,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              GalleryDefaultsSettings(registry, reader: reader),
                        ),
                      ),
                    ),
                ],
              ),
              loading: () => const SizedBox.shrink(),
              error: (e, _) => SourceFailure(e),
            ),
        ref
            .watch(sourceRegistryProvider)
            .when(
              data: (registry) => SettingsMenuTile(
                title: ht('hVideoBrowsing448'),
                subtitle: ht('hDefaultMuteSpeedVersionAndPosition353'),
                icon: Icons.play_circle_outline,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => VideoSettings(registry),
                  ),
                ),
              ),
              loading: () => const SizedBox.shrink(),
              error: (e, _) => SourceFailure(e),
            ),
        ListTile(
          title: Text(ht('hManageDisplayPreferencesBySource39')),
          subtitle: Text(ht('hLayoutDensityCardInformationQualityAndHold87')),
        ),
        _sources(context, ref),
      ]);
    } else if (section == HostSettingsSection.search) {
      controls.add(
        ref
            .watch(sourceRegistryProvider)
            .when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => SourceFailure(e),
              data: (registry) => ListenableBuilder(
                listenable: registry.searchSettings,
                builder: (context, _) {
                  final settings = registry.searchSettings;
                  Future<void> save(Future<void> write) async {
                    try {
                      await write;
                    } catch (e) {
                      if (context.mounted) {
                        showWowToast(
                          context,
                          sourceError(e),
                          tone: WowToastTone.error,
                        );
                      }
                    }
                  }

                  return Column(
                    children: [
                      SettingAnchor(
                        'app.searchSources',
                        child: ListTile(
                          title: Text(hostSettingTitle('app.searchSources')),
                          subtitle: Text(
                            ht('hChangeThisInGlobalSearchFilters614'),
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => context.push('/search'),
                        ),
                      ),
                      SettingAnchor(
                        'app.recordSearch',
                        child: SwitchListTile(
                          title: Text(hostSettingTitle('app.recordSearch')),
                          value: settings.recordHistory,
                          onChanged: (v) =>
                              save(settings.set('recordHistory', v)),
                        ),
                      ),
                      SettingAnchor(
                        'app.searchInformation',
                        child: SwitchListTile(
                          title: Text(
                            hostSettingTitle('app.searchInformation'),
                          ),
                          value: settings.showInformation,
                          onChanged: (v) =>
                              save(settings.set('showInformation', v)),
                        ),
                      ),
                      SettingAnchor(
                        'app.searchEmpty',
                        child: SwitchListTile(
                          title: Text(hostSettingTitle('app.searchEmpty')),
                          value: settings.showEmpty,
                          onChanged: (v) => save(settings.set('showEmpty', v)),
                        ),
                      ),
                      for (final term in settings.history)
                        ListTile(
                          title: Text(term),
                          trailing: IconButton(
                            tooltip: ht('hDeleteSearchTerm424'),
                            icon: const Icon(Icons.close),
                            onPressed: () => save(settings.delete(term)),
                          ),
                        ),
                      SettingAnchor(
                        'app.clearSearch',
                        child: TextButton(
                          onPressed: () => save(settings.delete(null)),
                          child: Text(hostSettingTitle('app.clearSearch')),
                        ),
                      ),
                      ListTile(
                        subtitle: Text(
                          ht('hTheLatestSearchesAreStoredSeparatelyAnd682'),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
      );
    } else if (section == HostSettingsSection.library) {
      controls.addAll([
        ListTile(
          title: Text(ht('hRecordsAndContentManagement260')),
          subtitle: Text(ht('hEachSourceKeepsItsLatestHistoryEntries344')),
        ),
        _sources(context, ref, library: true),
      ]);
    } else if (section == HostSettingsSection.backup) {
      controls.addAll([
        SettingAnchor(
          'app.libraryBackup',
          child: ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(hostSettingTitle('app.libraryBackup')),
            subtitle: Text(ht('hLocalBackupScopeHint')),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const LibraryBackupScreen(),
              ),
            ),
          ),
        ),
        SettingAnchor(
          'app.export',
          child: ListTile(
            title: Text(hostSettingTitle('app.export')),
            subtitle: Text(
              ht('hExcludesAccountCredentialsServerAddressesAndDevice81'),
            ),
            onTap: () async {
              try {
                final registry = await ref.read(sourceRegistryProvider.future);
                final queue = await ref.read(sourceDownloadsProvider.future);
                final data = SourceBackup(
                  registry.store,
                  queue.persistence,
                  gallery: registry.gallery,
                ).export(preferences.toJson());
                await const MethodChannel(
                  'io.wowgallery.wowgallery/local_storage',
                ).invokeMethod('exportSettings', {
                  'json': jsonEncode(data),
                  'name': 'wowgallery-settings.json',
                });
              } catch (error) {
                if (context.mounted) {
                  showWowToast(
                    context,
                    sourceError(error),
                    tone: WowToastTone.error,
                  );
                }
              }
            },
          ),
        ),
        SettingAnchor(
          'app.import',
          child: ListTile(
            title: Text(hostSettingTitle('app.import')),
            onTap: () async {
              try {
                final raw = await const MethodChannel(
                  'io.wowgallery.wowgallery/local_storage',
                ).invokeMethod<String>('importSettings');
                if (raw == null || !context.mounted) return;
                if (raw.length > 2 * 1024 * 1024) {
                  throw FormatException(ht('hSettingsFileIsTooLarge435'));
                }
                final registry = await ref.read(sourceRegistryProvider.future);
                final queue = await ref.read(sourceDownloadsProvider.future);
                final backup = SourceBackup(
                  registry.store,
                  queue.persistence,
                  gallery: registry.gallery,
                );
                final value = backup.normalize(jsonMap(jsonDecode(raw)));
                if (!context.mounted) return;
                final accept = await showWowConfirmDialog(
                  context: context,
                  title: ht('hImportSettings167'),
                  message:
                      ht('hRestoreSourcesAndDownloadsCredentialsAndLocal273', [
                        jsonMaps(jsonMap(value['sources'])['instances']).length,
                        jsonMaps(value['downloads']).length,
                      ]),
                  confirmLabel: ht('hImport166'),
                );
                if (accept != true) return;
                await backup.import(value);
                await ref
                    .read(localPreferencesProvider.notifier)
                    .change(
                      (current) => LocalAppPreferences.fromJson(
                        SourceBackup.portablePreferences(
                          jsonMap(value['preferences']),
                        ),
                        current,
                      ),
                    );
                ref.invalidate(sourceDownloadsProvider);
              } catch (error) {
                if (context.mounted) {
                  showWowToast(
                    context,
                    sourceError(error),
                    tone: WowToastTone.error,
                  );
                }
              }
            },
          ),
        ),
      ]);
    } else if (section == HostSettingsSection.about) {
      controls.addAll([
        ListTile(
          title: const Text('WowGallery'),
          subtitle: Text(ht('hSourceSdk302', [pluginSdkVersion])),
        ),
        ListTile(
          title: Text(ht('hSourcePluginsUpdateIndependently304')),
          subtitle: Text(ht('hTheAppProvidesTheBrowsingInterfaceNative327')),
        ),
        SettingAnchor(
          'app.licenses',
          child: ListTile(
            title: Text(hostSettingTitle('app.licenses')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'WowGallery',
            ),
          ),
        ),
      ]);
    }
    return SourceScaffold(
      title: section == null ? ht('hSettings433') : labels[section]!,
      index: 4,
      showNavigation: section == null,
      actions: section == null
          ? [
              IconButton(
                tooltip: ht('hOpsSettingsSearch'),
                icon: const Icon(Icons.search),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsSearchScreen([
                      for (final s in HostSettingsSection.values)
                        SettingsSearchDestination(
                          labels[s]!,
                          descriptions[s]!,
                          icons[s]!,
                          (_) => HostSettings(section: s),
                          titleKey: labelKeys[s],
                          hintKey: descriptionKeys[s],
                          controls: [
                            for (final control in hostSettingControls)
                              if (control.page == s.name) control,
                            if (s == HostSettingsSection.browsing) ...[
                              ...gallerySettingControls,
                              ...videoSettingControls,
                            ],
                          ],
                          controlBuilder: (context, control, registry) =>
                              switch (control.page) {
                                'display' || 'reader' when registry != null =>
                                  GalleryDefaultsSettings(
                                    registry,
                                    reader: control.page == 'reader',
                                  ),
                                'video' when registry != null => VideoSettings(
                                  registry,
                                ),
                                _ => HostSettings(section: s),
                              },
                          keywords: [
                            for (final key
                                in hostSettingsSearchKeys[s.name] ?? <String>[])
                              ht(key),
                            if (s == HostSettingsSection.appearance) ...[
                              HostStrings.messages.language,
                              ht('hTheme668'),
                              ht('hDynamicColor178'),
                              ht('hFloatingNavBar'),
                            ],
                            if (s == HostSettingsSection.browsing) ...[
                              ht('hImagesAndReading504'),
                              ht('hBrowsingAndCards332'),
                              ht('hVideoBrowsing448'),
                            ],
                          ],
                        ),
                    ]),
                  ),
                ),
              ),
            ]
          : null,
      body: SettingsPageBody(children: controls),
    );
  }
}
