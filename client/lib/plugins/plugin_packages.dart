import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:pub_semver/pub_semver.dart';

import 'plugin_runtime.dart';
import 'video_playback_trace.dart';
import 'distribution_policy.dart';

part 'plugin_removal.dart';
part 'local_plugin_file.dart';

class SourcePackage {
  const SourcePackage(this.manifest, this.source, {this.runtime = 'd4rt'});
  final PluginManifest manifest;
  final String source;
  final String runtime;

  bool get isJsRuntime => runtime == 'js-0.1';

  static Map<String, dynamic> _normalizeJsManifest(Map<String, dynamic> raw) {
    final normalized = <String, dynamic>{...raw};
    normalized.putIfAbsent('sdkMajor', () => 1);
    normalized.putIfAbsent('publisher', () => 'local-js-dev');
    normalized.putIfAbsent('category', () => 'online');
    // PluginManifest validates entry == 'main.dart'; runtime == 'js-0.1'
    // governs actual index.js script loading and QuickJS dispatch.
    normalized['entry'] = 'main.dart';
    final rawPerms = raw['permissions'];
    if (rawPerms is Map) {
      final domains = <String>{
        if (normalized['domains'] is List)
          ...(normalized['domains'] as List).whereType<String>(),
      };
      if (rawPerms['domains'] is List) {
        domains.addAll((rawPerms['domains'] as List).whereType<String>());
      }
      final net = rawPerms['network'];
      if (net is Map && net['origins'] is List) {
        for (final origin in (net['origins'] as List).whereType<String>()) {
          final host = Uri.tryParse(origin)?.host;
          if (host != null && host.isNotEmpty) {
            domains.add(host);
          }
        }
      }
      normalized['domains'] = domains.toList();
      final mappedPerms = <String>{};
      if (domains.isNotEmpty || net != null) {
        mappedPerms.add('http');
      }
      final caps = rawPerms['capabilities'];
      if (caps is List) {
        for (final cap in caps.whereType<String>()) {
          final mapped = cap == 'network' ? 'http' : cap;
          if (PluginManifest.allowedPermissions.contains(mapped)) {
            mappedPerms.add(mapped);
          }
        }
      }
      normalized['permissions'] = mappedPerms.toList();
    }
    return normalized;
  }

  factory SourcePackage.decode(List<int> bytes) {
    if (bytes.length > 4 * 1024 * 1024) {
      throw const FormatException('插件包超过大小限制');
    }
    final files = ZipDecoder().decodeBytes(bytes);
    if (files.length != 2 ||
        files.any((file) => !file.isFile || file.size > 2 * 1024 * 1024) ||
        files.map((file) => file.name).toSet().length != 2 ||
        !files.any((file) => file.name == 'manifest.json')) {
      throw const FormatException(
        '插件包仅允许 manifest.json 和主入口脚本（main.dart / index.js）',
      );
    }
    final manifestText = utf8.decode(files.findFile('manifest.json')!.content);
    final rawManifest = jsonMap(jsonDecode(manifestText));
    final runtime = '${rawManifest['runtime'] ?? 'd4rt'}';
    if (runtime == 'js-0.1') {
      final jsFile = files.findFile('index.js');
      if (jsFile == null) {
        throw const FormatException('js-0.1 插件包必须包含 manifest.json 和 index.js');
      }
      final source = utf8.decode(jsFile.content);
      return SourcePackage(
        PluginManifest.fromJson(_normalizeJsManifest(rawManifest)),
        source,
        runtime: 'js-0.1',
      );
    }
    final dartFile = files.findFile('main.dart');
    if (dartFile == null) {
      throw const FormatException('插件包仅允许 manifest.json 和 main.dart');
    }
    final source = utf8.decode(dartFile.content);
    return SourcePackage(
      PluginManifest.fromJson(rawManifest),
      source,
      runtime: 'd4rt',
    );
  }
}

class SignedPluginPackage {
  SignedPluginPackage(List<int> bytes, List<int> signature, List<int> publicKey)
    : bytes = Uint8List.fromList(bytes),
      signature = List.unmodifiable(signature),
      publicKey = List.unmodifiable(publicKey);
  final Uint8List bytes;
  final List<int> signature, publicKey;
}

class PluginTrustRequired implements Exception {
  const PluginTrustRequired(this.publisher, this.fingerprint, this.permissions);
  final String publisher, fingerprint;
  final Set<String> permissions;
}

class PluginPermissionRequired implements Exception {
  const PluginPermissionRequired(
    this.permissions, {
    this.recoveryUnavailable = false,
  });
  final Set<String> permissions;
  final bool recoveryUnavailable;
}

/// The foreground registry and repository views share one preferences object.
/// Serialize short state changes only. Downloads, validation and prompts stay
/// outside this queue so a pending request can still be invalidated.
class _PluginState {
  final removals = <String>{};
  int revision = 0;
  final epochs = <String, int>{};
  final changes = StreamController<int>.broadcast();

  Future<void>? _tail;

