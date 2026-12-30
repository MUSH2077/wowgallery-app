import '../../plugins/playback_capabilities.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart' show SourceRegistry;
import '../../l10n/app_localizations_en.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/app_localizations_zh.dart';
import '../../l10n/host_messages.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

String _settingMessage(AppLocalizations locale, String key) => switch (key) {
  'language' => locale.language,
  'dataSaver' => locale.dataSaver,
  'dataSaverDescription' => locale.dataSaverDescription,
  'cacheTitle' => locale.cacheTitle,
  _ => resolveHostMessage(locale, key, const []),
};

/// The same labels identify the controls in their original pages and in search.
class SettingsSearchControl {
  const SettingsSearchControl(
    this.id,
    this.page,
    this.labelKey, {
    this.hintKey,
    this.aliases = const [],
    this.manualProxyOnly = false,
    this.feature,
  });
  final String id, page, labelKey;
  final String? hintKey;
  final List<String> aliases;
  final bool manualProxyOnly;
  final VideoFeature? feature;
  String get title => _settingMessage(HostStrings.messages, labelKey);
  String? get hint =>
      hintKey == null ? null : _settingMessage(HostStrings.messages, hintKey!);
  String get terms {
    final en = AppLocalizationsEn(), zh = AppLocalizationsZh();
    return [
      _settingMessage(en, labelKey),
      _settingMessage(zh, labelKey),
      if (hintKey != null) _settingMessage(en, hintKey!),
      if (hintKey != null) _settingMessage(zh, hintKey!),
      ...aliases,
    ].join(' ').toLowerCase();
  }
}

