import 'mood_presets.dart';
import 'haptics.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'preference_store.dart';
import 'network/system_proxy.dart';
import 'local_write_queue.dart';

enum WowThemePreference {
  system,
  light,
  paper,
  dark,
  amoled,
  darkroom,
  deepDarkroom,
}

T _enumValue<T extends Enum>(List<T> values, Object? raw, T fallback) {
  final name = raw is String ? raw : null;
  return values.where((value) => value.name == name).firstOrNull ?? fallback;
}

List<String> _stringList(Object? raw, List<String> fallback) {
  if (raw is! List) return fallback;
  return raw
      .map((value) => '$value'.trim())
      .where((value) => value.isNotEmpty)
      .toList(growable: false);
}

class LocalAppPreferences {
  const LocalAppPreferences({
    required this.showAiBadge,
    required this.pageSize,
    required this.theme,
    required this.dynamicColor,
    required this.proxyMode,
    required this.manualProxyHost,
    required this.manualProxyPort,
    required this.proxyExclusions,
    required this.downloadConcurrency,
    required this.downloadWifiOnly,
    required this.downloadSingleFolder,
    required this.downloadFileNameTemplate,
    this.localePreference = 'system',
    this.dataSaver = false,
    this.floatingNavigationBar = true,
    this.appLockEnabled = false,
    this.appLockTimeoutSeconds = 60,
    this.secureScreen = false,
    this.incognitoMode = false,
    this.hapticsEnabled = true,
    this.hapticsIntensity = HapticIntensity.medium,
    this.fixedAccent = 0,
    this.rememberBrowsePinch = false,
    this.doubleBackToExit = false,
  });

  static const appLockTimeoutOptions = [0, 60, 300, 900];

  factory LocalAppPreferences.fromJson(
    Map<String, dynamic>? json,
    LocalAppPreferences fallback,
  ) {
    if (json == null) return fallback;
    final rawLockTimeout = (json['appLockTimeoutSeconds'] as num?)?.toInt();
    return LocalAppPreferences(
      localePreference:
          const {'system', 'zh-Hans', 'en'}.contains(json['localePreference'])
          ? json['localePreference'] as String
          : fallback.localePreference,
      dataSaver: json['dataSaver'] as bool? ?? fallback.dataSaver,
      floatingNavigationBar:
          json['floatingNavigationBar'] as bool? ??
          fallback.floatingNavigationBar,
      appLockEnabled:
          json['appLockEnabled'] as bool? ?? fallback.appLockEnabled,
      appLockTimeoutSeconds: appLockTimeoutOptions.contains(rawLockTimeout)
          ? rawLockTimeout!
          : fallback.appLockTimeoutSeconds,
      secureScreen: json['secureScreen'] as bool? ?? fallback.secureScreen,
      incognitoMode: json['incognitoMode'] as bool? ?? fallback.incognitoMode,
      hapticsEnabled: json['hapticsEnabled'] is bool
          ? json['hapticsEnabled'] as bool
          : fallback.hapticsEnabled,
      hapticsIntensity: _enumValue(
        HapticIntensity.values,
        json['hapticsIntensity'],
        fallback.hapticsIntensity,
      ),
      fixedAccent: accentPalette.containsKey(json['fixedAccent'])
          ? json['fixedAccent'] as int
          : 0,
      rememberBrowsePinch: json['rememberBrowsePinch'] is bool
          ? json['rememberBrowsePinch'] as bool
          : fallback.rememberBrowsePinch,
      doubleBackToExit:
          json['doubleBackToExit'] as bool? ?? fallback.doubleBackToExit,
      showAiBadge: json['showAiBadge'] as bool? ?? fallback.showAiBadge,
      pageSize: ((json['pageSize'] as num?)?.toInt() ?? fallback.pageSize)
          .clamp(10, 60),
      theme: _enumValue(
        WowThemePreference.values,
        json['theme'],
        fallback.theme,
      ),
      dynamicColor: json['dynamicColor'] as bool? ?? fallback.dynamicColor,
      proxyMode: _enumValue(
        ProxyMode.values,
        json['proxyMode'],
        fallback.proxyMode,
      ),
      manualProxyHost:
          json['manualProxyHost'] as String? ?? fallback.manualProxyHost,
      manualProxyPort:
          ((json['manualProxyPort'] as num?)?.toInt() ??
                  fallback.manualProxyPort)
              .clamp(1, 65535),
      proxyExclusions: _stringList(
        json['proxyExclusions'],
        fallback.proxyExclusions,
      ),
      downloadConcurrency:
          ((json['downloadConcurrency'] as num?)?.toInt() ??
                  fallback.downloadConcurrency)
              .clamp(1, 4),
      downloadWifiOnly:
          json['downloadWifiOnly'] as bool? ?? fallback.downloadWifiOnly,
      downloadSingleFolder:
          json['downloadSingleFolder'] as bool? ??
          fallback.downloadSingleFolder,
      downloadFileNameTemplate:
          json['downloadFileNameTemplate'] as String? ??
          fallback.downloadFileNameTemplate,
    );
  }