  Future<T> run<T>(Future<T> Function() write) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    if (previous != null) await previous;
    try {
      return await write();
    } finally {
      if (identical(_tail, done.future)) _tail = null;
      done.complete();
    }
  }
}

typedef _HistorySlot = ({
  String path,
  String digest,
  String version,
  String? archive,
});

class PluginPackages {
  PluginPackages(
    this.root,
    this.preferences, {
    required this.validate,
    this.bundled = const {},
    this.rollbackBundles = const {},
  });
  final Directory root;
  final SharedPreferences preferences;
  static final _states = Expando<_PluginState>();
  late final _state = _states[preferences] ??= _PluginState();
  Future<T> writePluginState<T>(Future<T> Function() change) =>
      _state.run(change);

  final Future<void> Function(SourcePackage) validate;
  final Map<String, SourcePackage> bundled;
  final Map<String, SignedPluginPackage> rollbackBundles;
  static const installedKey = 'wowgallery_installed_plugins_v1';
  static const trustKey = 'wowgallery_plugin_publishers_v1';
  Map<String, dynamic>? _activation;
  int _snapshotRevision = -1;
  int get activationRevision => _state.revision;
  Stream<int> get activationChanges => _state.changes.stream;
  int activationEpoch(String id) => _state.epochs[id] ?? 0;

  // Managers sharing preferences also share activation epochs and notifications.
  // Keep scalar reads cheap, but never reuse a snapshot after a peer commits.
  Map<String, dynamic> get _persisted =>
      jsonMap(jsonDecode(preferences.getString(installedKey) ?? '{}'));
  Map<String, dynamic> get _activePackages {
    if (_snapshotRevision != activationRevision) {
      _activation = _persisted;
      _snapshotRevision = activationRevision;
    }
    return _activation!;
  }

  Map<String, dynamic> get _installed =>
      jsonMap(jsonDecode(jsonEncode(_activePackages)));

  /// Scope a live media session to its source, not unrelated plugin updates.
  String activationContext(String id) =>
      jsonEncode([_activePackages[id], bundled[id]?.manifest.version]);
  Map<String, dynamic> get _trusted =>
      jsonMap(jsonDecode(preferences.getString(trustKey) ?? '{}'));
  static String fingerprint(List<int> key) => sha256.convert(key).toString();

  Future<void> trust(String publisher, List<int> key) => writePluginState(
    () async {
      if (publisher.isEmpty || key.length != 32) {
        throw const FormatException('发布者无效');
      }
      DistributionPolicy.verifyPublisher(publisher, key);
      final values = _trusted;
      if (values[publisher] != null && values[publisher] != base64Encode(key)) {
        throw const FormatException('发布者密钥已固定；请使用原密钥签名');
      }
      values[publisher] = base64Encode(key);
      if (!await preferences.setString(trustKey, jsonEncode(values))) {
        throw StateError('发布者信任保存失败');
      }
    },
  );

  bool trusts(String publisher, List<int> key) =>
      _trusted[publisher] == base64Encode(key);

  /// A single transition from the legacy signing key to one of the two
  /// pinned identities. Never grant an arbitrary publisher an existing ID.
  bool canTransfer(String id, String publisher) {
    final old = jsonMap(_activePackages[id]);
    if (old['publisherKey'] is! String ||
        _owner(old) != DistributionPolicy.legacy ||
        fingerprint(base64Decode(old['publisherKey'] as String)) !=
            DistributionPolicy.fingerprints[DistributionPolicy.legacy]) {
      return false;
    }
    return (publisher == DistributionPolicy.base &&
            DistributionPolicy.baseIds.contains(id)) ||
        (publisher == DistributionPolicy.sites &&
            DistributionPolicy.legacySites.contains(id));
  }

  String? _owner(Map<String, dynamic> info) =>
      (jsonMap(info['authorization'])['publisher'] ?? info['previousOwner'])
          as String?;

  /// Stop execution without removing credentials or allowing an unverified
  /// replacement key for already installed packages.
  Future<void> revokePublisher(String publisher) => writePluginState(() async {
    if (publisher == DistributionPolicy.base) throw StateError('无法撤销基础插件签名');
    final installed = _installed;
    for (final item in installed.values) {
      if (_owner(jsonMap(item)) == publisher) item['enabled'] = false;
      if (publisher == DistributionPolicy.legacy ||
          publisher == DistributionPolicy.sites) {
        item.remove('publisherRecovery');
      }
    }
    await _commit(installed);
    final trusted = _trusted..remove(publisher);
    if (!await preferences.setString(trustKey, jsonEncode(trusted))) {
      throw StateError('撤销发布者失败');
    }
  });

  // These website-only packages were previously bundled and may still have
  // installed copies. Keep their stored settings inert after an app upgrade.
  static const retiredImageSearchIds = {
    'ascii2d',
    'baidu',
    'bing',
    'copyseeker',
    'google-lens',
  };