const hostSettingControls = <SettingsSearchControl>[
  SettingsSearchControl(
    'app.cacheBudget',
    'storage',
    'hOpsBudget',
    aliases: ['缓存预算', 'cache budget'],
  ),
  SettingsSearchControl('app.diagnostics', 'diagnostics', 'hOpsDiagnosticsOn'),
  SettingsSearchControl(
    'app.mapNewCreators',
    'creators',
    'hCreatorAdmissionMapping',
    hintKey: 'hCreatorAdmissionMappingHint',
  ),
  SettingsSearchControl(
    'app.mappingProvider',
    'creators',
    'hCreatorMappingProvider707',
    hintKey: 'hUseEnabledSourcesOnlyNoInstancesAre656',
  ),
  SettingsSearchControl(
    'app.language',
    'appearance',
    'language',
    aliases: ['语言', 'Language'],
  ),
  SettingsSearchControl(
    'app.theme',
    'appearance',
    'hTheme668',
    aliases: ['主题', '纯黑', 'light', 'dark', 'AMOLED'],
  ),
  SettingsSearchControl(
    'app.dynamicColor',
    'appearance',
    'hDynamicColor178',
    hintKey: 'hTheAppFollowsDeviceColorsSourcesRetain595',
  ),
  SettingsSearchControl(
    'app.floatingNav',
    'appearance',
    'hFloatingNavBar',
    hintKey: 'hFloatingNavBarHint',
    aliases: ['悬浮导航', '底栏', 'floating', 'navigation bar'],
  ),
  SettingsSearchControl(
    'app.appLock',
    'privacy',
    'hPrivacyAppLock',
    hintKey: 'hPrivacyAppLockHint',
    aliases: ['应用锁', '指纹', '生物识别', '密码锁', 'app lock', 'biometric'],
  ),
  SettingsSearchControl(
    'app.appLockTimeout',
    'privacy',
    'hPrivacyAppLockTimeout',
    aliases: ['重锁延时', '超时锁定', 'lock timeout'],
  ),
  SettingsSearchControl(
    'app.secureScreen',
    'privacy',
    'hPrivacySecureScreen',
    hintKey: 'hPrivacySecureScreenHint',
    aliases: ['防截屏', '禁止截屏', 'FLAG_SECURE', 'screenshot'],
  ),
  SettingsSearchControl(
    'app.incognitoMode',
    'privacy',
    'hPrivacyIncognito',
    hintKey: 'hPrivacyIncognitoHint',
    aliases: ['无痕', '隐私模式', 'incognito'],
  ),
  SettingsSearchControl(
    'app.doubleBackToExit',
    'privacy',
    'hPrivacyDoubleBackExit',
    hintKey: 'hPrivacyDoubleBackExitHint',
    aliases: ['双击返回', '误触退出', 'double back exit'],
  ),
  SettingsSearchControl(
    'app.ingestionAutoOffline',
    'ingestion',
    'hSettingsIngestionTitle',
    hintKey: 'hSettingsIngestionHint',
    aliases: ['入库设置', '自动离线', '离线入库', 'MediaStore', 'ingestion', 'offline'],
  ),
  SettingsSearchControl('app.cache', 'downloads', 'cacheTitle'),
  SettingsSearchControl(
    'app.downloadConcurrency',
    'downloads',
    'hConcurrentDownloads490',
  ),
  SettingsSearchControl(
    'app.downloadWifi',
    'downloads',
    'hDownloadOnlyOnUnmeteredNetworks283',
    aliases: ['Wi-Fi', 'wifi', '仅非计费网络'],
  ),
  SettingsSearchControl(
    'app.downloadFolder',
    'downloads',
    'hDownloadIntoOneFolder527',
    hintKey: 'hSaveSeparatelyBySourceWhenDisabled224',
  ),
  SettingsSearchControl(
    'app.downloadFilename',
    'downloads',
    'hDownloadFilename530',
    aliases: ['文件名模板', 'filename template'],
  ),
  SettingsSearchControl(
    'app.downloadQueue',
    'downloads',
    'hOpenDownloadQueue143',
    hintKey: 'hPauseResumeRetryFailuresAndRemoveCompleted619',
  ),
  SettingsSearchControl(
    'app.searchSources',
    'search',
    'hSourcesAndSearchTargets89',
    hintKey: 'hChangeThisInGlobalSearchFilters614',
  ),
  SettingsSearchControl(
    'app.recordSearch',
    'search',
    'hRecordSearchHistory259',
  ),
  SettingsSearchControl(
    'app.searchInformation',
    'search',
    'hShowPreviewInformation541',
  ),
  SettingsSearchControl('app.searchEmpty', 'search', 'hShowEmptyGroups538'),
  SettingsSearchControl('app.clearSearch', 'search', 'hClearSearchHistory384'),
  SettingsSearchControl(
    'app.plugins',
    'sources',
    'hPluginsAndRepositories103',
    hintKey: 'hSignedUpdatesPermissionsDisableAndRollback375',
  ),
  SettingsSearchControl(
    'app.sourceSwitcher',
    'sources',
    'hAddOrSwitchSource482',
  ),
  SettingsSearchControl(
    'app.libraryBackup',
    'backup',
    'hLibraryBackupAndRestore498',
    hintKey: 'hLocalBackupScopeHint',
  ),
  SettingsSearchControl(
    'app.export',
    'backup',
    'hExportSettingsAndDownloads163',
    hintKey: 'hExcludesAccountCredentialsServerAddressesAndDevice81',
  ),
  SettingsSearchControl(
    'app.import',
    'backup',
    'hImportSettingsAndDownloads168',
  ),
  SettingsSearchControl('app.licenses', 'about', 'hThirdPartyLicenses175'),
  SettingsSearchControl(
    'app.dataSaver',
    'network',
    'dataSaver',
    hintKey: 'dataSaverDescription',
  ),
  SettingsSearchControl(
    'app.proxyMode',
    'network',
    'hNetworkAndProxy512',
    aliases: [
      '系统代理',
      '直连',
      '手动代理',
      'system proxy',
      'direct connection',
      'manual proxy',
    ],
  ),
  SettingsSearchControl(
    'app.proxyHost',
    'network',
    'hProxyHost150',
    manualProxyOnly: true,
  ),
  SettingsSearchControl(
    'app.proxyPort',
    'network',
    'hProxyPort147',
    manualProxyOnly: true,
  ),
  SettingsSearchControl(
    'app.proxyExclusions',
    'network',
    'hExcludedAddresses358',
    hintKey: 'hOneDomainPerLineForExampleLocal346',
    manualProxyOnly: true,
  ),
  SettingsSearchControl(
    'app.proxyTest',
    'network',
    'hTestPixivConnection96',
    aliases: ['连接测试', 'network test'],
  ),
];

SettingsSearchControl hostSetting(String id) =>
    hostSettingControls.firstWhere((control) => control.id == id);
String hostSettingTitle(String id) => hostSetting(id).title;

bool searchableSettingField(Map<String, dynamic> field) =>
    field['key'] is String &&
    (field['key'] as String).isNotEmpty &&
    (field['label'] is String || field['labelKey'] is String) &&
    field['hidden'] != true &&
    field['visible'] != false &&
    SettingsSpec.supportedFieldTypes.contains(field['type']);

List<String> settingFieldLabels(
  Map<String, dynamic> field,
  PluginLocalization? catalog,
  String locale,
) => [
  catalog != null && field['labelKey'] is String
      ? catalog.text(
          field['labelKey'] as String,
          locale: locale,
          fallback: field['label'] as String? ?? '',
        )
      : field['label'] as String? ?? '',
  if (field['hintKey'] is String && catalog != null)
    catalog.text(
      field['hintKey'] as String,
      locale: locale,
      fallback: field['hint'] as String? ?? '',
    )
  else if (field['hint'] is String)
    field['hint'] as String,
];

