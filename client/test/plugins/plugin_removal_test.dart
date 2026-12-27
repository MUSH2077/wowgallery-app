import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/plugin_manager.dart';
import 'package:wowgallery/plugins/distribution_policy.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  test(
    'credential purge keeps a barrier across restart and deletes obsolete fields only for this instance',
    () async {
      final data = <String, String>{
        'wowgallery_source:a:accessToken': 'old',
        'wowgallery_source:a:otherField': 'old custom',
        'wowgallery_source:aa:accessToken': 'other',
      };
      var fail = true;
      SourceSecrets open() => SourceSecrets(
        storedKeys: () async => data.keys,
        read: (k) async => data[k],
        write: (k, v) async {
          data[k] = v;
        },
        delete: (k) async {
          if (fail) throw StateError('simulated');
          data.remove(k);
        },
      );
      final first = open();
      await first.commitSession(
        'a',
        {'accessToken': 'new'},
        ['accessToken'],
        () {},
      );
      await expectLater(
        first.clearInstance('a', ['accessToken']),
        throwsStateError,
      );
      final second = open();
      expect(await second.read('a', 'accessToken'), isNull);
      fail = false;
      await second.clearInstance('a', ['accessToken']);
      expect(await open().read('a', 'accessToken'), isNull);
      expect(data, {'wowgallery_source:aa:accessToken': 'other'});
    },
  );

  test(
    'retired installs stay manageable without loading code or mutating unrelated installs',
    () async {
      SharedPreferences.setMockInitialValues({
        PluginPackages.installedKey: jsonEncode({
          for (final id in ['pixiv-web', 'danbooru-read', 'pixiv', 'danbooru'])
            id: {
              'authorization': {'publisher': DistributionPolicy.sites},
              'enabled': true,
              'path': 'unreadable',
            },
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final packages = PluginPackages(
        Directory.systemTemp,
        prefs,
        validate: (_) async {
          fail('no activation');
        },
      );
      for (final id in ['pixiv-web', 'danbooru-read']) {
        expect(packages.pluginIds, contains(id));
        expect(packages.canRemove(id), isTrue);
        expect(packages.isEnabled(id), isFalse);
        expect(await packages.active(id), isNull);
        expect(await packages.inspect(id), isNull);
        await expectLater(packages.setEnabled(id, true), throwsStateError);
        await expectLater(packages.rollback(id), throwsStateError);
      }
      expect(packages.isEnabled('pixiv'), isTrue);
      expect(packages.isEnabled('danbooru'), isTrue);
      expect(DistributionPolicy.retiredSite('pixiv-web', 'other'), isFalse);
    },
  );

  test(
    'unexpected package directory contents are preserved on retry',
    () async {
      final dir = await Directory.systemTemp.createTemp('remove-package-');
      addTearDown(() => dir.delete(recursive: true));
      final artifact = File('${dir.path}/example/1.0.0-1/other.txt');
      await artifact.create(recursive: true);
      SharedPreferences.setMockInitialValues({
        PluginPackages.installedKey: jsonEncode({
          'example': {'path': 'example/1.0.0-1'},
        }),
      });
      final packages = PluginPackages(
        dir,
        await SharedPreferences.getInstance(),
        validate: (_) async {},
      );
      await expectLater(
        packages.removePackage(
          'example',
          epoch: 0,
          instances: [],
          stop: (_) async {},
        ),
        throwsStateError,
      );
      expect(packages.isRemoving('example'), isTrue);
      expect(await artifact.exists(), isTrue);
      expect(await packages.active('example'), isNull);
    },
  );

  testWidgets(
    'disabled external plugin can be removed offline with explicit confirmation',
    (tester) async {
      const id = 'example';
      SharedPreferences.setMockInitialValues({
        PluginPackages.installedKey: jsonEncode({
          id: {'enabled': false, 'removed': true},
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
        ),
      );
      final packages = PluginPackages(
        Directory('unused-test-root'),
        prefs,
        validate: (_) async {},
      );
      final registry = SourceRegistry(
        store,
        packages,
        SourceHostBridge(store, platformCall: (_, _, _, _) async => null),
        PlatformSourceBridge(store),
        useHostPersistence: false,
      );
      final queue = SourceDownloadQueue(registry, SourceDownloadStore(prefs));
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            sourceRegistryProvider.overrideWith((_) async => registry),
            sourceDownloadsProvider.overrideWith((_) async => queue),
          ],
          child: const MaterialApp(home: PluginManager()),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> open() async {
        await tester.tap(find.byKey(const ValueKey('plugin-actions:example')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin-delete:example')));
        // The manager remains busy behind the modal until the user decides.
        await tester.pump();
        await tester.pump(const Duration(milliseconds:600));
        await tester.pump(const Duration(milliseconds:600));
      }

      await open();
      expect(packages.pluginIds, contains(id));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(packages.pluginIds, contains(id));
      await open();
      final button = find.textContaining(RegExp(r'^(删除插件|Delete plugin)$'));
      expect(button, findsOneWidget);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds:500));
      await tester.runAsync(() async {
        for (var i = 0; i < 100 && !packages.wasDeleted(id); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(packages.wasDeleted(id), isTrue);
      expect(find.byKey(const ValueKey('plugin-card:example')), findsNothing);
    },
  );
}