  bool isEnabled(String id) =>
      !blocked(id) &&
      !needsRestore(id) &&
      !retiredImageSearchIds.contains(id) &&
      _isAuthorized(id) &&
      jsonMap(_activePackages[id])['enabled'] != false;

  /// For status display only. Calls still have to pass isEnabled and the
  /// execution-time package and capability checks.
  bool needsPublisherTrust(String id) => !_isAuthorized(id);

  bool _isAuthorized(String id) {
    final info = jsonMap(_activePackages[id]);
    return info['publisherKey'] == null ||
        _trusted[_owner(info)] == info['publisherKey'];
  }

  /// For switcher display only. An old instance may predate service roles.
  /// Actual operations still require a verified package and role binding.
  bool matchesInstalledRole(SourceInstance source) {
    final id = source.pluginId;
    final role =
        jsonMap(_activePackages[id])['role'] ?? bundled[id]?.manifest.role.name;
    return role == null || role == source.role.name;
  }

  String? installedPublisher(String id) => _owner(jsonMap(_activePackages[id]));
  bool hasInstalled(String id) =>
      !blocked(id) && jsonMap(_activePackages[id])['path'] != null;
  Set<String> get pluginIds => {...bundled.keys, ..._activePackages.keys}
    ..removeWhere((id) => wasDeleted(id) || retiredImageSearchIds.contains(id));
  final Map<String, String> updateFailures = {};
  final Map<String, SignedPluginPackage> pendingBundled = {};
  final Set<String> _blockedBundled = {};

  Map<String, dynamic> _scopes(PluginManifest manifest) => {
    'publisher': manifest.publisher,
    'permissions': manifest.permissions.toList(),
    'domains': manifest.domains,
  };
  Set<String> _expanded(
    PluginManifest manifest,
    Map<String, dynamic>? granted,
  ) => {
    ...manifest.permissions.difference(
      (granted?['permissions'] as List? ?? []).cast<String>().toSet(),
    ),
    ...manifest.domains
        .toSet()
        .difference((granted?['domains'] as List? ?? []).cast<String>().toSet())
        .map((value) => 'domain:$value'),
  };
  Future<Map<String, dynamic>?> _granted(String id) async {
    final info = jsonMap(_installed[id]);
    if (info['authorization'] is Map) return jsonMap(info['authorization']);
    for (final name in ['path', 'previous']) {
      if (info[name] is! String) continue;
      final digest = info[name == 'path' ? 'digest' : 'previousDigest'];
      if (digest is! String || digest.isEmpty) continue;
      try {
        return _scopes((await _read(info[name], digest: digest)).manifest);
      } catch (_) {
        /* Legacy authorization can only be recovered from a verified prior package. */
      }
    }
    return null;
  }

  Future<SourcePackage?> _fallback(String id) async {
    if (_blockedBundled.contains(id)) return null;
    final candidate = bundled[id];
    final info = jsonMap(_installed[id]);
    if (info.isEmpty) return candidate;
    final granted = await _granted(id);
    if (candidate != null &&
        granted != null &&
        granted['publisher'] == candidate.manifest.publisher &&
        _expanded(candidate.manifest, granted).isEmpty) {
      return candidate;
    }
    if (info['previous'] is String && granted != null) {
      try {
        final previous = await _read(
          info['previous'],
          digest: info['previousDigest'],
        );
        if (granted['publisher'] == previous.manifest.publisher &&
            _expanded(previous.manifest, granted).isEmpty) {
          return previous;
        }
      } catch (_) {
        /* Unavailable or unauthorized fallback stays unavailable. */
      }
    }
    return null;
  }

  Future<void> seedBundled(SignedPluginPackage signed) async {
    final incoming = SourcePackage.decode(signed.bytes);
    final id = incoming.manifest.id;
    if (!isEnabled(id)) return;
    SourcePackage? current;
    try {
      current = await _available(id);
      if (hasInstalled(id)) {
        // A bundled fallback is usable, but does not repair the installed files.
        final info = jsonMap(_installed[id]);
        try {
          final installed = await _read(info['path'], digest: info['digest']);
          if (Version.parse(installed.manifest.version) >
                  Version.parse(incoming.manifest.version) ||
              installed.manifest.version == incoming.manifest.version &&
                  !canTransfer(id, incoming.manifest.publisher)) {
            return;
          }
        } catch (_) {
          // Reinstall the signed bundle after an incompatible or damaged install.
        }
      }
      await install(signed);
      updateFailures.remove(id);
      pendingBundled.remove(id);
    } on PluginPermissionRequired {
      pendingBundled[id] = signed;
      updateFailures[id] = '新版插件需要批准访问范围，保留当前版本';
    } catch (_) {
      updateFailures[id] = '随应用提供的插件更新失败，保留当前版本';
      if (current == null) _blockedBundled.add(id);
    }
  }

