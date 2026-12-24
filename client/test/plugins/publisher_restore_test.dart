import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/plugin_manager.dart';
import 'package:wowgallery/plugins/distribution_policy.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_repositories.dart';
import 'package:wowgallery/plugins/plugin_updates.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

// Simulate a restart after migration, using only public keys and synthetic
// installation receipts. No private package or external service is involved.
void main() {
  final id = DistributionPolicy.legacySites.first;
  const old = DistributionPolicy.legacy;
  const current = DistributionPolicy.sites;
  const keys = {
    old: 'wO2f9yjZTvnKwSUxaMYo1oteuua8IiWisXelZSwcsTs=',
    current: '8gs4FtmwIY1wrUWSuOd4fEHEC4+V+P+3BW3Kl7RxBfM=',
  };
  late Directory dir;
  late SharedPreferences prefs;
  late Map<String, dynamic> original, site;
  Future<Map<String, dynamic>> receipt(String publisher, String version) async {
    final path = '$id/$version-1';
    final manifest = PluginManifest.fromJson({
      'id': id,
      'name': 'Sample',
      'version': version,
      'sdkMajor': 1,
      'publisher': publisher,
      'permissions': ['http'],
      'domains': ['example.org'],
    });
    final text = jsonEncode(manifest.toJson());
    final target = await Directory('${dir.path}/$path').create(recursive: true);
    await File('${target.path}/manifest.json').writeAsString(text);
    await File('${target.path}/main.dart').writeAsString('sample');
    return {
      'path': path,
      'version': version,
      'publisherKey': keys[publisher],
      'digest': sha256.convert(utf8.encode('$text\nsample')).toString(),
      'enabled': false,
      'authorization': {
        'publisher': publisher,
        'permissions': ['http'],
        'domains': ['example.org'],
      },
    };
  }

  Future<PluginPackages> boot() async {
    await prefs.setString(PluginPackages.installedKey, jsonEncode({id: site}));
    return PluginPackages(dir, prefs, validate: (_) async {});
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      PluginPackages.trustKey: jsonEncode(keys),
    });
    prefs = await SharedPreferences.getInstance();
    dir = await Directory.systemTemp.createTemp('previous-publisher-');
    original = await receipt(old, '1.0.0');
    site = await receipt(current, '1.1.0')
      ..['publisherRecovery'] = original;
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  test(
    'manual restore consumes the exact receipt and preserves disabled state',
    () async {
      final packages = await boot();
      await expectLater(packages.rollback(id), throwsStateError);
      expect(
        await packages.restorePreviousPublisher(
          id,
          confirm: (_) async => false,
        ),
        isFalse,
      );
      expect(packages.installedPublisher(id), current);
      expect(
        await packages.restorePreviousPublisher(
          id,
          confirm: (target) async {
            expect(target.version, '1.0.0');
            expect(target.publisher, old);
            return true;
          },
        ),
        isTrue,
      );
      final reopened = PluginPackages(dir, prefs, validate: (_) async {});
      expect(reopened.installedPublisher(id), old);
      expect(reopened.isEnabled(id), isFalse);
      expect(reopened.hasPublisherRecovery(id), isFalse);
      expect((await reopened.inspect(id))!.manifest.version, '1.0.0');
      await expectLater(reopened.rollback(id), throwsStateError);
    },
  );
  test('a forged ordinary previous pointer cannot change publisher', () async {
    site['previous'] = original['path'];
    site['previousDigest'] = original['digest'];
    final packages = await boot();
    await expectLater(packages.rollback(id), throwsStateError);
    expect(packages.installedPublisher(id), current);
  });
  for (final fault in [
    'domain',
    'permission',
    'publisher',
    'digest',
    'version',
    'missing',
    'revoked',
    'removed',
  ]) {
    test('restore rejects $fault before consent', () async {
      switch (fault) {
        case 'domain':
          site['authorization']['domains'] = [];
        case 'permission':
          original['authorization']['permissions'] = [];
        case 'publisher':
          original['publisherKey'] = keys[current];
        case 'digest':
          original['digest'] = 'not-the-installed-digest';
        case 'version':
          original['version'] = '0.1.0';
        case 'missing':
          original.remove('path');
        case 'revoked':
          await prefs.setString(
            PluginPackages.trustKey,
            jsonEncode({current: keys[current]}),
          );
        case 'removed':
          site['removed'] = true;
      }
      final packages = await boot();
      var asked = false;
      await expectLater(
        packages.restorePreviousPublisher(
          id,
          confirm: (_) async {
            asked = true;
            return true;
          },
        ),
        throwsA(anyOf(isA<StateError>(), isA<FormatException>())),
      );
      expect(asked, isFalse);
      expect(packages.installedPublisher(id), current);
    });
  }
  test('changing state during confirmation invalidates the decision', () async {
    final packages = await boot();
    await expectLater(
      packages.restorePreviousPublisher(
        id,
        confirm: (_) async {
          await packages.setEnabled(id, true);
          return true;
        },
      ),
      throwsStateError,
    );
    expect(packages.installedPublisher(id), current);
    expect(packages.isEnabled(id), isTrue);
    await packages.revokePublisher(old);
    expect(packages.hasPublisherRecovery(id), isFalse);
  });
  for (final leave in [false, true]) {
    testWidgets(
      'restore refreshes cached updates after leaving the screen = $leave',
      (tester) async {
        await prefs.setString(
          PluginPackages.installedKey,
          jsonEncode({id: site}),
        );
        await prefs.setString(
          PluginRepositories.checkedKey,
          DateTime.now().toUtc().toIso8601String(),
        );
        await prefs.setString(PluginRepositories.updatesKey, '[]');
        await prefs.setBool(PluginRepositories.checkKey, true);
        await prefs.setStringList(PluginRepositories.key, [
          'https://test.invalid/index.json',
        ]);
        final ready = Completer<void>();
        final release = Completer<void>();
        final packages = PluginPackages(
          dir,
          prefs,
          validate: (_) async {
            ready.complete();
            await release.future;
          },
        );
        final store = SourceStore(
          prefs,
          SourceSecrets(
            read: (_) async => null,
            write: (_, _) async {},
            delete: (_) async {},
          ),
        );
        final platform = PlatformSourceBridge(store);
        final bridge = SourceHostBridge(store, platformCall: platform.call);
        var requests = 0;
        bridge.http.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (o, h) {
              requests++;
              h.reject(DioException(requestOptions: o));
            },
          ),
        );
        final registry = SourceRegistry(
          store,
          packages,
          bridge,
          platform,
          useHostPersistence: false,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((_) async => registry),
              sharedPreferencesProvider.overrideWithValue(prefs),
            ],
            child: MaterialApp(
              initialRoute: '/plugins',
              routes: {
                '/': (_) => const Scaffold(body: Text('Outside')),
                '/plugins': (_) => const PluginManager(),
              },
            ),
          ),
        );
        Future<void> waitFor(bool Function() predicate) async {
          for (var i = 0; i < 120 && !predicate(); i++) {
            await tester.runAsync(() async {
              await Future<void>.delayed(const Duration(milliseconds: 30));
            });
            await tester.pump(const Duration(milliseconds: 45));
          }
          expect(predicate(), isTrue);
          await tester.pump(const Duration(milliseconds: 450));
        }

        Future<void> click(Finder f) async {
          await tester.ensureVisible(f);
          await tester.pump(const Duration(milliseconds: 450));
          await tester.tap(f);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
        }

        await waitFor(
          () => find
              .textContaining('1.1.0 · wowgallery.sites')
              .evaluate()
              .isNotEmpty,
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(MaterialApp)),
          listen: false,
        );
        // Prime the provider as well as the persistent 24-hour cache.
        var primed = false;
        container.read(pluginUpdatesProvider.future).then((_) {
          primed = true;
        });
        await waitFor(() => primed);
        await click(find.byIcon(Icons.more_horiz_rounded).first);
        await click(find.text(ht('hRestorePublisher')));
        await waitFor(
          () => find.text(ht('hRestoreVersion')).evaluate().isNotEmpty,
        );
        await click(find.text(ht('hRestoreVersion')));
        await waitFor(() => ready.isCompleted);
        if (leave) {
          await tester.binding.handlePopRoute();
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          await waitFor(() => find.byType(PluginManager).evaluate().isEmpty);
          expect(find.text('Outside'), findsOneWidget);
        }
        release.complete();
        await waitFor(() => packages.installedPublisher(id) == old);
        for (var n = 0; n < 3; n++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final cache = prefs.containsKey(PluginRepositories.updatesKey);
        final checked = prefs.containsKey(PluginRepositories.checkedKey);
        final revision = prefs.getInt(PluginRepositories.revisionKey) ?? 0;
        expect(revision, 1);
        final counts = requests;
        final fresh = container.read(pluginUpdatesProvider.future);
        var complete = false;
        fresh.then((_) {
          complete = true;
        });
        await waitFor(() => complete);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await registry.disposeCache();
          await store.pendingSaves;
          store.dispose();
        });
        expect(
          requests - counts,
          1,
          reason: 'The next check must not silently return outdated results.',
        );
        expect(
          cache || checked,
          isFalse,
          reason:
              'A successful recovery must invalidate pre-transfer update checks after leaving the page too.',
        );
      },
    );
  }
}
