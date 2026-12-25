import 'source_identity_icon.dart';
import '../../core/host_strings.dart';
import 'download_file_name_setting.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/design_tokens.dart';
import '../../core/network/system_proxy.dart';
import '../../core/preferences.dart';
import '../../core/visual_quality_tier.dart';
import 'surface/surface_lab_screen.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/source_backup.dart';
import '../../shared/widgets/wow_components.dart';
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

class HostSettings extends ConsumerStatefulWidget {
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

  static Map<String, List<HostSettingsSection>> get groups {
    final isZh = HostStrings.locale.languageCode == 'zh';
    return {
      ht('hAppearanceAndBrowsing508'): [
        HostSettingsSection.appearance,
        HostSettingsSection.browsing,
      ],
      ht('hCapabilitySearch'): [HostSettingsSection.search],
      isZh ? '网络' : 'Network': [HostSettingsSection.network],
      ht('hLocalManagement60'): [
        HostSettingsSection.ingestion,
        HostSettingsSection.downloads,
        HostSettingsSection.library,
        HostSettingsSection.creators,
      ],
      ht('hDataAndManagement462'): [
        HostSettingsSection.privacy,
        HostSettingsSection.backup,
        HostSettingsSection.storage,
        HostSettingsSection.statistics,
        HostSettingsSection.activity,
      ],
      ht('hInstancesAndPlugins442'): [
        HostSettingsSection.sources,
        HostSettingsSection.capabilities,
      ],
      ht('hAbout227'): [
        HostSettingsSection.about,
        HostSettingsSection.diagnostics,
      ],
    };
  }

  @override
  ConsumerState<HostSettings> createState() => _HostSettingsState();
}