  /// Read already authorized package files without recovery or activation.
  Future<SourcePackage?> inspect(String id) async {
    if (blocked(id) ||
        retiredImageSearchIds.contains(id) ||
        !_isAuthorized(id)) {
      return null;
    }
    final context = activationContext(id);
    final info = jsonMap(_installed[id]);
    final value = info['path'] == null
        ? await _fallback(id)
        : await _read(
            info['path'] as String,
            digest: info['digest'] as String?,
          );
    if (value != null && value.manifest.id != id) {
      throw const FormatException('插件标识不匹配');
    }
    if (context != activationContext(id)) {
      throw StateError('Plugin changed during inspection');
    }
    return value;
  }

  final Map<String, ({int epoch, SourcePackage package})> _activeCache = {};

  Future<SourcePackage?> active(String id) async {
    if (blocked(id) ||
        retiredImageSearchIds.contains(id) ||
        !_isAuthorized(id)) {
      _activeCache.remove(id);
      return null;
    }
    final epoch = activationEpoch(id);
    final cached = _activeCache[id];
    if (cached != null && cached.epoch == epoch) {
      VideoPlaybackTrace.currentPackageRead?.mark('active_cached');
      return cached.package;
    }
    final info = jsonMap(_installed[id]);
    VideoPlaybackTrace.currentPackageRead?.mark('active_found');
    if (info['path'] == null) {
      final fallback = await _fallback(id);
      if (fallback != null && activationEpoch(id) == epoch) {
        _activeCache[id] = (epoch: epoch, package: fallback);
      }
      return fallback;
    }
    try {
      final loaded = await _read(
        info['path'] as String,
        digest: info['digest'] as String?,
      );
      if (activationEpoch(id) == epoch) {
        _activeCache[id] = (epoch: epoch, package: loaded);
      }
      return loaded;
    } on Object {
      _activeCache.remove(id);
      try {
        await rollback(id);
      } catch (_) {
        updateFailures[id] = '插件文件损坏，使用可用的已授权版本';
        return _fallback(id);
      }
      final restored = jsonMap(_installed[id]);
      return restored['path'] == null
          ? _fallback(id)
          : _read(
              restored['path'] as String,
              digest: restored['digest'] as String?,
            );
    }
  }

  Future<SourcePackage> _read(String relativePath, {String? digest}) async {
    final trace = VideoPlaybackTrace.currentPackageRead;
    if (!RegExp(
      r'^[a-z][a-z0-9_.-]{0,63}/\d+\.\d+\.\d+-\d+$',
    ).hasMatch(relativePath)) {
      throw const FormatException('插件路径无效');
    }
    final directory = Directory('${root.path}/$relativePath');
    trace?.mark('package_path_begin');
    final resolved = await directory.resolveSymbolicLinks();
    trace?.mark('package_path_ready');
    trace?.mark('root_path_begin');
    final resolvedRoot = await root.resolveSymbolicLinks();
    trace?.mark('root_path_ready');
    if (!resolved.startsWith('$resolvedRoot${Platform.pathSeparator}')) {
      throw const FormatException('插件路径越界');
    }
    trace?.mark('manifest_read_begin');
    final manifestText = await File('$resolved/manifest.json').readAsString();
    trace?.mark('manifest_read_ready');
    trace?.mark('manifest_parse_begin');
    final rawManifest = jsonMap(jsonDecode(manifestText));
    final runtime = '${rawManifest['runtime'] ?? 'd4rt'}';
    final isJs = runtime == 'js-0.1';
    final manifest = PluginManifest.fromJson(
      isJs ? SourcePackage._normalizeJsManifest(rawManifest) : rawManifest,
    );
    trace?.mark('manifest_parse_ready');
    trace?.mark('script_read_begin');
    final entryName = isJs ? 'index.js' : 'main.dart';
    final source = await File('$resolved/$entryName').readAsString();
    trace?.mark('script_read_ready');
    final package = SourcePackage(
      manifest,
      source,
      runtime: isJs ? 'js-0.1' : 'd4rt',
    );
    trace?.mark('digest_begin');
    final digestMatches = digest == null || _digest(package) == digest;
    trace?.mark('digest_ready');
    if (!digestMatches) {
      throw const FormatException('已安装插件内容摘要不匹配');
    }
    return package;
  }

  String _digest(SourcePackage package) {
    final prefix = package.isJsRuntime ? '${package.runtime}\n' : '';
    return sha256
        .convert(
          utf8.encode(
            '$prefix${jsonEncode(package.manifest.toJson())}\n${package.source}',
          ),
        )
        .toString();
  }

  void _publishActivation(
    Map<String, dynamic> before,
    Map<String, dynamic> current,
  ) {
    _activation = current;
    _snapshotRevision = ++_state.revision;
    var changed = false;
    for (final id in {...before.keys, ...current.keys}) {
      if (jsonEncode(before[id]) != jsonEncode(current[id])) {
        _state.epochs[id] = activationEpoch(id) + 1;
        _activeCache.remove(id);
        changed = true;
      }
    }
    if (changed) {
      PluginRuntime.clearSyntaxCache();
    }
    _state.changes.add(activationRevision);
  }

