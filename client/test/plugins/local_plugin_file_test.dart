import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/plugin_manager.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_repositories.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  late Directory dir;
  late SharedPreferences prefs;
  late PluginPackages packages;
  final signer = Ed25519();
  late SimpleKeyPair pair;
  late SimplePublicKey key;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    dir = await Directory.systemTemp.createTemp('wg-local-');
    packages = PluginPackages(
      dir,
      prefs,
      validate: (p) async {
        if (p.source == 'bad') throw StateError('rejected');
      },
    );
    pair = await signer.newKeyPair();
    key = await pair.extractPublicKey();
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  Future<String> document(
    List<String> ids, {
    String publisher = 'demo',
    String version = '1.0.0',
    String? bad,
    bool corrupt = false,
  }) async {
    final entries = <Map<String, String>>[];
    for (final id in ids) {
      final manifest = {
        'id': id,
        'publisher': publisher,
        'version': version,
        'name': 'Example',
        'sdkMajor': 1,
        'domains': ['example.org'],
        'permissions': ['http'],
      };
      final bytes = ZipEncoder().encode(
        Archive()
          ..addFile(ArchiveFile.string('manifest.json', jsonEncode(manifest)))
          ..addFile(
            ArchiveFile.string('main.dart', bad == id ? 'bad' : 'source'),
          ),
      );
      final sig = await signer.sign(bytes, keyPair: pair);
      entries.add({
        'package': base64Encode([...bytes, if (corrupt) 0]),
        'signature': base64Encode(sig.bytes),
      });
    }
    return jsonEncode({
      'format': 'wowgallery-local-plugins',
      'version': 1,
      'publicKey': base64Encode(key.bytes),
      'packages': entries,
    });
  }

  Future<void> install(LocalPluginReview review, Set<String> ids) =>
      review.install(ids, checkSources: (_) {}, onInstalled: (_) async {});
  test(
    'preview and selection do not subscribe, grant unchecked plugins or change disabled state',
    () async {
      final raw = await document(['one', 'two']);
      final file = await LocalPluginFile.parse(raw);
      final review = file.review(packages);
      expect(review.available.length, 2);
      expect(packages.trusts('demo', key.bytes), isFalse);
      expect(packages.pluginIds, isEmpty);
      await install(review, {'one'});
      expect(packages.pluginIds, {'one'});
      expect(
        packages.matchesInstalledRole(
          const SourceInstance(
            id: 'one.content',
            pluginId: 'one',
            name: 'Content',
          ),
        ),
        isTrue,
      );
      expect(
        packages.matchesInstalledRole(
          const SourceInstance(
            id: 'one.service',
            pluginId: 'one',
            name: 'Legacy',
            role: SourcePluginRole.imageSearch,
          ),
        ),
        isFalse,
      );
      expect(prefs.containsKey(PluginRepositories.key), isFalse);
      expect(file.review(packages).current, {'one'});
      await packages.setEnabled('one', false);
      final update = await LocalPluginFile.parse(
        await document(['one'], version: '1.1.0'),
      );
      await install(update.review(packages), {'one'});
      expect(packages.isEnabled('one'), isFalse);
      expect(file.review(packages).blocked, {'one'});
      final foreign = await LocalPluginFile.parse(
        await document(['one'], publisher: 'other', version: '2.0.0'),
      );
      expect(foreign.review(packages).blocked, {'one'});
    },
  );
  test(
    'damaged, duplicate, reserved and unsigned inputs fail before trust',
    () async {
      for (final raw in [
        '{}',
        'invalid',
        await document(['one'], corrupt: true),
        await document(['one', 'one']),
        await document(['device']),
        await document(['one'], publisher: 'wowgallery.sites'),
      ]) {
        await expectLater(LocalPluginFile.parse(raw), throwsFormatException);
      }
      expect(prefs.getKeys(), isEmpty);
    },
  );
  test(
    'stale selection and partial failure cannot replace previous installations',
    () async {
      final file = await LocalPluginFile.parse(
        await document(['one', 'two'], bad: 'two'),
      );
      final review = file.review(packages);
      await expectLater(install(review, {'one', 'two'}), throwsStateError);
      expect(packages.pluginIds, {'one'});
      await expectLater(install(review, {'one'}), throwsStateError);
      final next = file.review(packages);
      await packages.revokePublisher('demo');
      await expectLater(
        install(next, {'two'}),
        throwsA(isA<PluginTrustRequired>()),
      );
      expect(packages.isEnabled('one'), isFalse);
      await file.review(packages).restoreTrust();
      expect(packages.trusts('demo', key.bytes), isTrue);
      expect(packages.isEnabled('one'), isFalse);
    },
  );
  for (final theme in Brightness.values) {
    testWidgets('narrow screen local review and cancel $theme', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final raw = await document(['one', 'two']);
      const channel = MethodChannel('io.wowgallery.wowgallery/local_storage');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.method, 'importLocalPlugins');
        return raw;
      });
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
        ),
      );
      final platform = PlatformSourceBridge(store);
      final registry = SourceRegistry(
        store,
        packages,
        SourceHostBridge(store, platformCall: platform.call),
        platform,
        useHostPersistence: false,
      );
      await store.save(
        const SourceInstance(
          id: 'one.default',
          pluginId: 'one',
          name: 'Retained',
        ),
      );
      addTearDown(() async {
        await registry.disposeCache();
        await store.pendingSaves;
        store.dispose();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
            sharedPreferencesProvider.overrideWithValue(prefs),
          ],
          child: MaterialApp(
            theme: ThemeData(brightness: theme),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const PluginManager(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final open = find.byKey(const ValueKey('install-local-plugins'));
      expect(tester.getSize(open).height, greaterThanOrEqualTo(48));
      await tester.tap(open);
      // The manager keeps an indeterminate progress bar behind the review.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('local-plugin-one')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextButton),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(packages.pluginIds, isEmpty);
      expect(packages.trusts('demo', key.bytes), isFalse);
      expect(store.instances.single.id, 'one.default');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
