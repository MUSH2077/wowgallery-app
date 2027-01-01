import '../support/plugin_removal_flow.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:wowgallery/plugins/plugin_appearance_store.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_removal_coordinator.dart';
import 'package:wowgallery/plugins/source_auth.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/plugins/distribution_policy.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

class _AppearancePreferences extends InMemorySharedPreferencesStore {
  _AppearancePreferences() : super.empty();
  bool reject = false;
  @override
  Future<bool> setValue(String type, String key, Object value) {
    if (reject && key.endsWith(PluginAppearanceStore.storageKey)) {
      return Future.value(false);
    }
    return super.setValue(type, key, value);
  }
}

void main() {
  test(
    'a rejected appearance deletion preserves the avatar after reopening and can be retried',
    () async {
      SharedPreferences.setMockInitialValues({});
      final platform = _AppearancePreferences();
      SharedPreferencesStorePlatform.instance = platform;
      final prefs = await SharedPreferences.getInstance();
      final dir = await Directory.systemTemp.createTemp('retained_avatar_');
      addTearDown(() => dir.delete(recursive: true));
      const name = 'one-custom-v1.png';
      final file = File('${dir.path}/avatars/$name');
      await file.create(recursive: true);
      await file.writeAsBytes([1, 2, 3]);
      await prefs.setString(
        PluginAppearanceStore.storageKey,
        jsonEncode({
          'one': {'avatarMode': 'custom', 'avatarFile': name, 'revision': 1},
          'other': {'themeColorMode': 'none'},
        }),
      );
      final store = PluginAppearanceStore(dir, prefs);
      platform.reject = true;
      await expectLater(store.removeInstance('one'), throwsStateError);
      expect(store.configFor('one').avatarFile, name);
      expect(await file.exists(), isTrue);
      expect(PluginAppearanceStore(dir, prefs).peekAvatarBytes('one'), [
        1,
        2,
        3,
      ]);
      await prefs.reload();
      final reopened = PluginAppearanceStore(dir, prefs);
      expect(reopened.peekAvatarBytes('one'), [1, 2, 3]);
      platform.reject = false;
      await reopened.removeInstance('one');
      expect(await file.exists(), isFalse);
      expect(reopened.peekAvatarBytes('one'), isNull);
      await prefs.reload();
      final after = PluginAppearanceStore(dir, prefs);
      expect(after.configFor('one').avatarFile, isNull);
      expect(after.configFor('other').themeColorMode, 'none');
    },
  );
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

  test(
    'two sources are stopped without claiming orphan or unrelated tasks',
    () async {
      const id = 'example';
      SharedPreferences.setMockInitialValues({
        PluginPackages.installedKey: jsonEncode({
          id: {'version': '1.0.0', 'enabled': true},
        }),
        SourceAuthentication.pendingKey: jsonEncode({'instanceId': 'one'}),
      });
      final prefs = await SharedPreferences.getInstance();
      final data = <String, String>{};
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (k) async => data[k],
          write: (k, v) async {
            data[k] = v;
          },
          delete: (k) async {
            data.remove(k);
          },
          storedKeys: () async => data.keys,
        ),
      );
      for (final name in ['one', 'two', 'other']) {
        await store.save(
          SourceInstance(
            id: name,
            pluginId: name == 'other' ? 'untouched' : id,
            name: name,
            config: const {'theme': 'green'},
          ),
        );
        await store.secrets.write(name, 'customSecret', 'synthetic');
      }
      final dir = await Directory.systemTemp.createTemp('two-sources-');
      addTearDown(() => dir.delete(recursive: true));
      final packages = PluginPackages(dir, prefs, validate: (_) async {});
      final registry = SourceRegistry(
        store,
        packages,
        SourceHostBridge(store, platformCall: (_, _, _, _) async => null),
        PlatformSourceBridge(store),
        useHostPersistence: false,
      );
      final queue = SourceDownloadQueue(registry, SourceDownloadStore(prefs));
      addTearDown(queue.dispose);
      SourceDownload task(String name) => SourceDownload(
        id: name,
        ref: AssetRef(WorkRef(name, '42'), 'image'),
        fileName: 'test.png',
        mimeType: 'image/png',
      );
      queue.value = [task('missing'), task('one'), task('other')];
      final stale = PluginRemovalPreview(registry, queue, id);
      queue.value = [...queue.value, task('two')];
      await expectLater(stale.remove(), throwsStateError);
      expect(packages.isRemoving(id), isFalse);
      final preview = PluginRemovalPreview(registry, queue, id);
      expect(preview.tasks, {'one', 'two'});
      await preview.remove();
      expect(queue.value.map((t) => t.status), [
        'queued',
        'paused',
        'queued',
        'paused',
      ]);
      expect(prefs.getString(SourceAuthentication.pendingKey), isNull);
      for (final name in ['one', 'two']) {
        expect(store.find(name).config['theme'], 'green');
        expect(await store.secrets.read(name, 'customSecret'), isNull);
        await expectLater(
          store.secrets.write(name, 'customSecret', 'late'),
          throwsStateError,
        );
      }
      expect(await store.secrets.read('other', 'customSecret'), 'synthetic');
      expect(packages.wasDeleted(id), isTrue);

      // A retained configuration can be forgotten even after its package
      // disappeared. Stale dialogs must not delete a renamed source.
      await store.saveSwitcherOrder(['one']);
      final retained = PluginRemovalPreview(registry, queue, id);
      await store.save(store.find('one').copyWith(name: 'renamed'));
      await expectLater(retained.forget('one'), throwsStateError);
      expect(store.find('one').name, 'renamed');
      final confirmed = PluginRemovalPreview(registry, queue, id);
      await expectLater(confirmed.forget('other'), throwsStateError);
      await confirmed.forget('one');
      expect(store.findOrNull('one'), isNull);
      expect(store.find('two').config['theme'], 'green');
      expect(store.find('other').config['theme'], 'green');
      expect(
        prefs.getStringList('wowgallery_source_switcher_order_v1'),
        isEmpty,
      );
      expect(packages.wasDeleted(id), isTrue);
    },
  );

  for (final purge in [false, true]) {
    testWidgets(
      'uninstall cancellation, retained source cleanup and opt-in purge ($purge)',
      (tester) async => checkPluginRemovalFlow(tester, deleteSettings: purge),
    );
  }
  testWidgets(
    'disabled external plugin can be removed offline with explicit confirmation',
    (tester) async {
      await checkPluginRemovalFlow(tester);
    },
  );
}
