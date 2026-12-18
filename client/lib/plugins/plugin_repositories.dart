import 'dart:convert';
import 'dart:io';
import 'distribution_policy.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'plugin_packages.dart';

class PluginRepositories {
  const PluginRepositories(this.packages, this.http);
  final PluginPackages packages;
  final Dio http;
  static const key = 'wowgallery_plugin_repositories_v1';
  static const legacyOfficial =
      'https://raw.githubusercontent.com/MUSH2077/wowgallery/main/plugins/repository/index.json';
  static const official =
      'https://raw.githubusercontent.com/MUSH2077/wowgallery-plugin-repo/main/index.json';

  // Earlier clients silently included the old URL when saving custom sources.
  // Neither that entry nor a missing preference is an opt-in to a new service.
  List<String> get urls =>
      (packages.preferences.getStringList(key) ?? <String>[])
          .where((url) => url != legacyOfficial)
          .toSet()
          .toList();
  static const checkKey = 'wowgallery_repository_auto_check_v2';
  static const revisionKey = 'wowgallery_repository_revision_v2';
  static const checkedKey = 'wowgallery_plugin_updates_checked_at_v2';
  static const updatesKey = 'wowgallery_plugin_updates_available_v2';
  bool get autoCheck => packages.preferences.getBool(checkKey) ?? true;
  int get revision => packages.preferences.getInt(revisionKey) ?? 0;
  Future<void> setAutoCheck(bool enabled) async {
    if (!await packages.preferences.setBool(checkKey, enabled)) {
      throw StateError('无法保存检查设置');
    }
    await invalidateUpdates();
  }

  Future<void> invalidateUpdates() async {
    final prefs = packages.preferences;
    if (!await prefs.setInt(revisionKey, revision + 1) ||
        !await prefs.remove(checkedKey) ||
        !await prefs.remove(updatesKey)) {
      throw StateError('无法清除检查记录');
    }
  }

  static bool _local(String host) {
    final ip = InternetAddress.tryParse(host);
    if (ip == null) return false;
    if (ip.isLoopback) return true;
    final b = ip.rawAddress;
    return b.length == 4 &&
        (b[0] == 10 ||
            b[0] == 192 && b[1] == 168 ||
            b[0] == 172 && b[1] >= 16 && b[1] <= 31);
  }

  static Uri packageUri(String url, String path) {
    final base = Uri.parse(url);
    if (!RegExp(r'^packages/[a-zA-Z0-9_.-]+\.wgp$').hasMatch(path)) {
      throw const FormatException('插件下载地址无效');
    }
    return base.resolve(path);
  }

  Future<List<int>> _get(Uri uri, int limit) async {
    if ((uri.scheme != 'https' &&
            !(uri.scheme == 'http' && _local(uri.host))) ||
        uri.hasFragment ||
        uri.hasQuery ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('仓库地址无效');
    }
    final response = await http.getUri<ResponseBody>(
      uri,
      options: Options(
        responseType: ResponseType.stream,
        followRedirects: false,
      ),
    );
    if (response.statusCode != 200) throw const FormatException('仓库未发布或暂时不可用');
    final bytes = <int>[];
    await for (final chunk in response.data!.stream) {
      bytes.addAll(chunk);
      if (bytes.length > limit) throw const FormatException('仓库响应超过大小限制');
    }
    return bytes;
  }

  // Parse the complete signed listing before offering any item to the user.
  Future<PluginRepositoryIndex> fetch(String url) async {
    final envelope = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(await _get(Uri.parse(url), 1500 * 1024))) as Map,
    );
    final index = await PluginRepositoryIndex.verify(envelope);
    DistributionPolicy.verifyPublisher(index.publisher, index.publicKey);
    if (url == official && index.publisher != DistributionPolicy.sites ||
        index.publisher == DistributionPolicy.base) {
      throw const FormatException('仓库发布者与固定身份不符');
    }
    final seen = <String>{};
    for (final item in index.plugins) {
      packageUri(url, item['url'] as String);
      final id = item['id'] as String;
      if (!seen.add(id) ||
          !RegExp(r'^[a-z][a-z0-9_.-]{0,63}$').hasMatch(id) ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(item['sha256'] as String)) {
        throw const FormatException('仓库中的插件条目无效');
      }
      Version.parse(item['version'] as String);
    }
    if (index.publisher == DistributionPolicy.sites) {
      final prefs = packages.preferences;
      const floorKey = 'wowgallery_sites_generation_v1';
      final previous = prefs.getInt(floorKey) ?? 0;
      if (index.generation < 1 || index.generation < previous) {
        throw const FormatException('插件索引版本过旧');
      }
      if (index.generation > previous &&
          !await prefs.setInt(floorKey, index.generation)) {
        throw StateError('无法记录仓库版本');
      }
    }
    return index;
  }

  Future<void> add(String url, PluginRepositoryIndex index) async {
    if (!packages.trusts(index.publisher, index.publicKey)) {
      throw PluginTrustRequired(
        index.publisher,
        PluginPackages.fingerprint(index.publicKey),
        {},
      );
    }
    await invalidateUpdates();
    final updated = {...urls, url}.toList();
    if (!await packages.preferences.setStringList(key, updated)) {
      throw StateError('仓库保存失败');
    }
  }

  Future<SourcePackage> install(
    String repositoryUrl,
    PluginRepositoryIndex index,
    Map<String, dynamic> item, {
    bool allowNewPermissions = false,
  }) async {
    if (!packages.trusts(index.publisher, index.publicKey)) {
      throw PluginTrustRequired(
        index.publisher,
        PluginPackages.fingerprint(index.publicKey),
        {},
      );
    }
    // Both the confirmation dialog and the download can outlive a subscription.
    if (!urls.contains(repositoryUrl)) {
      throw StateError('插件仓库已移除');
    }
    final started = revision;
    if (!index.plugins.contains(item) ||
        DistributionPolicy.baseIds.contains(item['id']) ||
        (repositoryUrl == official &&
            index.publisher != DistributionPolicy.sites) ||
        (index.publisher == DistributionPolicy.sites &&
            index.generation !=
                (packages.preferences.getInt(
                      'wowgallery_sites_generation_v1',
                    ) ??
                    0))) {
      throw const FormatException('插件不属于可安装的仓库版本');
    }
    final bytes = await _get(
      packageUri(repositoryUrl, item['url'] as String),
      4 * 1024 * 1024,
    );
    if (started != revision || !urls.contains(repositoryUrl)) {
      throw StateError('插件仓库已变更');
    }
    if (sha256.convert(bytes).toString() != item['sha256']) {
      throw const FormatException('插件内容摘要校验失败');
    }
    final package = SourcePackage.decode(bytes);
    if (package.manifest.publisher != index.publisher ||
        package.manifest.id != item['id'] ||
        package.manifest.version != item['version']) {
      throw const FormatException('插件身份与仓库索引不一致');
    }
    return packages.install(
      SignedPluginPackage(
        bytes,
        base64Decode(item['signature'] as String),
        index.publicKey,
      ),
      allowNewPermissions: allowNewPermissions,
      fromRepository: true,
    );
  }

  Future<void> remove(String url) async {
    await invalidateUpdates();
    if (!await packages.preferences.setStringList(
      key,
      urls.where((item) => item != url).toList(),
    )) {
      throw StateError('仓库保存失败');
    }
  }
}