  // A preferences reload can also replace state outside the manager queue.
  // Reject that operation, but let the next decision use the observed state.
  void _checkSnapshot() {
    final before = _activePackages;
    final persisted = _persisted;
    if (jsonEncode(persisted) != jsonEncode(before)) {
      _publishActivation(before, persisted);
      throw StateError('插件状态已改变，请重新确认');
    }
  }

  Future<void> _commit(Map<String, dynamic> installed) async {
    _checkSnapshot();
    final before = _activePackages;
    final encoded = jsonEncode(installed);
    try {
      if (!await preferences.setString(installedKey, encoded)) {
        throw StateError('插件状态保存失败');
      }
    } catch (_) {
      await preferences.reload();
      rethrow;
    }
    _publishActivation(before, jsonMap(jsonDecode(encoded)));
  }

  static Future<SourcePackage> _verifySignature(
    SignedPluginPackage signed,
  ) async {
    final valid = await Ed25519().verify(
      signed.bytes,
      signature: Signature(
        signed.signature,
        publicKey: SimplePublicKey(signed.publicKey, type: KeyPairType.ed25519),
      ),
    );
    if (!valid) {
      throw const FormatException('插件签名校验失败');
    }
    return SourcePackage.decode(signed.bytes);
  }

  Future<SourcePackage> _verified(SignedPluginPackage signed) async {
    final package = await _verifySignature(signed);
    final manifest = package.manifest;
    if (!trusts(manifest.publisher, signed.publicKey)) {
      throw PluginTrustRequired(
        manifest.publisher,
        fingerprint(signed.publicKey),
        manifest.permissions,
      );
    }
    return package;
  }

  Future<(String, String)> _storePackage(SourcePackage package) async {
    final manifest = package.manifest;
    final relative =
        '${manifest.id}/${manifest.version}-${DateTime.now().microsecondsSinceEpoch}';
    final directory = Directory('${root.path}/$relative');
    await directory.create(recursive: true);
    final persistedManifest = <String, dynamic>{
      ...manifest.toJson(),
      if (package.isJsRuntime) 'runtime': package.runtime,
    };
    await File(
      '${directory.path}/manifest.json',
    ).writeAsString(jsonEncode(persistedManifest), flush: true);
    final entryName = package.isJsRuntime ? 'index.js' : 'main.dart';
    await File(
      '${directory.path}/$entryName',
    ).writeAsString(package.source, flush: true);
    return (relative, _digest(package));
  }

  // Installation observes recovery candidates without publishing an intermediate
  // activation. Ordinary reads still use active() to recover damaged installs.
  Future<SourcePackage?> _available(String id) async {
    final info = jsonMap(_installed[id]);
    if (info['path'] is String) {
      try {
        return await _read(info['path'], digest: info['digest']);
      } catch (_) {
        // The final install commit will repair the pointer after validation.
      }
    }
    return _fallback(id);
  }

  // Older hosts swapped only path and content digest. In that format a
  // version mismatch also makes the ZIP hash unusable. Never relabel it.
  String? _archiveFor(
    Map<String, dynamic> info,
    String version, {
    bool previous = false,
  }) {
    // A legacy pair has no per-slot archive metadata. Equal versions can
    // still represent distinct builds, so neither archive hash is provable.
    if (info['previous'] != null && info['previousVersion'] == null) {
      return null;
    }
    if (info[previous ? 'previousVersion' : 'version'] != version) return null;
    return info[previous ? 'previousPackageSha256' : 'packageSha256']
        as String?;
  }

  Future<_HistorySlot?> _previousPackage(
    PluginManifest manifest,
    Map<String, dynamic> old,
  ) async {
    SourcePackage? best;
    String? bestPath;
    void consider(SourcePackage candidate, String? path) {
      if (candidate.manifest.publisher != manifest.publisher ||
          candidate.manifest.id != manifest.id ||
          _expanded(candidate.manifest, _scopes(manifest)).isNotEmpty) {
        return;
      }
      if (best == null ||
          Version.parse(candidate.manifest.version) >
              Version.parse(best!.manifest.version)) {
        best = candidate;
        bestPath = path;
      }
    }

    for (final name in ['path', 'previous']) {
      if (old[name] is! String) continue;
      try {
        consider(
          await _read(
            old[name],
            digest: old[name == 'path' ? 'digest' : 'previousDigest'],
          ),
          old[name] as String,
        );
      } catch (_) {
        // Only readable, SDK-compatible installed history is eligible.
      }
    }
    final signed = rollbackBundles[manifest.id];
    if (signed != null) {
      final fallback = await _verified(signed);
      if (fallback.manifest.id != manifest.id ||
          fallback.manifest.publisher != manifest.publisher ||
          Version.parse(fallback.manifest.version) >=
              Version.parse(manifest.version) ||
          _expanded(fallback.manifest, _scopes(manifest)).isNotEmpty) {
        throw const FormatException('兼容回退包身份或授权无效');
      }
      consider(fallback, null);
    }
    final selected = best;
    if (selected == null) return null;
    final version = selected.manifest.version;
    if (bestPath != null) {
      return (
        path: bestPath!,
        digest: _digest(selected),
        version: version,
        archive: _archiveFor(
          old,
          version,
          previous: bestPath == old['previous'],
        ),
      );
    }
    await validate(selected);
    final (path, digest) = await _storePackage(selected);
    return (
      path: path,
      digest: digest,
      version: version,
      archive: sha256.convert(signed!.bytes).toString(),
    );
  }