/// Gallery pages and search share the existing preference keys and labels.
const gallerySettingLabels = <String, String>{
  'layout': 'hLayout85',
  'density': 'hImageDensityForCurrentOrientation153',
  'columns': 'hColumnsForCurrentOrientation154',
  'columnWidth': 'hTargetColumnWidthForAutomaticLayout677',
  'showTitle': 'hShowTitles536',
  'showCreator': 'hShowCreators542',
  'showMediaBadges': 'hBrowseMediaBadges',
  'showSourceBadge': 'hBrowseSourceBadge',
  'showLocalStatus': 'hBrowseLocalStatus',
  'showTime': 'hBrowseTime',
  'restrictedMask': 'hTapToRevealSensitiveContent543',
  'coverFit': 'hBrowseCoverFit',
  'previewQuality': 'hCardPreviewQuality293',
  'videoPreviewMode': 'hVideoLongPressPreview',
  'detailQuality': 'hIllustrationDetailQuality97',
  'mangaQuality': 'hMangaDetailQuality334',
  'fullscreenQuality': 'hDefaultFullscreenQuality410',
  'detailLayout': 'hDetailReadingDirection547',
  'readerMode': 'hBrowseReaderMode',
  'readerFit': 'hBrowseReaderFit',
  'readerBackground': 'hBrowseReaderBackground',
  'readerDoubleTap': 'hBrowseReaderDoubleTap',
  'readerDoubleTapScale': 'hViewerDoubleTapScale',
  'readerPageNumber': 'hBrowseReaderPageNumber',
  'longPressSaveDirect': 'hHoldToSaveCurrentPageDirectly630',
  'readerPageGap': 'hReaderPageGap',
  'readerAnimateTurn': 'hReaderAnimateTurn',
  'readerInvertVolume': 'hReaderInvertVolume',
  'readerEdgeWidth': 'hReaderEdgeWidth',
  'readerVolumeKeys': 'hMangaVolumeKeys',
  'readerTapZones': 'hMangaTapZones',
  'readerKeepScreenOn': 'hMangaKeepScreenOn',
  'readerRememberProgress': 'hBrowseReaderRemember',
  'readerClear': 'hBrowseReaderClear',
  'shareTemplate': 'hShareTextFormat204',
};
const gallerySettingHints = <String, String>{
  'longPressSaveDirect': 'hWhenDisabledShowPageSelectionSaveAll225',
  'readerVolumeKeys': 'hMangaVolumeKeysHint',
  'readerTapZones': 'hMangaTapZonesHint',
  'readerKeepScreenOn': 'hMangaKeepScreenOnHint',
  'readerClear': 'hBrowseReaderRetention',
  'shareTemplate': 'hSupports652',
};
String? gallerySettingHint(String key) {
  final message = gallerySettingHints[gallerySettingId(key)];
  return message == null ? null : ht(message);
}

String gallerySettingId(String key) => switch (key) {
  'densityPortrait' || 'densityLandscape' => 'density',
  'columnsPortrait' || 'columnsLandscape' => 'columns',
  _ => key,
};
String gallerySettingTitle(String key) =>
    ht(gallerySettingLabels[gallerySettingId(key)]!);
String gallerySettingPage(String key) => switch (key) {
  'shareTemplate' => 'sharing',
  'videoPreviewMode' => 'video',
  'previewQuality' ||
  'detailQuality' ||
  'fullscreenQuality' ||
  'readerBackground' ||
  'readerDoubleTap' ||
  'readerDoubleTapScale' ||
  'readerPageNumber' ||
  'longPressSaveDirect' => 'image',
  'mangaQuality' ||
  'detailLayout' ||
  'readerMode' ||
  'readerFit' ||
  'readerPageGap' ||
  'readerAnimateTurn' ||
  'readerInvertVolume' ||
  'readerEdgeWidth' ||
  'readerVolumeKeys' ||
  'readerTapZones' ||
  'readerKeepScreenOn' ||
  'readerRememberProgress' ||
  'readerClear' => 'manga',
  _ => 'display',
};
Iterable<SettingsSearchControl> get gallerySettingControls sync* {
  for (final entry in gallerySettingLabels.entries) {
    yield SettingsSearchControl(
      'gallery:${entry.key}',
      gallerySettingPage(entry.key),
      entry.value,
      hintKey: gallerySettingHints[entry.key],
      aliases: switch (entry.key) {
        'videoPreviewMode' => ['预览设置', '封面', '预览播放', 'preview settings'],
        'longPressSaveDirect' => ['长按保存', 'long press save'],
        'fullscreenQuality' => ['继承默认画质', 'inherit default quality'],
        _ => const [],
      },
    );
  }
}

