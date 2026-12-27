import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/preference_store.dart';
export 'package:wowgallery/core/preference_store.dart';

const defaultEmulatorBaseUrl = 'http://10.0.2.2:8818';

class AppConfig {
  const AppConfig({required this.baseUrl});

  factory AppConfig.empty() => const AppConfig(baseUrl: '');

  final String baseUrl;

  bool get isConfigured => baseUrl.trim().isNotEmpty;
}

class AppConfigStore {
  AppConfigStore(this._prefs);

  static const _baseUrlKey = 'wowgallery_base_url';

  final SharedPreferences _prefs;

  AppConfig load() {
    return AppConfig(baseUrl: _prefs.getString(_baseUrlKey) ?? '');
  }

  Future<void> save(AppConfig config) async {
    await _prefs.setString(_baseUrlKey, normalizeBaseUrl(config.baseUrl));
  }

  Future<void> clear() async {
    await _prefs.remove(_baseUrlKey);
  }
}

String normalizeBaseUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    return '';
  }
  final parsed = Uri.tryParse(trimmed);
  final withScheme = parsed?.hasScheme == true ? trimmed : 'http://$trimmed';
  return withScheme.endsWith('/')
      ? withScheme.substring(0, withScheme.length - 1)
      : withScheme;
}

String? validateServerBaseUrl(String value) {
  final normalized = normalizeBaseUrl(value);
  if (normalized.isEmpty) return '请输入服务端地址';

  final uri = Uri.tryParse(normalized);
  if (uri == null ||
      !uri.hasScheme ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return '服务端地址必须是完整的 HTTP 或 HTTPS 地址';
  }
  if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
    return '服务端地址不能包含账号、查询参数或片段';
  }
  if (uri.path.isNotEmpty && uri.path != '/') {
    return '请输入服务端根地址，不要附加 /api/v1 或其他路径';
  }
  if (uri.port == 13000) {
    return '13000 是管理网页端口；移动客户端请连接后端 API 端口 8818';
  }
  return null;
}

final appConfigStoreProvider = Provider<AppConfigStore>((ref) {
  return AppConfigStore(ref.watch(sharedPreferencesProvider));
});

class AppConfigController extends Notifier<AppConfig> {
  @override
  AppConfig build() {
    return ref.watch(appConfigStoreProvider).load();
  }

  Future<void> saveBaseUrl(String baseUrl) async {
    final next = AppConfig(baseUrl: normalizeBaseUrl(baseUrl));
    await ref.read(appConfigStoreProvider).save(next);
    state = next;
  }

  Future<void> clear() async {
    await ref.read(appConfigStoreProvider).clear();
    state = AppConfig.empty();
  }
}

final appConfigProvider = NotifierProvider<AppConfigController, AppConfig>(
  AppConfigController.new,
);