  Future<SourcePackage> install(
    SignedPluginPackage signed, {
    bool allowNewPermissions = false,
    bool fromRepository = false,
    void Function()? checkCurrent,
    bool requirePublisherRecovery = false,
  }) async {
    final package = await _verified(signed);
    final manifest = package.manifest;
    if (isRemoving(manifest.id)) throw StateError('请先完成插件清理');
    if (DistributionPolicy.retiredSite(manifest.id, manifest.publisher) ||
        (_activePackages.containsKey(manifest.id) && isRetired(manifest.id))) {
      throw const FormatException('此站点插件已退役');
    }
    if (retiredImageSearchIds.contains(manifest.id)) {
      throw const FormatException('此网页搜图插件已退役');
    }
    checkCurrent?.call();
    final epoch = activationEpoch(manifest.id);
    final previous = await _available(manifest.id);
    final oldInfo = jsonMap(_installed[manifest.id]);
    final reinstall = oldInfo['deleted'] == true;
    final restore = reinstall || oldInfo['needsRestore'] == true;
    if (restore &&
        oldInfo['role'] != null &&
        oldInfo['role'] != manifest.role.name) {
      throw const FormatException('插件类型与原安装不一致');
    }
    if (reinstall) {
      final floor = oldInfo['version'] as String?;
      final cmp = floor == null
          ? -1
          : Version.parse(manifest.version).compareTo(Version.parse(floor));
      if (_owner(oldInfo) != manifest.publisher ||
          oldInfo['publisherKey'] != base64Encode(signed.publicKey) ||
          cmp < 0 ||
          cmp == 0 &&
              (floor != manifest.version ||
                  oldInfo['packageSha256'] !=
                      sha256.convert(signed.bytes).toString())) {
        throw const FormatException('无法验证重新安装的发布者、版本或安装包');
      }
    }
    final granted = await _granted(manifest.id);
    DistributionPolicy.verifyPublisher(manifest.publisher, signed.publicKey);
    final transfer = canTransfer(manifest.id, manifest.publisher);
    if (fromRepository) {
      if (DistributionPolicy.baseIds.contains(manifest.id) ||
          manifest.publisher == DistributionPolicy.base ||
          (manifest.publisher == DistributionPolicy.legacy &&
              bundled.isNotEmpty)) {
        throw const FormatException('此插件不能从外部仓库安装');
      }
      final baseline =
          previous?.manifest.version ?? oldInfo['version'] as String?;
      if (!reinstall &&
          baseline != null &&
          Version.parse(manifest.version) <= Version.parse(baseline)) {
        throw const FormatException('请安装更新版本或使用回退功能');
      }
    }
    if (!transfer &&
        granted != null &&
        granted['publisher'] != manifest.publisher) {
      throw const FormatException('其他发布者不能替换已有插件');
    }
    if (!transfer &&
        previous != null &&
        previous.manifest.publisher != manifest.publisher) {
      throw const FormatException('其他发布者不能替换已有插件');
    }
    if (!transfer &&
        oldInfo['publisherKey'] != null &&
        oldInfo['publisherKey'] != base64Encode(signed.publicKey)) {
      throw const FormatException('更新签名密钥与已安装发布者不一致');
    }
    final expanded = _expanded(
      manifest,
      granted ?? (previous == null ? null : _scopes(previous.manifest)),
    );
    final siteTransfer =
        transfer && manifest.publisher == DistributionPolicy.sites;
    final destination = <String, dynamic>{
      'role': manifest.role.name,
      if (restore) 'needsRestore': true,
      'version': manifest.version,
      'publisherKey': base64Encode(signed.publicKey),
      'authorization': _scopes(manifest),
    };
    Map<String, dynamic>? recovery;
    if (siteTransfer && previous != null) {
      final version = previous.manifest.version;
      final archive = _archiveFor(oldInfo, version);
      final receipt = <String, dynamic>{
        for (final key in [
          'path',
          'digest',
          'publisherKey',
          'authorization',
          'removed',
        ])
          if (oldInfo.containsKey(key)) key: oldInfo[key],
        'version': version,
        if (archive != null) 'packageSha256': archive,
      };
      try {
        final target = await _recoveryTarget(manifest.id, receipt, destination);
        // The grant may cover both old rollback slots. Record the narrower
        // scopes actually used by this predecessor, never the other slot's.
        recovery = {...receipt, 'authorization': _scopes(target.manifest)};
      } on FileSystemException {
        // An unavailable file cannot be offered for recovery.
      } on FormatException {
        // Do not admit damaged or incompatible historical content.
      } on StateError {
        // Do not copy revoked trust or expand the new grant.
      }
    }
    if (requirePublisherRecovery && recovery == null) {
      throw StateError('插件状态已改变，请重新确认');
    }
    if ((fromRepository || reinstall) &&
        (previous == null || transfer) &&
        !allowNewPermissions) {
      throw PluginPermissionRequired({
        'publisher:${manifest.publisher}',
        ..._expanded(manifest, null),
      }, recoveryUnavailable: siteTransfer && recovery == null);
    }
    if ((previous != null || oldInfo.isNotEmpty) &&
        expanded.isNotEmpty &&
        !allowNewPermissions) {
      throw PluginPermissionRequired(expanded);
    }
    // Loading is checked before persisting an activation pointer.
    await validate(package);
    checkCurrent?.call();
    final history = reinstall
        ? null
        : await _previousPackage(manifest, oldInfo);
    if (recovery != null) {
      await _recoveryTarget(manifest.id, recovery, destination);
    }
    await writePluginState(() async {
      checkCurrent?.call();
      if (epoch != activationEpoch(manifest.id) ||
          !trusts(manifest.publisher, signed.publicKey) ||
          (recovery != null &&
              !_trustedInstallation(recovery, DistributionPolicy.legacy))) {
        throw StateError('插件状态已改变，请重新确认');
      }
      final (relative, digest) = await _storePackage(package);
      checkCurrent?.call();
      final entry = <String, dynamic>{
        ...destination,
        'path': relative,
        'digest': digest,
        'previous': history?.path,
        'previousDigest': history?.digest,
        if (history != null) 'previousVersion': history.version,
        if (history?.archive != null) 'previousPackageSha256': history!.archive,
        'enabled': oldInfo['enabled'] != false,
        'packageSha256': sha256.convert(signed.bytes).toString(),
        if (recovery != null) 'publisherRecovery': recovery,
      };
      final installed = _installed;
      installed[manifest.id] = entry;
      await _commit(installed);
    });
    final pending = pendingBundled[manifest.id];
    if (pending != null &&
        Version.parse(SourcePackage.decode(pending.bytes).manifest.version) <=
            Version.parse(manifest.version)) {
      pendingBundled.remove(manifest.id);
    }
    updateFailures.remove(manifest.id);
    _blockedBundled.remove(manifest.id);
    return package;
  }