class _HostSettingsState extends ConsumerState<HostSettings> {
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<SettingsSearchDestination> _buildSearchDestinations() {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final destinations = <SettingsSearchDestination>[
      for (final s in HostSettingsSection.values)
        SettingsSearchDestination(
          HostSettings.labels[s]!,
          HostSettings.descriptions[s]!,
          HostSettings.icons[s]!,
          (_) => HostSettings(section: s),
          titleKey: HostSettings.labelKeys[s],
          hintKey: HostSettings.descriptionKeys[s],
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
                'video' when registry != null => VideoSettings(registry),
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
            if (s == HostSettingsSection.network) ...[
              '网络',
              '代理',
              'proxy',
              'network',
            ],
          ],
        ),
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
        SettingsSearchDestination(
          ht('hWowPaperSettings'),
          isZh ? '原生动态壁纸、静态轮换池与定时切换条件' : 'Native live wallpaper & rotation pool',
          Icons.wallpaper_outlined,
          (_) => const WowPaperSettingsScreen(),
          titleKey: 'hWowPaperSettings',
          keywords: const [
            'wowpaper',
            'wallpaper',
            '壁纸',
            '动态壁纸',
            '轮换',
            '原生功能',
            'native',
          ],
        ),
    ];
    return destinations;
  }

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
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final section = widget.section;
    final labels = HostSettings.labels;
    final descriptions = HostSettings.descriptions;
    final icons = HostSettings.icons;
    final groups = HostSettings.groups;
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
      final updates = SettingsLocation.isSearch(context)
          ? const <Object>[]
          : ref.watch(pluginUpdatesProvider).asData?.value ?? const <Object>[];
      final themeValue = switch (preferences.theme) {
        WowThemePreference.system => ht('hFollowSystem217'),
        WowThemePreference.light => ht('hLight378'),
        WowThemePreference.paper => '纸色',
        WowThemePreference.dark => ht('hDark436'),
        WowThemePreference.amoled => ht('hPureBlack125'),
      };
      final proxyValue = ht(switch (preferences.proxyMode) {
        ProxyMode.system => 'hFollowSystem217',
        ProxyMode.direct => 'hDirectConnection654',
        ProxyMode.manual => 'hManual454',
      });
      final isZh = HostStrings.locale.languageCode == 'zh';
      controls.addAll([
        for (final group in groups.entries) ...[
          SettingsGroup(
            group.key,
            children: [
              for (final section in group.value)
                SettingsMenuTile(
                  key: ValueKey('host-settings:${section.name}'),
                  icon: icons[section]!,
                  title: labels[section]!,
                  trailingValue: switch (section) {
                    HostSettingsSection.appearance => themeValue,
                    HostSettingsSection.network => proxyValue,
                    HostSettingsSection.privacy
                        when preferences.appLockEnabled =>
                      ht('hSettingsEnabled'),
                    HostSettingsSection.about => 'SDK $pluginSdkVersion',
                    _ => null,
                  },
                  badge:
                      section == HostSettingsSection.sources &&
                          updates.isNotEmpty
                      ? WowStatusBadge(
                          label: '${updates.length}',
                          color: WowDesignTokens.of(context).accent,
                        )
                      : null,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => HostSettings(section: section),
                    ),
                  ),
                ),
            ],
          ),
          if (!kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android &&
              group.value.contains(HostSettingsSection.network))
            SettingsGroup(
              isZh ? '原生功能' : 'Native Features',
              children: [
                SettingsMenuTile(
                  key: const ValueKey('host-settings:wowpaper'),
                  icon: Icons.wallpaper_outlined,
                  title: ht('hWowPaperSettings'),
                  subtitle: isZh
                      ? '视频与静态壁纸队列、定时轮换与触发条件'
                      : 'Video & static wallpaper queue and auto-rotation',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const WowPaperSettingsScreen(),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ]);
    } else if (section == HostSettingsSection.appearance) {
      controls.addAll([
        SettingsGroup(
          '',
          children: [
            SettingAnchor(
              'app.language',
              child: SettingsChoiceTile<String>(
                key: const ValueKey('locale-preference'),
                title: hostSettingTitle('app.language'),
                value: preferences.localePreference,
                options: {
                  'system': HostStrings.messages.followSystem,
                  'zh-Hans': '简体中文',
                  'en': 'English',
                },
                onChanged: (value) => update(
                  (current) => current.copyWith(localePreference: value),
                ),
              ),
            ),
            SettingAnchor(
              'app.theme',
              child: SettingsChoiceTile<WowThemePreference>(
                title: hostSettingTitle('app.theme'),
                value: preferences.theme,
                options: {
                  WowThemePreference.system: ht('hFollowSystem217'),
                  WowThemePreference.light: ht('hLight378'),
                  WowThemePreference.paper: '纸色',
                  WowThemePreference.dark: ht('hDark436'),
                  WowThemePreference.amoled: ht('hPureBlack125'),
                },
                onChanged: (value) =>
                    update((current) => current.copyWith(theme: value)),
              ),
            ),
            SettingsChoiceTile<VisualQualityOverride>(
              key: const ValueKey('visual-quality-tier'),
              title: '2D 材质与渲染分级',
              value: ref.watch(visualQualityOverrideProvider),
              options: const {
                VisualQualityOverride.auto: '自动',
                VisualQualityOverride.tier2High: '高质量 (Tier 2)',
                VisualQualityOverride.tier1Balanced: '均衡 (Tier 1)',
                VisualQualityOverride.tier0Lite: '极简 (Tier 0)',
              },
              onChanged: (value) => ref
                  .read(visualQualityOverrideProvider.notifier)
                  .setOverride(value),
            ),
          ],
        ),
        SettingsGroup(
          ht('hTheme668'),
          children: [
            SettingAnchor(
              'app.dynamicColor',
              child: SwitchListTile(
                title: Text(hostSettingTitle('app.dynamicColor')),
                subtitle: Text(
                  ht('hTheAppFollowsDeviceColorsSourcesRetain595'),
                ),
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
                onChanged: (v) => update(
                  (current) => current.copyWith(floatingNavigationBar: v),
                ),
              ),
            ),
            SettingsMenuTile(
              key: const ValueKey('host-settings:surface-lab'),
              icon: Icons.science_outlined,
              title: '架构能力实机验收台',
              trailingValue: 'QuickJS · Surface',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SurfaceLabScreen(),
                ),
              ),
            ),
          ],
        ),
      ]);
    } else if (section == HostSettingsSection.downloads) {
      controls.addAll([
        SettingsGroup(
          '',
          children: [
            SettingAnchor(
              'app.downloadConcurrency',
              child: SettingsChoiceTile<int>(
                title: hostSettingTitle('app.downloadConcurrency'),
                value: preferences.downloadConcurrency,
                options: {for (var n = 1; n <= 4; n++) n: '$n'},
                onChanged: (v) => update(
                  (current) => current.copyWith(downloadConcurrency: v),
                ),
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
          ],
        ),
        SettingsGroup(
          ht('hLocalManagement60'),
          children: [
            SettingAnchor(
              'app.downloadFolder',
              child: SwitchListTile(
                title: Text(hostSettingTitle('app.downloadFolder')),
                subtitle: Text(ht('hSaveSeparatelyBySourceWhenDisabled224')),
                value: preferences.downloadSingleFolder,
                onChanged: (v) => update(
                  (current) => current.copyWith(downloadSingleFolder: v),
                ),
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
          ],
        ),
        SettingsGroup(
          ht('hSettingsStorageTitle'),
          children: [
            SettingAnchor(
              'app.downloadQueue',
              child: ListTile(
                leading: const Icon(Icons.list_alt_outlined),
                title: Text(hostSettingTitle('app.downloadQueue')),
                subtitle: Text(
                  ht('hPauseResumeRetryFailuresAndRemoveCompleted619'),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () => context.push('/downloads'),
              ),
            ),
            SettingAnchor(
              'app.cache',
              child: ListTile(
                leading: const Icon(Icons.storage_outlined),
                title: Text(hostSettingTitle('app.cache')),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CacheSettings(),
                  ),
                ),
              ),
            ),
          ],
        ),
        SettingsFootnote(
          '${ht('hImageSaving501')} · ${ht('hHoldAnImageInDetailOrFullscreen546')}',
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
          ? const <Object>[]
          : ref.watch(pluginUpdatesProvider).asData?.value ?? const <Object>[];
      controls.addAll([
        SettingsGroup(
          '',
          children: [
            SettingAnchor(
              'app.plugins',
              child: SettingsMenuTile(
                icon: Icons.extension_outlined,
                title: hostSettingTitle('app.plugins'),
                subtitle: updates.isNotEmpty
                    ? ht('hPluginUpdatesAvailable17', [updates.length])
                    : ht('hSignedUpdatesPermissionsDisableAndRollback375'),
                badge: updates.isNotEmpty
                    ? WowStatusBadge(
                        label: '${updates.length}',
                        color: WowDesignTokens.of(context).accent,
                      )
                    : null,
                onTap: () => context.push('/plugins'),
              ),
            ),
            SettingsMenuTile(
              icon: Icons.checklist_outlined,
              title: labels[HostSettingsSection.capabilities]!,
              subtitle: descriptions[HostSettingsSection.capabilities],
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PluginCapabilityIndex(),
                ),
              ),
            ),
          ],
        ),
        ref
            .watch(sourceRegistryProvider)
            .when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => SourceFailure(error),
              data: (registry) {
                final tokens = WowDesignTokens.of(context);
                final instances = registry.store.instances;
                return SettingAnchor(
                  'app.sourceSwitcher',
                  child: SettingsGroup(
                    hostSettingTitle('app.sourceSwitcher'),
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
                      onPressed: () => showSourceSwitcher(context, registry),
                    ),
                    children: [
                      if (instances.isEmpty)
                        WowEmptyState(
                          icon: Icons.extension_outlined,
                          title: ht('hAddSourceInstance484'),
                        ),
                      for (final instance in instances)
                        ListTile(
                          leading: SourceIdentityIcon(instance.id),
                          title: Text(instance.name),
                          subtitle:
                              !instance.enabled ||
                                  !registry.packages.isEnabled(
                                    instance.pluginId,
                                  )
                              ? Text(
                                  ht('hOpsSourceDisabled'),
                                  style: TextStyle(color: tokens.danger),
                                )
                              : registry.accountNeedsLogin(instance.id)
                              ? Text(
                                  ht('hOpsSignInRequired'),
                                  style: TextStyle(color: tokens.warning),
                                )
                              : null,
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: tokens.muted,
                            size: 20,
                          ),
                          onTap: () => context.push(
                            '${sourcePath(instance.id)}/settings',
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
      ]);
    } else if (section == HostSettingsSection.browsing) {
      controls.addAll([
        ref
            .watch(sourceRegistryProvider)
            .when(
              data: (registry) => SettingsGroup(
                HostStrings.messages.hSettingsSearchAppDefaults,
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
                  SettingsMenuTile(
                    title: ht('hVideoBrowsing448'),
                    subtitle: ht('hDefaultMuteSpeedVersionAndPosition353'),
                    icon: Icons.play_circle_outline,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => VideoSettings(registry),
                      ),
                    ),
                  ),
                ],
              ),
              loading: () => const SizedBox.shrink(),
              error: (e, _) => SourceFailure(e),
            ),
        SettingsGroup(
          ht('hManageDisplayPreferencesBySource39'),
          footer: ht('hLayoutDensityCardInformationQualityAndHold87'),
          children: [_sources(context, ref)],
        ),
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
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SettingsGroup(
                        ht('hGlobalSearch405'),
                        children: [
                          SettingAnchor(
                            'app.searchSources',
                            child: ListTile(
                              leading: const Icon(
                                Icons.travel_explore_outlined,
                              ),
                              title: Text(
                                hostSettingTitle('app.searchSources'),
                              ),
                              subtitle: Text(
                                ht('hChangeThisInGlobalSearchFilters614'),
                              ),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                              ),
                              onTap: () => context.push('/search'),
                            ),
                          ),
                          ListTile(
                            leading: const Icon(Icons.image_search_outlined),
                            title: Text(ht('hImageSearchTitle')),
                            trailing: const Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                            ),
                            onTap: () => context.push('/image-search'),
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
                              onChanged: (v) =>
                                  save(settings.set('showEmpty', v)),
                            ),
                          ),
                        ],
                      ),
                      SettingsGroup(
                        ht('hRecordSearchHistory259'),
                        footer: ht(
                          'hTheLatestSearchesAreStoredSeparatelyAnd682',
                        ),
                        children: [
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
                            'app.clearSearch',
                            child: ListTile(
                              leading: Icon(
                                Icons.delete_sweep_outlined,
                                color: settings.history.isEmpty
                                    ? WowDesignTokens.of(context).muted
                                    : WowDesignTokens.of(context).danger,
                              ),
                              title: Text(
                                hostSettingTitle('app.clearSearch'),
                                style: TextStyle(
                                  color: settings.history.isEmpty
                                      ? WowDesignTokens.of(context).muted
                                      : WowDesignTokens.of(context).danger,
                                ),
                              ),
                              trailing: settings.history.isEmpty
                                  ? null
                                  : WowStatusBadge(
                                      label: '${settings.history.length}',
                                      color: WowDesignTokens.of(context).muted,
                                    ),
                              enabled: settings.history.isNotEmpty,
                              onTap: () async {
                                final confirmed = await showWowConfirmDialog(
                                  context: context,
                                  title: hostSettingTitle('app.clearSearch'),
                                  confirmLabel: ht('hClearSearchHistory384'),
                                  destructive: true,
                                );
                                if (confirmed == true) {
                                  await save(settings.delete(null));
                                  if (context.mounted) {
                                    showWowToast(
                                      context,
                                      ht('hCompleted589'),
                                      tone: WowToastTone.success,
                                    );
                                  }
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
      );
    } else if (section == HostSettingsSection.library) {
      controls.add(
        SettingsGroup(
          ht('hRecordsAndContentManagement260'),
          footer: ht('hEachSourceKeepsItsLatestHistoryEntries344'),
          children: [_sources(context, ref, library: true)],
        ),
      );
    } else if (section == HostSettingsSection.backup) {
      controls.addAll([
        SettingsGroup(
          '',
          children: [
            SettingAnchor(
              'app.libraryBackup',
              child: SettingsMenuTile(
                icon: Icons.photo_library_outlined,
                title: hostSettingTitle('app.libraryBackup'),
                subtitle: ht('hLocalBackupScopeHint'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const LibraryBackupScreen(),
                  ),
                ),
              ),
            ),
          ],
        ),
        SettingsGroup(
          ht('hBackupAndRestore57'),
          footer: ht('hExcludesAccountCredentialsServerAddressesAndDevice81'),
          children: [
            SettingAnchor(
              'app.export',
              child: ListTile(
                leading: const Icon(Icons.upload_file_outlined),
                title: Text(hostSettingTitle('app.export')),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () async {
                  try {
                    final registry = await ref.read(
                      sourceRegistryProvider.future,
                    );
                    final queue = await ref.read(
                      sourceDownloadsProvider.future,
                    );
                    final data = SourceBackup(
                      registry.store,
                      queue.persistence,
                      gallery: registry.gallery,
                    ).export(preferences.toJson());
                    final saved =
                        await const MethodChannel(
                          'io.wowgallery.wowgallery/local_storage',
                        ).invokeMethod<bool>('exportSettings', {
                          'json': jsonEncode(data),
                          'name': 'wowgallery-settings.json',
                        });
                    if (context.mounted && saved == true) {
                      showWowToast(
                        context,
                        ht('hCompleted589'),
                        tone: WowToastTone.success,
                      );
                    }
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
                leading: const Icon(Icons.download_outlined),
                title: Text(hostSettingTitle('app.import')),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () async {
                  try {
                    final raw = await const MethodChannel(
                      'io.wowgallery.wowgallery/local_storage',
                    ).invokeMethod<String>('importSettings');
                    if (raw == null || !context.mounted) return;
                    if (raw.length > 2 * 1024 * 1024) {
                      throw FormatException(ht('hSettingsFileIsTooLarge435'));
                    }
                    final registry = await ref.read(
                      sourceRegistryProvider.future,
                    );
                    final queue = await ref.read(
                      sourceDownloadsProvider.future,
                    );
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
                      message: ht(
                        'hRestoreSourcesAndDownloadsCredentialsAndLocal273',
                        [
                          jsonMaps(
                            jsonMap(value['sources'])['instances'],
                          ).length,
                          jsonMaps(value['downloads']).length,
                        ],
                      ),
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
                    if (context.mounted) {
                      showWowToast(
                        context,
                        ht('hCompleted589'),
                        tone: WowToastTone.success,
                      );
                    }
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
          ],
        ),
        ref
            .watch(sourceRegistryProvider)
            .when(
              loading: () => const SizedBox.shrink(),
              error: (_, _) => const SizedBox.shrink(),
              data: (registry) {
                final enabledSources = registry.store.instances
                    .where(
                      (i) =>
                          i.enabled &&
                          i.role == SourcePluginRole.content &&
                          registry.packages.isEnabled(i.pluginId),
                    )
                    .toList();
                if (enabledSources.isEmpty) return const SizedBox.shrink();
                return SettingsGroup(
                  ht('hSourceUserBackup'),
                  footer: ht('hSourceUserBackupPageHint'),
                  children: [
                    for (final instance in enabledSources)
                      ListTile(
                        leading: SourceIdentityIcon(instance.id),
                        title: Text(instance.name),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                        ),
                        onTap: () => context.push(
                          '${sourcePath(instance.id)}/settings/user-backup',
                        ),
                      ),
                  ],
                );
              },
            ),
      ]);
    } else if (section == HostSettingsSection.about) {
      final tokens = WowDesignTokens.of(context);
      controls.addAll([
        WowSurfaceCard(
          margin: const EdgeInsets.only(bottom: WowDesignTokens.space16),
          padding: const EdgeInsets.all(WowDesignTokens.space16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'WowGallery',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  WowStatusBadge(
                    label: ht('hSourceSdk302', [pluginSdkVersion]),
                    color: tokens.accent,
                  ),
                ],
              ),
              const SizedBox(height: WowDesignTokens.space8),
              Text(
                ht('hSourcePluginsUpdateIndependently304'),
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: WowDesignTokens.space4),
              Text(
                ht('hTheAppProvidesTheBrowsingInterfaceNative327'),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ],
          ),
        ),
        SettingsGroup(
          ht('hAbout227'),
          children: [
            SettingAnchor(
              'app.licenses',
              child: ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(hostSettingTitle('app.licenses')),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'WowGallery',
                ),
              ),
            ),
          ],
        ),
      ]);
    }
    final searchingInline = section == null && _searchQuery.trim().isNotEmpty;
    return SourceScaffold(
      title: section == null ? ht('hSettings433') : labels[section]!,
      titleWidget: section == null
          ? WowSearchBar(
              fieldKey: const ValueKey('settings-inline-search'),
              controller: _searchController,
              hintText: ht('hOpsSearchHint'),
              onChanged: (value) => setState(() => _searchQuery = value),
            )
          : null,
      index: 4,
      showNavigation: section == null,
      body: searchingInline
          ? SettingsInlineSearchBody(
              query: _searchQuery,
              destinations: _buildSearchDestinations(),
            )
          : SettingsPageBody(children: controls),
    );
  }
}