  final bool showAiBadge;
  final int pageSize;
  final WowThemePreference theme;
  final bool dynamicColor;
  final ProxyMode proxyMode;
  final String manualProxyHost;
  final int manualProxyPort;
  final List<String> proxyExclusions;
  final int downloadConcurrency;
  final bool downloadWifiOnly;
  final bool downloadSingleFolder;
  final String downloadFileNameTemplate;
  final String localePreference;
  final bool dataSaver;
  final bool floatingNavigationBar;
  final bool appLockEnabled;
  final int appLockTimeoutSeconds;
  final bool secureScreen;
  final bool incognitoMode;
  final bool hapticsEnabled;
  final HapticIntensity hapticsIntensity;
  final int fixedAccent;
  final bool rememberBrowsePinch;
  final bool doubleBackToExit;

  LocalAppPreferences copyWith({
    bool? showAiBadge,
    int? pageSize,
    WowThemePreference? theme,
    bool? dynamicColor,
    ProxyMode? proxyMode,
    String? manualProxyHost,
    int? manualProxyPort,
    List<String>? proxyExclusions,
    int? downloadConcurrency,
    bool? downloadWifiOnly,
    bool? downloadSingleFolder,
    String? downloadFileNameTemplate,
    String? localePreference,
    bool? dataSaver,
    bool? floatingNavigationBar,
    bool? appLockEnabled,
    int? appLockTimeoutSeconds,
    bool? secureScreen,
    bool? incognitoMode,
    bool? hapticsEnabled,
    HapticIntensity? hapticsIntensity,
    int? fixedAccent,
    bool? rememberBrowsePinch,
    bool? doubleBackToExit,
  }) {
    return LocalAppPreferences(
      localePreference: localePreference ?? this.localePreference,
      dataSaver: dataSaver ?? this.dataSaver,
      floatingNavigationBar:
          floatingNavigationBar ?? this.floatingNavigationBar,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      appLockTimeoutSeconds:
          appLockTimeoutSeconds ?? this.appLockTimeoutSeconds,
      secureScreen: secureScreen ?? this.secureScreen,
      incognitoMode: incognitoMode ?? this.incognitoMode,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      hapticsIntensity: hapticsIntensity ?? this.hapticsIntensity,
      fixedAccent: fixedAccent ?? this.fixedAccent,
      rememberBrowsePinch: rememberBrowsePinch ?? this.rememberBrowsePinch,
      doubleBackToExit: doubleBackToExit ?? this.doubleBackToExit,
      showAiBadge: showAiBadge ?? this.showAiBadge,
      pageSize: pageSize ?? this.pageSize,
      theme: theme ?? this.theme,
      dynamicColor: dynamicColor ?? this.dynamicColor,
      proxyMode: proxyMode ?? this.proxyMode,
      manualProxyHost: manualProxyHost ?? this.manualProxyHost,
      manualProxyPort: manualProxyPort ?? this.manualProxyPort,
      proxyExclusions: proxyExclusions ?? this.proxyExclusions,
      downloadConcurrency: downloadConcurrency ?? this.downloadConcurrency,
      downloadWifiOnly: downloadWifiOnly ?? this.downloadWifiOnly,
      downloadSingleFolder: downloadSingleFolder ?? this.downloadSingleFolder,
      downloadFileNameTemplate:
          downloadFileNameTemplate ?? this.downloadFileNameTemplate,
    );
  }

