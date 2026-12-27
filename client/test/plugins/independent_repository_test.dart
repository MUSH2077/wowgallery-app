@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/plugins/distribution_policy.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_repositories.dart';
import 'package:wowgallery/plugins/source_registry.dart';

void main() {
  late Directory installation;
  late HttpServer server;
  late Dio http;
  late SharedPreferences preferences;
  late PluginPackages packages;
  late PluginRepositories repositories;
  late String indexUrl;
  var corruptPackage = false;
  var corruptIndex = false;
  final path = Platform.environment['WOWGALLERY_CATALOG'];
  if (path == null) {
    test(
      'Independent repository acceptance',
      () {},
      skip: 'Set WOWGALLERY_CATALOG to a local signed snapshot',
    );
    return;
  }
  var repository = Directory(path);
  final previousOverride = HttpOverrides.current;

  setUpAll(() => HttpOverrides.global = null);
  tearDownAll(() => HttpOverrides.global = previousOverride);
  setUp(() async {
    corruptPackage = false;
    corruptIndex = false;
    installation = Directory.systemTemp.createTempSync('wowgallery-official-');
    SharedPreferences.setMockInitialValues({
      'preserved.instance': 'synthetic instance',
      'preserved.account': 'synthetic credential',
      'preserved.navigation': 'synthetic position',
    });
    preferences = await SharedPreferences.getInstance();
    packages = PluginPackages(
      installation,
      preferences,
      validate: validateSourcePackage,
    );
    http = Dio();
    repositories = PluginRepositories(packages, http);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      if (path == '/index.json') {
        final envelope =
            jsonDecode(
                  await File('${repository.path}/index.json').readAsString(),
                )
                as Map;
        if (corruptIndex) envelope['payload'] = '${envelope['payload']} ';
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(envelope));
      } else if (RegExp(r'^/packages/[a-zA-Z0-9_.-]+\.wgp$').hasMatch(path)) {
        final file = File('${repository.path}$path');
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (corruptPackage) bytes[0] ^= 1;
          request.response.add(bytes);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    indexUrl = 'http://${server.address.address}:${server.port}/index.json';
  });
  tearDown(() async {
    http.close(force: true);
    await server.close(force: true);
    installation.deleteSync(recursive: true);
  });

  // An old signed index can legitimately list a retired package. Reading that
  // index must not permit a fresh install, even with an explicit permission grant.
  bool retired(String id) => const {'pixiv-web', 'danbooru-read'}.contains(id);

  Future<void> expectRetired(
    PluginRepositoryIndex index,
    Map<String, dynamic> item,
  ) async {
    final id = item['id'] as String;
    for (final granted in [false, true]) {
      await expectLater(
        repositories.install(
          indexUrl,
          index,
          item,
          allowNewPermissions: granted,
        ),
        throwsFormatException,
      );
    }
    expect(packages.pluginIds, isNot(contains(id)));
    expect(await packages.active(id), isNull);
    expect(Directory('${installation.path}/$id').existsSync(), isFalse);
  }

  void expectPreservedData() {
    expect(preferences.getString('preserved.instance'), 'synthetic instance');
    expect(preferences.getString('preserved.account'), 'synthetic credential');
    expect(preferences.getString('preserved.navigation'), 'synthetic position');
  }

  test(
    'accept pinned catalog, confirm each first use and revoke across all installs',
    () async {
      final index = await repositories.fetch(indexUrl);
      expect(index.publisher, DistributionPolicy.sites);
      expect(index.plugins, isNotEmpty);
      await expectLater(
        repositories.add(indexUrl, index),
        throwsA(isA<PluginTrustRequired>()),
      );
      await packages.trust(index.publisher, index.publicKey);
      await repositories.add(indexUrl, index);
      expect(packages.pluginIds, isEmpty);
      final first = index.plugins.firstWhere(
        (item) => !retired(item['id'] as String),
      );
      corruptPackage = true;
      await expectLater(
        repositories.install(indexUrl, index, first),
        throwsFormatException,
      );
      corruptPackage = false;
      for (final item in index.plugins) {
        final id = item['id'] as String;
        expect(DistributionPolicy.baseIds.contains(id), isFalse);
        if (retired(id)) {
          await expectRetired(index, item);
          continue;
        }
        await expectLater(
          repositories.install(indexUrl, index, item),
          throwsA(isA<PluginPermissionRequired>()),
        );
        final installed = await repositories.install(
          indexUrl,
          index,
          item,
          allowNewPermissions: true,
        );
        expect(installed.manifest.id, id);
        expect((await packages.active(id))!.manifest.version, item['version']);
      }
      await expectLater(
        repositories.install(indexUrl, index, first, allowNewPermissions: true),
        throwsFormatException,
      );
      await repositories.remove(indexUrl);
      expect(repositories.urls, isEmpty);
      expect((await packages.active(first['id'] as String)), isNotNull);
      await expectLater(
        repositories.install(indexUrl, index, first),
        throwsStateError,
      );
      await packages.revokePublisher(index.publisher);
      for (final id in packages.pluginIds) {
        expect(packages.isEnabled(id), isFalse);
        expect(await packages.active(id), isNull);
      }
      expectPreservedData();
    },
  );
  test(
    'invalid signature or a replay never changes installed packages',
    () async {
      corruptIndex = true;
      await expectLater(repositories.fetch(indexUrl), throwsFormatException);
      corruptIndex = false;
      final index = await repositories.fetch(indexUrl);
      await preferences.setInt(
        'wowgallery_sites_generation_v1',
        index.generation + 1,
      );
      await expectLater(repositories.fetch(indexUrl), throwsFormatException);
      expect(packages.pluginIds, isEmpty);
      expectPreservedData();
    },
  );
  final prior = Platform.environment['WOWGALLERY_PREVIOUS_CATALOG'];
  if (prior != null) {
    test(
      'upgrade installed packages, preserve disabled state, roll back and reject replay',
      () async {
        final current = repository;
        repository = Directory(prior);
        addTearDown(() => repository = current);
        final old = await repositories.fetch(indexUrl);
        expect(old.publisher, DistributionPolicy.sites);
        await packages.trust(old.publisher, old.publicKey);
        await repositories.add(indexUrl, old);
        for (final entry in old.plugins) {
          if (retired(entry['id'] as String)) {
            await expectRetired(old, entry);
            continue;
          }
          await repositories.install(
            indexUrl,
            old,
            entry,
            allowNewPermissions: true,
          );
        }
        repository = current;
        final next = await repositories.fetch(indexUrl);
        expect(next.generation, greaterThan(old.generation));
        expect(next.publicKey, old.publicKey);
        final entries = {for (final e in next.plugins) e['id'] as String: e};
        final changed = <String>[];
        for (final entry in old.plugins) {
          final id = entry['id'] as String;
          if (retired(id)) {
            final listing = entries[id];
            if (listing != null) await expectRetired(next, listing);
            continue;
          }
          final update = entries[id]!;
          if (entry['sha256'] == update['sha256']) {
            expect(entry, update);
            continue;
          }
          changed.add(id);
          await packages.setEnabled(id, false);
          // The host must continue to ask if an upgrade adds permissions.
          try {
            await repositories.install(indexUrl, next, update);
          } on PluginPermissionRequired catch (error) {
            expect(error.permissions, isNotEmpty);
            expect(
              (await packages.active(id))!.manifest.version,
              entry['version'],
            );
            await repositories.install(
              indexUrl,
              next,
              update,
              allowNewPermissions: true,
            );
          }
          expect(packages.isEnabled(id), isFalse);
          expect(
            (await packages.active(id))!.manifest.version,
            update['version'],
          );
          await packages.rollback(id);
          expect(
            (await packages.active(id))!.manifest.version,
            entry['version'],
          );
          expect(packages.isEnabled(id), isFalse);
          await packages.rollback(id);
          expect(
            (await packages.active(id))!.manifest.version,
            update['version'],
          );
        }
        expect(changed, isNotEmpty);
        repository = Directory(prior);
        await expectLater(repositories.fetch(indexUrl), throwsFormatException);
        for (final id in changed) {
          expect(
            (await packages.active(id))!.manifest.version,
            entries[id]!['version'],
          );
        }
        expectPreservedData();
      },
    );
  }
}