bool declaresVideoOverlay(
  SourceDescription? description, {
  required bool danmaku,
}) => PlaybackCapabilities(
  description,
).has(danmaku ? VideoFeature.danmaku : VideoFeature.segments);

/// Global defaults aggregate enabled instances. Instance controls never
/// borrow another source's tracks. This lookup cannot initiate a describe.
bool offersVideoSetting(
  SourceRegistry registry,
  String? instance,
  VideoFeature feature,
) {
  final packages = registry.packages;
  if (instance == null && feature == VideoFeature.formats) return true;
  final ids = packages.pluginIds;
  return registry.store.metadataInstances.any(
    (source) =>
        (instance == null || source.id == instance) &&
        source.enabled &&
        ids.contains(source.pluginId) &&
        packages.isEnabled(source.pluginId) &&
        PlaybackCapabilities(
          registry.cachedDescription(source.id),
        ).has(feature),
  );
}

bool hasCatalogVideoSettings(SourceDescription? description) =>
    PlaybackCapabilities(description).has(VideoFeature.formats);

const catalogVideoSettingLabels = <String, String>{
  'formatHeight': 'hVideoDefaultResolution',
  'formatHeightCellular': 'hVideoResolutionCellular',
  'videoCodec': 'hVideoCodec',
  'preferHdr': 'hVideoPreferHdr',
  'formatAudio': 'hVideoDefaultAudio',
};
const videoSettingLabels = <String, String>{
  'verticalFeed': 'hVideoVerticalFeed',
  'backgroundAudio': 'hVideoBackgroundAudio',
  'playOrder': 'hVideoPlayOrder',
  'subtitleScale': 'hVideoSubtitleScale',
  'subtitleBackground': 'hVideoSubtitleBackground',
  'muted': 'hMuteByDefault352',
  'rememberProgress': 'hRememberPlaybackPosition261',
  'speed': 'hDefaultSpeed351',
  'longPressSpeed': 'hVideoLongPressSpeed',
  'seekStepSeconds': 'hVideoSeekStep',
  'endAction': 'hVideoEndAction',
  'version': 'hDefaultVersion350',
  ...catalogVideoSettingLabels,
  'danmakuDefaultOn': 'hVideoDanmakuDefaultOn',
  'danmakuStyle': 'hVideoDanmakuSettings',
  'communitySegmentsMode': 'hVideoCommunityMode',
  'clearProgress': 'hClearPlaybackPositions380',
};
const videoResetControl = SettingsSearchControl(
  'video:inherit',
  'video',
  'hInheritAppVideoDefaultsAgain247',
);
Iterable<SettingsSearchControl> get videoSettingControls => [
  ...videoControlsFor(),
  const SettingsSearchControl(
    'video:autoPictureInPicture',
    'video',
    'hPlayerAutoPictureInPicture',
  ),
];

VideoFeature? _requirement(String key) => switch (key) {
  'danmakuDefaultOn' || 'danmakuStyle' => VideoFeature.danmaku,
  'communitySegmentsMode' => VideoFeature.segments,
  'subtitleBackground' || 'subtitleScale' => VideoFeature.subtitles,
  _ => catalogVideoSettingLabels.containsKey(key) ? VideoFeature.formats : null,
};

Iterable<SettingsSearchControl> videoControlsFor({
  PlaybackCapabilities? playback,
}) sync* {
  for (final entry in videoSettingLabels.entries) {
    final feature = _requirement(entry.key);
    if (feature != null && playback != null && !playback.has(feature)) continue;
    yield SettingsSearchControl(
      'video:${entry.key}',
      'video',
      entry.value,
      feature: feature,
    );
  }
}

/// Compatibility for callers that expose group aliases, derived from controls.
Map<String, List<String>> get hostSettingsSearchKeys => {
  'storage': ['hOpsStorage'],
  'statistics': ['hOpsStatistics'],
  'activity': ['hOpsActivity'],
  'diagnostics': ['hOpsDiagnostics'],
  'capabilities': ['hOpsCapabilities'],
  for (final page in hostSettingControls.map((control) => control.page).toSet())
    page: [
      for (final control in hostSettingControls.where(
        (control) => control.page == page,
      ))
        control.labelKey,
    ],
  'browsing': [
    for (final control in [...gallerySettingControls, ...videoSettingControls])
      control.labelKey,
  ],
};
