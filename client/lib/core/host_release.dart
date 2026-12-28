import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:pub_semver/pub_semver.dart';

const _repository = 'MUSH2077/wowgallery-app';
const _web = 'https://github.com/$_repository/releases';
const _api = 'https://api.github.com/repos/$_repository/releases';
const _platform = MethodChannel('io.wowgallery.wowgallery/host_updates');

/// Android splits add a per-ABI offset. The logical build number is the
/// one used in release filenames and in the repository's delivery policy.
class HostBuild {
  const HostBuild({
    required this.version,
    required this.code,
    required this.abi,
    required this.official,
    required this.canExport,
    required this.staging,
  });
  final String version, abi, staging;
  final int code;
  final bool official, canExport;
}

class HostRelease {
  const HostRelease._(this.version, this.published, this.notes, this.asset);
  final Version version;
  final DateTime published;
  final String notes;
  final HostApk? asset;

  String get tag => 'v$version';
  Uri get page => Uri.parse('$_web/tag/$tag');
  bool newerThan(HostBuild current) => version > Version.parse(current.version);
  bool canDownload(HostBuild current) =>
      current.official &&
      current.canExport &&
      newerThan(current) &&
      asset != null &&
      asset!.code > current.code;

  static final _tag = RegExp(
    r'^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-beta\.([1-9]\d*))?$',
  );

  /// Ignore drafts, malformed tags and cross-repository asset URLs. An
  /// announcement may still be read if its APK is absent or unverifiable.
  static HostRelease? latest(
    Object? payload, {
    required bool previews,
    required String abi,
  }) {
    HostRelease? best;
    for (final raw in payload is List ? payload : [payload]) {
      if (raw is! Map || raw['draft'] != false) continue;
      final tag = raw['tag_name'];
      if (tag is! String || tag.length > 60 || !_tag.hasMatch(tag)) continue;
      if (RegExp(r'\d{11}').hasMatch(tag)) continue;
      final version = Version.parse(tag.substring(1));
      if (raw['prerelease'] != version.isPreRelease ||
          !previews && version.isPreRelease) {
        continue;
      }
      final published = DateTime.tryParse('${raw['published_at']}');
      if (published == null || best != null && version <= best.version) {
        continue;
      }
      final body = raw['body'];
      final notes = body is String ? body.trim() : '';
      final assets = raw['assets'];
      final matching = <HostApk>[];
      if (assets is List) {
        final format = RegExp(
          '^WowGallery-${RegExp.escape(version.toString())}-([1-9][0-9]{0,9})-${RegExp.escape(abi)}-release[.]apk'
          r'$',
        );
        for (final item in assets.whereType<Map>()) {
          final name = item['name'],
              size = item['size'],
              digest = item['digest'];
          if (name is! String || item['state'] != 'uploaded') continue;
          final match = format.firstMatch(name);
          if (match == null) continue;
          final code = int.parse(match[1]!);
          final url = '$_web/download/$tag/$name';
          if (code > 2100000000 ||
              item['browser_download_url'] != url ||
              size is! int ||
              size < 1 ||
              size > 256 * 1024 * 1024 ||
              digest is! String ||
              !RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest)) {
            continue;
          }
          matching.add(
            HostApk(name, Uri.parse(url), size, code, digest.substring(7)),
          );
        }
      }
      best = HostRelease._(
        version,
        published,
        notes,
        matching.length == 1 ? matching.single : null,
      );
    }
    return best;
  }
}

class HostApk {
  const HostApk(this.name, this.url, this.size, this.code, this.sha);
  final String name, sha;
  final Uri url;
  final int size, code;
}

enum UpdateProblem {
  network,
  rateLimit,
  unavailable,
  integrity,
  storage,
  settings,
}