  // Keep the verified installation receipt separate from 'previous'. Automatic
  // recovery must never change a plugin's publisher, even after a read error.
  bool _trustedInstallation(Map<String, dynamic> info, String publisher) {
    final key = info['publisherKey'];
    return _owner(info) == publisher &&
        key is String &&
        _trusted[publisher] == key &&
        fingerprint(base64Decode(key)) ==
            DistributionPolicy.fingerprints[publisher];
  }

  Future<SourcePackage> _recoveryTarget(
    String id,
    Map<String, dynamic> original,
    Map<String, dynamic> destination,
  ) async {
    final path = original['path'];
    final digest = original['digest'];
    if (!DistributionPolicy.legacySites.contains(id) ||
        original['removed'] == true ||
        destination['removed'] == true ||
        !_trustedInstallation(original, DistributionPolicy.legacy) ||
        !_trustedInstallation(destination, DistributionPolicy.sites) ||
        path is! String ||
        digest is! String ||
        !path.startsWith('$id/')) {
      throw StateError('无法验证先前发布者的安装记录');
    }
    final package = await _read(path, digest: digest);
    final manifest = package.manifest;
    if (manifest.id != id ||
        manifest.publisher != DistributionPolicy.legacy ||
        original['version'] != manifest.version ||
        !path.startsWith('$id/${manifest.version}-') ||
        Version.parse(manifest.version) >=
            Version.parse(destination['version'] as String) ||
        _expanded(manifest, jsonMap(original['authorization'])).isNotEmpty ||
        _expanded(manifest, jsonMap(destination['authorization'])).isNotEmpty) {
      throw StateError('先前版本的身份或权限不符');
    }
    return package;
  }

  bool hasPublisherRecovery(String id) =>
      jsonMap(_activePackages[id])['publisherRecovery'] is Map;

