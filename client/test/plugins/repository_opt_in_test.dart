import 'dart:io';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/distribution_policy.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/plugins/plugin_repositories.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_updates.dart';

void main() {
  test(
    'fresh library only seeds shipped IDs and respects disabled checks',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
        ),
      );
      await store.migrate(bundledIds: DistributionPolicy.baseIds);
      expect(
        store.instances.map((i) => i.pluginId),
        unorderedEquals(['device', 'webdav', 'smb']),
      );
      final packages = PluginPackages(
        Directory.systemTemp,
        prefs,
        validate: (_) async {},
      );
      final repos = PluginRepositories(packages, Dio());
      await repos.setAutoCheck(false);
      expect(PluginRepositories(packages, Dio()).autoCheck, isFalse);
      await expectLater(
        packages.trust(DistributionPolicy.sites, List.filled(32, 1)),
        throwsFormatException,
      );
      for (final rel in [
        'https://evil.example/p.wgp',
        '../a.wgp',
        'packages/../x.wgp',
        '//other.example/a.wgp',
        'packages/%2e%2e/a.wgp',
      ]) {
        expect(
          () => PluginRepositories.packageUri(PluginRepositories.official, rel),
          throwsFormatException,
        );
      }
    },
  );

  test('new installs do not request any repository before opt-in', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final packages = PluginPackages(
      Directory.systemTemp,
      prefs,
      validate: (_) async {},
    );
    final http = Dio();
    var requests = 0;
    http.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests++;
          handler.reject(DioException(requestOptions: options));
        },
      ),
    );
    final repositories = PluginRepositories(packages, http);
    await checkPluginUpdates(repositories);
    expect(requests, 0);
    expect(repositories.urls, isEmpty);
  });

  test(
    'legacy implicit entries do not subscribe, custom choices survive',
    () async {
      const old =
          'https://raw.githubusercontent.com/MUSH2077/wowgallery/main/plugins/repository/index.json';
      const custom = 'https://example.org/custom/index.json';
      SharedPreferences.setMockInitialValues({
        PluginRepositories.key: <String>[old, custom],
      });
      final prefs = await SharedPreferences.getInstance();
      final repositories = PluginRepositories(
        PluginPackages(Directory.systemTemp, prefs, validate: (_) async {}),
        Dio(),
      );
      expect(repositories.urls, [custom]);
      await repositories.remove(custom);
      expect(repositories.urls, isEmpty);
    },
  );
  test('public HTTP is rejected before opening a connection', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final http = Dio();
    var requests = 0;
    http.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests++;
          handler.reject(DioException(requestOptions: options));
        },
      ),
    );
    final repos = PluginRepositories(
      PluginPackages(Directory.systemTemp, prefs, validate: (_) async {}),
      http,
    );
    await expectLater(
      repos.fetch('http://example.org/index.json'),
      throwsFormatException,
    );
    expect(requests, 0);
  });
}