/// A dedicated, anonymous client. No source session, cookies or tokens.
class HostUpdateClient {
  HostUpdateClient({Dio? http})
    : _http =
          http ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 25),
              headers: {'User-Agent': 'WowGallery-Android'},
            ),
          );
  final Dio _http;
  void close() => _http.close(force: true);

  Future<HostBuild> installed() async {
    final m = (await _platform.invokeMapMethod<String, dynamic>('installed'))!;
    return HostBuild(
      version: m['version'] as String,
      code: m['code'] as int,
      abi: m['abi'] as String,
      official: m['official'] == true,
      canExport: m['canExport'] == true,
      staging: m['staging'] as String,
    );
  }

  Future<bool> unmetered() async =>
      await _platform.invokeMethod<bool>('unmetered') == true;

  Future<HostRelease> fetch(
    HostBuild build,
    bool previews,
    CancelToken token,
  ) async {
    final response = await _http.get<ResponseBody>(
      previews ? '$_api?per_page=30' : '$_api/latest',
      options: Options(
        responseType: ResponseType.stream,
        followRedirects: false,
        headers: {'Accept': 'application/vnd.github+json'},
      ),
      cancelToken: token,
    );
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.data!.stream) {
      if (bytes.length + chunk.length > 4 * 1024 * 1024) {
        throw UpdateProblem.unavailable;
      }
      bytes.add(chunk);
    }
    final release = HostRelease.latest(
      jsonDecode(utf8.decode(bytes.takeBytes())),
      previews: previews,
      abi: build.abi,
    );
    if (release == null) throw UpdateProblem.unavailable;
    return release;
  }

  Future<void> download(
    HostBuild build,
    HostRelease release,
    CancelToken token,
    void Function(double) progress, {
    required bool automatic,
  }) async {
    final asset = release.asset!;
    final path = File(build.staging);
    var uri = asset.url;
    // Follow only GitHub's authenticated release asset endpoints.
    for (var hops = 0; hops < 4; hops++) {
      final response = await _http.getUri<ResponseBody>(
        uri,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          validateStatus: (s) => s == 200 || s == 302 || s == 307,
        ),
      );
      final stream = response.data!.stream;
      if (response.statusCode != 200) {
        await stream.listen(null).cancel();
        final next = Uri.tryParse(response.headers.value('location') ?? '');
        if (next == null ||
            next.scheme != 'https' ||
            next.port != 443 ||
            next.userInfo.isNotEmpty ||
            !const {
              'release-assets.githubusercontent.com',
              'objects.githubusercontent.com',
            }.contains(next.host)) {
          throw UpdateProblem.integrity;
        }
        uri = next;
        continue;
      }
      final sink = await path.open(mode: FileMode.write);
      var count = 0;
      var lastReport = 0;
      var nextNetworkCheck = 0;
      try {
        await for (final chunk in stream) {
          if (token.isCancelled) throw token.cancelError!;
          if (automatic && count >= nextNetworkCheck) {
            if (!await unmetered()) throw UpdateProblem.network;
            nextNetworkCheck = count + 1024 * 1024;
          }
          count += chunk.length;
          if (count > asset.size) throw UpdateProblem.integrity;
          await sink.writeFrom(chunk);
          if (count - lastReport >= 256 * 1024) {
            progress(count / asset.size);
            lastReport = count;
          }
        }
      } finally {
        await sink.close();
      }
      if (count != asset.size ||
          (await sha256.bind(path.openRead()).first).toString() != asset.sha) {
        throw UpdateProblem.integrity;
      }
      return;
    }
    throw UpdateProblem.integrity;
  }

  Future<bool> validate(
    HostBuild build,
    HostRelease release, {
    bool export = false,
  }) async {
    if (!release.canDownload(build)) return false;
    final asset = release.asset!;
    return await _platform
            .invokeMethod<bool>(export ? 'exportApk' : 'verifyApk', {
              'version': release.version.toString(),
              'code': asset.code,
              'sha256': asset.sha,
              'size': asset.size,
            }) ==
        true;
  }

  Future<void> discard(HostBuild build) async {
    final path = File(build.staging);
    if (await path.exists()) await path.delete();
  }
}