  /// Restore only the local predecessor recorded at the last site transfer.
  /// The confirmation is specific to this installation, not a repository grant.
  Future<bool> restorePreviousPublisher(
    String id, {
    required Future<bool> Function(PluginManifest target) confirm,
  }) async {
    final epoch = activationEpoch(id);
    final info = jsonMap(_installed[id]);
    if (blocked(id)) throw StateError('插件不可用');
    final original = jsonMap(info['publisherRecovery']);
    void checkCurrent() {
      _checkSnapshot();
      if (epoch != activationEpoch(id) ||
          !_trustedInstallation(original, DistributionPolicy.legacy) ||
          !_trustedInstallation(info, DistributionPolicy.sites)) {
        throw StateError('插件状态已改变，请重新确认');
      }
    }

    final target = await _recoveryTarget(id, original, info);
    await writePluginState(() async => checkCurrent());
    if (!await confirm(target.manifest)) return false;
    await writePluginState(() async => checkCurrent());
    await validate(await _recoveryTarget(id, original, info));
    final checked = await _recoveryTarget(id, original, info);
    await writePluginState(() async {
      checkCurrent();
      final installed = _installed;
      installed[id] = {
        'path': original['path'],
        'digest': original['digest'],
        'version': checked.manifest.version,
        'publisherKey': original['publisherKey'],
        if (original['packageSha256'] != null)
          'packageSha256': original['packageSha256'],
        'authorization': _scopes(checked.manifest),
        'enabled': info['enabled'] != false,
      };
      await _commit(installed);
    });
    updateFailures.remove(id);
    return true;
  }

  Future<void> rollback(String id) async {
    if (blocked(id) || !_isAuthorized(id)) throw StateError('发布者尚未受信任');
    final epoch = activationEpoch(id);
    final info = jsonMap(_installed[id]);
    final previous = info['previous'] as String?;
    String? version;
    if (previous != null) {
      final candidate = await _read(
        previous,
        digest: info['previousDigest'] as String?,
      );
      final owner = _owner(info);
      if (candidate.manifest.id != id ||
          (owner != null &&
              (candidate.manifest.publisher != owner ||
                  _expanded(
                    candidate.manifest,
                    jsonMap(info['authorization']),
                  ).isNotEmpty))) {
        throw StateError('回退包身份或授权不符');
      }
      await validate(candidate);
      version = candidate.manifest.version;
    }
    if (previous == null && !bundled.containsKey(id)) {
      throw StateError('没有可回退的插件版本');
    }
    final targetVersion = version ?? bundled[id]!.manifest.version;
    // The displaced path may itself be damaged. Preserve its old slot, but
    // never associate an archive digest with the wrong version.
    final path = info['path'] as String?;
    final displaced = path?.split('/').last.split('-').first;
    await writePluginState(() async {
      if (epoch != activationEpoch(id) || !_isAuthorized(id)) {
        throw StateError('插件状态已改变，请重新确认');
      }
      final installed = _installed;
      installed[id] =
          {
            ...info,
            'path': previous,
            'previous': path,
            'digest': info['previousDigest'],
            'previousDigest': info['digest'],
            'version': targetVersion,
            'previousVersion': displaced,
            'packageSha256': _archiveFor(info, targetVersion, previous: true),
            'previousPackageSha256': displaced == null
                ? null
                : _archiveFor(info, displaced),
          }..removeWhere(
            (key, value) =>
                value == null &&
                (key == 'packageSha256' || key == 'previousPackageSha256'),
          );
      await _commit(installed);
    });
  }

  Future<void> setEnabled(
    String id,
    bool enabled, {
    int? restoreEpoch,
    void Function()? checkSources,
  }) => writePluginState(() async {
    _checkSnapshot();
    final installed = _installed;
    if (blocked(id)) throw StateError('插件不可用');
    if (enabled && (needsRestore(id) || restoreEpoch != null)) {
      if (!needsRestore(id) ||
          restoreEpoch != activationEpoch(id) ||
          !_isAuthorized(id)) {
        throw StateError('请重新确认是否沿用设置');
      }
      checkSources?.call();
    }
    final entry = {...jsonMap(installed[id]), 'enabled': enabled};
    if (enabled) entry.remove('needsRestore');
    installed[id] = entry;
    await _commit(installed);
  });

  Future<void> uninstall(String id) => writePluginState(() async {
    if (blocked(id)) throw StateError('插件不可用');
    // Preserve account settings and files; removal only deactivates the package.
    final installed = _installed;
    installed[id] = {
      ...(jsonMap(installed[id])..remove('publisherRecovery')),
      'enabled': false,
      'removed': true,
    };
    await _commit(installed);
  });
}

class PluginRepositoryIndex {
  const PluginRepositoryIndex(
    this.publisher,
    this.publicKey,
    this.plugins, {
    this.generation = 0,
  });
  final int generation;
  final String publisher;
  final List<int> publicKey;
  final List<Map<String, dynamic>> plugins;
  static Future<PluginRepositoryIndex> verify(
    Map<String, dynamic> envelope,
  ) async {
    final payload = envelope['payload'] as String;
    if (payload.length > 1024 * 1024) {
      throw const FormatException('插件索引过大');
    }
    final key = base64Decode(envelope['publicKey'] as String);
    final signature = base64Decode(envelope['signature'] as String);
    if (!await Ed25519().verify(
      utf8.encode(payload),
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(key, type: KeyPairType.ed25519),
      ),
    )) {
      throw const FormatException('仓库索引签名校验失败');
    }
    final data = jsonMap(jsonDecode(payload));
    return PluginRepositoryIndex(
      data['publisher'] as String,
      key,
      jsonMaps(data['plugins']),
      generation: data['generation'] as int? ?? 0,
    );
  }
}