  Map<String, dynamic> toJson() => {
    'localePreference': localePreference,
    'dataSaver': dataSaver,
    'floatingNavigationBar': floatingNavigationBar,
    'appLockEnabled': appLockEnabled,
    'appLockTimeoutSeconds': appLockTimeoutSeconds,
    'secureScreen': secureScreen,
    'incognitoMode': incognitoMode,
    'hapticsEnabled': hapticsEnabled,
    'hapticsIntensity': hapticsIntensity.name,
    'fixedAccent': fixedAccent,
    'rememberBrowsePinch': rememberBrowsePinch,
    'doubleBackToExit': doubleBackToExit,
    'showAiBadge': showAiBadge,
    'pageSize': pageSize,
    'theme': theme.name,
    'dynamicColor': dynamicColor,
    'proxyMode': proxyMode.name,
    'manualProxyHost': manualProxyHost,
    'manualProxyPort': manualProxyPort,
    'proxyExclusions': proxyExclusions,
    'downloadConcurrency': downloadConcurrency,
    'downloadWifiOnly': downloadWifiOnly,
    'downloadSingleFolder': downloadSingleFolder,
    'downloadFileNameTemplate': downloadFileNameTemplate,
  };
}

Map<String, dynamic>? _readSection(SharedPreferences prefs, String key) {
  final raw = readLocalPreference<String>(prefs, key);
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

T _legacyEnum<T extends Enum>(
  SharedPreferences prefs,
  List<T> values,
  String key,
  T fallback,
) {
  final name = prefs.getString(key);
  return values.where((value) => value.name == name).firstOrNull ?? fallback;
}

LocalAppPreferences loadLocalAppPreferences(SharedPreferences prefs) {
  final legacy = LocalAppPreferences(
    showAiBadge: prefs.getBool('wowgallery_remote_show_ai_badge') ?? true,
    pageSize: (prefs.getInt('wowgallery_remote_page_size') ?? 30).clamp(10, 60),
    theme: _legacyEnum(
      prefs,
      WowThemePreference.values,
      'wowgallery_theme_mode',
      WowThemePreference.system,
    ),
    dynamicColor: prefs.getBool('wowgallery_dynamic_color') ?? true,
    proxyMode: _legacyEnum(
      prefs,
      ProxyMode.values,
      'wowgallery_proxy_mode',
      ProxyMode.system,
    ),
    manualProxyHost: prefs.getString('wowgallery_proxy_manual_host') ?? '',
    manualProxyPort: (prefs.getInt('wowgallery_proxy_manual_port') ?? 7890)
        .clamp(1, 65535),
    proxyExclusions:
        prefs.getStringList('wowgallery_proxy_exclusions') ?? const [],
    downloadConcurrency: (prefs.getInt('wowgallery_download_concurrency') ?? 2)
        .clamp(1, 4),
    downloadWifiOnly: prefs.getBool('wowgallery_download_wifi_only') ?? false,
    downloadSingleFolder:
        prefs.getBool('wowgallery_download_single_folder') ?? false,
    downloadFileNameTemplate:
        prefs.getString('wowgallery_download_filename_template') ??
        '{source}_{workId}_{page}',
  );
  return LocalAppPreferences.fromJson(
    _readSection(prefs, 'wowgallery_preferences_local_v1'),
    legacy,
  );
}

/// Fast read-only helper for stores that hold only `SharedPreferences`
/// (browsing history, global search history, reader progress, video progress).
bool isGlobalIncognitoEnabled(SharedPreferences prefs) =>
    _readSection(prefs, 'wowgallery_preferences_local_v1')?['incognitoMode'] ==
    true;

class LocalAppPreferencesController extends Notifier<LocalAppPreferences> {
  final _writes = LocalWriteQueue();
  @override
  LocalAppPreferences build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final value = loadLocalAppPreferences(prefs);
    WowHaptics.configure(
      enabled: value.hapticsEnabled,
      intensity: value.hapticsIntensity,
    );
    return value;
  }

  /// Explicit whole-document replacement for imports and existing API callers.
  Future<void> update(LocalAppPreferences value) => replace(value);
  Future<void> replace(LocalAppPreferences value) =>
      _writes.run(() => _apply(value));

  /// Evaluate inside the queue, against the last successfully committed state.
  Future<void> change(
    LocalAppPreferences Function(LocalAppPreferences) change,
  ) => _writes.run(() => _apply(change(state)));

  Future<void> _apply(LocalAppPreferences value) async {
    final previous = state;
    await _persist(ref.read(sharedPreferencesProvider), value, previous);
    if (previous.proxyMode != value.proxyMode ||
        previous.manualProxyHost != value.manualProxyHost ||
        previous.manualProxyPort != value.manualProxyPort ||
        !listEquals(previous.proxyExclusions, value.proxyExclusions)) {
      await SystemProxyManager.instance.configure(
        ProxyConfiguration(
          mode: value.proxyMode,
          manual: SystemProxySettings(
            host: value.manualProxyHost,
            port: value.manualProxyPort,
            exclusionList: value.proxyExclusions,
          ),
        ),
      );
    }
    state = value;
    WowHaptics.configure(
      enabled: value.hapticsEnabled,
      intensity: value.hapticsIntensity,
    );
  }

  Future<void> _persist(
    SharedPreferences prefs,
    LocalAppPreferences value,
    LocalAppPreferences confirmed,
  ) async {
    // The complete JSON document is authoritative. Compatibility mirrors commit
    // first, and are compensated on failure before another update can run.
    if (_readSection(prefs, 'wowgallery_preferences_local_v1') == null) {
      // Freeze legacy-only settings before changing mirrors. Even a failed
      // compensation must leave one complete authoritative restart snapshot.
      await commitLocalPreference(
        prefs,
        'wowgallery_preferences_local_v1',
        jsonEncode(confirmed.toJson()),
      );
    }
    final next = <String, Object>{
      'wowgallery_remote_show_ai_badge': value.showAiBadge,
      'wowgallery_remote_page_size': value.pageSize,
      'wowgallery_theme_mode': value.theme.name,
      'wowgallery_dynamic_color': value.dynamicColor,
      'wowgallery_proxy_mode': value.proxyMode.name,
      'wowgallery_proxy_manual_host': value.manualProxyHost,
      'wowgallery_proxy_manual_port': value.manualProxyPort,
      'wowgallery_proxy_exclusions': value.proxyExclusions,
      'wowgallery_download_concurrency': value.downloadConcurrency,
      'wowgallery_download_wifi_only': value.downloadWifiOnly,
      'wowgallery_download_single_folder': value.downloadSingleFolder,
      'wowgallery_download_filename_template': value.downloadFileNameTemplate,
      'wowgallery_preferences_local_v1': jsonEncode(value.toJson()),
    };
    final previous = {
      for (final key in next.keys) key: readLocalPreference<Object>(prefs, key),
    };
    final attempted = <String>[];
    try {
      for (final entry in next.entries) {
        final old = previous[entry.key], value = entry.value;
        if (old is List<String> && value is List<String>
            ? listEquals(old, value)
            : old == value) {
          continue;
        }
        attempted.add(entry.key);
        await commitLocalPreference(prefs, entry.key, entry.value);
      }
    } catch (error) {
      Object? recoveryError;
      for (final key in attempted.reversed) {
        try {
          await commitLocalPreference(prefs, key, previous[key]);
        } catch (failure) {
          recoveryError ??= failure;
        }
      }
      if (recoveryError != null) throw PartialLocalSaveFailure(error);
      rethrow;
    }
  }
}

final localPreferencesProvider =
    NotifierProvider<LocalAppPreferencesController, LocalAppPreferences>(
      LocalAppPreferencesController.new,
    );
