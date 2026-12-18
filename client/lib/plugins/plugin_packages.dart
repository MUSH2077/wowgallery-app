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

import 'video_playback_trace.dart';
import 'distribution_policy.dart';

class SourcePackage {
  const SourcePackage(this.manifest, this.source);
  final PluginManifest manifest;
  final String source;

  factory SourcePackage.decode(List<int> bytes) {
    if (bytes.length > 4 * 1024 * 1024) {
      throw const FormatException('插件包超过大小限制');
    }
    final files = ZipDecoder().decodeBytes(bytes);
    if (files.length != 2 ||
        files.any((file) => !file.isFile || file.size > 2 * 1024 * 1024) ||
        files.map((file) => file.name).toSet().length != 2 ||
        !files.any((file) => file.name == 'manifest.json') ||
        !files.any((file) => file.name == 'main.dart')) {
      throw const FormatException('插件包仅允许 manifest.json 和 main.dart');
    }
    final manifestText = utf8.decode(files.findFile('manifest.json')!.content);
    final source = utf8.decode(files.findFile('main.dart')!.content);
    return SourcePackage(
      PluginManifest.fromJson(jsonMap(jsonDecode(manifestText))),
      source,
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
  const PluginPermissionRequired(this.permissions);
  final Set<String> permissions;
}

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
  final Future<void> Function(SourcePackage) validate;
  final Map<String, SourcePackage> bundled;
  final Map<String, SignedPluginPackage> rollbackBundles;
  static const installedKey = 'wowgallery_installed_plugins_v1';
  static const trustKey = 'wowgallery_plugin_publishers_v1';
  Map<String, dynamic>? _activation;
  int _activationRevision = 0;
  int get activationRevision => _activationRevision;
  final _activationChanges = StreamController<int>.broadcast();
  Stream<int> get activationChanges => _activationChanges.stream;
  final _activationEpochs = <String, int>{};

  /// Process-local revocation history for one plugin, including restore/toggle.
  int activationEpoch(String id) => _activationEpochs[id] ?? 0;

  // Scalar lookups only read this private snapshot. Mutating and exporting
  // callers still receive a detached copy through _installed.
  Map<String, dynamic> get _activePackages => _activation ??= jsonMap(
    jsonDecode(preferences.getString(installedKey) ?? '{}'),
  );
  Map<String, dynamic> get _installed =>
      jsonMap(jsonDecode(jsonEncode(_activePackages)));

  /// Scope a live media session to its source, not unrelated plugin updates.
  String activationContext(String id) =>
      jsonEncode([_activePackages[id], bundled[id]?.manifest.version]);
  Map<String, dynamic> get _trusted =>
      jsonMap(jsonDecode(preferences.getString(trustKey) ?? '{}'));
  static String fingerprint(List<int> key) => sha256.convert(key).toString();

  Future<void> trust(String publisher, List<int> key) async {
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
  }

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
      jsonMap(info['authorization'])['publisher'] as String?;

  /// Stop execution without removing credentials or allowing an unverified
  /// replacement key for already installed packages.
  Future<void> revokePublisher(String publisher) async {
    if (publisher == DistributionPolicy.base) throw StateError('无法撤销基础插件签名');
    final installed = _installed;
    for (final item in installed.values) {
      if (_owner(jsonMap(item)) == publisher) item['enabled'] = false;
    }
    await _commit(installed);
    final trusted = _trusted..remove(publisher);
    if (!await preferences.setString(trustKey, jsonEncode(trusted))) {
      throw StateError('撤销发布者失败');
    }
  }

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
      !retiredImageSearchIds.contains(id) &&
      _isAuthorized(id) &&
      jsonMap(_activePackages[id])['enabled'] != false;
  bool _isAuthorized(String id) {
    final info = jsonMap(_activePackages[id]);
    return info['publisherKey'] == null ||
        _trusted[_owner(info)] == info['publisherKey'];
  }

  String? installedPublisher(String id) => _owner(jsonMap(_activePackages[id]));
  bool hasInstalled(String id) => jsonMap(_activePackages[id])['path'] != null;
  Set<String> get pluginIds =>
      {...bundled.keys, ..._installed.keys}..removeAll(retiredImageSearchIds);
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
    if (retiredImageSearchIds.contains(id) || !_isAuthorized(id)) return null;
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

  Future<SourcePackage?> active(String id) async {
    if (retiredImageSearchIds.contains(id) || !_isAuthorized(id)) return null;
    final info = jsonMap(_installed[id]);
    VideoPlaybackTrace.currentPackageRead?.mark('active_found');
    if (info['path'] == null) {
      return _fallback(id);
    }
    try {
      return await _read(
        info['path'] as String,
        digest: info['digest'] as String?,
      );
    } on Object {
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
    final manifest = PluginManifest.fromJson(jsonMap(jsonDecode(manifestText)));
    trace?.mark('manifest_parse_ready');
    trace?.mark('script_read_begin');
    final source = await File('$resolved/main.dart').readAsString();
    trace?.mark('script_read_ready');
    final package = SourcePackage(manifest, source);
    trace?.mark('digest_begin');
    final digestMatches = digest == null || _digest(package) == digest;
    trace?.mark('digest_ready');
    if (!digestMatches) {
      throw const FormatException('已安装插件内容摘要不匹配');
    }
    return package;
  }

  String _digest(SourcePackage package) => sha256
      .convert(
        utf8.encode(
          '${jsonEncode(package.manifest.toJson())}\n${package.source}',
        ),
      )
      .toString();
  Future<void> _commit(Map<String, dynamic> installed) async {
    final before = _installed;
    try {
      if (!await preferences.setString(installedKey, jsonEncode(installed))) {
        throw StateError('插件状态保存失败');
      }
      _activation = jsonMap(jsonDecode(jsonEncode(installed)));
      _activationRevision++;
      for (final id in {...before.keys, ...installed.keys}) {
        if (jsonEncode(before[id]) != jsonEncode(installed[id])) {
          _activationEpochs[id] = activationEpoch(id) + 1;
        }
      }
      _activationChanges.add(_activationRevision);
    } catch (_) {
      await preferences.reload();
      rethrow;
    }
  }

  Future<SourcePackage> _verified(SignedPluginPackage signed) async {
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
    final package = SourcePackage.decode(signed.bytes);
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
    await File(
      '${directory.path}/manifest.json',
    ).writeAsString(jsonEncode(manifest.toJson()), flush: true);
    await File(
      '${directory.path}/main.dart',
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

  Future<(String?, String?)> _previousPackage(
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
    if (selected == null) return (null, null);
    if (bestPath != null) return (bestPath, _digest(selected));
    await validate(selected);
    return _storePackage(selected);
  }

  Future<SourcePackage> install(
    SignedPluginPackage signed, {
    bool allowNewPermissions = false,
    bool fromRepository = false,
  }) async {
    final package = await _verified(signed);
    final manifest = package.manifest;
    if (retiredImageSearchIds.contains(manifest.id)) {
      throw const FormatException('此网页搜图插件已退役');
    }
    final previous = await _available(manifest.id);
    final oldInfo = jsonMap(_installed[manifest.id]);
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
      if (baseline != null &&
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
    if (fromRepository &&
        (previous == null || transfer) &&
        !allowNewPermissions) {
      throw PluginPermissionRequired({
        'publisher:${manifest.publisher}',
        ..._expanded(manifest, null),
      });
    }
    if ((previous != null || oldInfo.isNotEmpty) &&
        expanded.isNotEmpty &&
        !allowNewPermissions) {
      throw PluginPermissionRequired(expanded);
    }
    // Loading is checked before persisting an activation pointer.
    await validate(package);
    final (previousPath, previousDigest) = await _previousPackage(
      manifest,
      oldInfo,
    );
    final (relative, digest) = await _storePackage(package);
    final installed = _installed;
    final old = jsonMap(installed[manifest.id]);
    installed[manifest.id] = {
      'path': relative,
      'previous': previousPath,
      'digest': digest,
      'previousDigest': previousDigest,
      'enabled': old['enabled'] != false,
      'version': manifest.version,
      'publisherKey': base64Encode(signed.publicKey),
      'packageSha256': sha256.convert(signed.bytes).toString(),
      'authorization': _scopes(manifest),
    };
    await _commit(installed);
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

  Future<void> rollback(String id) async {
    if (!_isAuthorized(id)) throw StateError('发布者尚未受信任');
    final installed = _installed;
    final info = jsonMap(installed[id]);
    final previous = info['previous'] as String?;
    if (previous != null) {
      await validate(
        await _read(previous, digest: info['previousDigest'] as String?),
      );
    }
    if (previous == null && !bundled.containsKey(id)) {
      throw StateError('没有可回退的插件版本');
    }
    installed[id] = {
      ...info,
      'path': previous,
      'previous': info['path'],
      'digest': info['previousDigest'],
      'previousDigest': info['digest'],
    };
    await _commit(installed);
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final installed = _installed;
    installed[id] = {...jsonMap(installed[id]), 'enabled': enabled};
    await _commit(installed);
  }

  Future<void> uninstall(String id) async {
    // Preserve account settings and files; removal only deactivates the package.
    final installed = _installed;
    installed[id] = {
      ...jsonMap(installed[id]),
      'enabled': false,
      'removed': true,
    };
    await _commit(installed);
  }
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
