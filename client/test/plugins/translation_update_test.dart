import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/error_message.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:flutter/widgets.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  test(
    'same host interprets signed translation-only update, restart and rollback without changing source code',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final root = await Directory.systemTemp.createTemp('translation-update-');
      addTearDown(() => root.delete(recursive: true));
      final signer = Ed25519(), key = await Ed25519().newKeyPair();
      final publicKey = await key.extractPublicKey();
      const source =
          "dynamic sourcePlugin(Map request) => {'operations':['browse'], 'entries':[{'id':'feed','label':'原文','labelKey':'feed'}]};";
      const runtime = PluginRuntime();
      Future<dynamic> execute(SourcePackage package) => runtime.execute(
        source: package.source,
        request: {'operation': 'describe', 'uiLocale': 'en'},
        host: (_, __) async => null,
      );
      Future<SignedPluginPackage> package(
        String version,
        String english,
      ) async {
        final archive = Archive()
          ..addFile(
            ArchiveFile.string(
              'manifest.json',
              jsonEncode({
                'id': 'translation',
                'name': 'Translation fixture',
                'version': version,
                'sdkMajor': 1,
                'minSdkVersion': '1.11.0',
                'publisher': 'fixture',
                'permissions': [],
                'domains': [],
                'i18n': {
                  'defaultLocale': 'zh-Hans',
                  'locales': {
                    'zh-Hans': {'feed': '原文'},
                    'en': {'feed': english},
                  },
                },
              }),
            ),
          )
          ..addFile(ArchiveFile.string('main.dart', source));
        final bytes = ZipEncoder().encode(archive);
        final signature = await signer.sign(bytes, keyPair: key);
        return SignedPluginPackage(bytes, signature.bytes, publicKey.bytes);
      }

      PluginPackages store() => PluginPackages(
        root,
        prefs,
        validate: (p) async {
          SourceDescription.fromJson(jsonMap(await execute(p)));
        },
      );
      final packages = store();
      await packages.trust('fixture', publicKey.bytes);
      final first = await package('1.0.0', 'Feed');
      await packages.install(first);
      final active = (await packages.active('translation'))!;
      expect(
        active.manifest.localization.declaration(
          await execute(active),
          'en',
        )['entries'][0]['label'],
        'Feed',
      );
      final updated = await package('1.0.1', 'New translation');
      await packages.install(updated);
      final restarted = store();
      final newActive = (await restarted.active('translation'))!;
      expect(newActive.source, active.source);
      expect(
        newActive.manifest.localization.declaration(
          await execute(newActive),
          'en',
        )['entries'][0]['label'],
        'New translation',
      );
      await expectLater(
        restarted.install(
          SignedPluginPackage(
            updated.bytes,
            List.filled(64, 0),
            publicKey.bytes,
          ),
        ),
        throwsFormatException,
      );
      expect(
        (await restarted.active('translation'))!.manifest.version,
        '1.0.1',
      );
      await restarted.rollback('translation');
      final restored = (await restarted.active('translation'))!;
      expect(
        restored.manifest.localization.declaration(
          await execute(restored),
          'en',
        )['entries'][0]['label'],
        'Feed',
      );
      final legacy = SourceDescription.fromJson({
        'operations': ['browse'],
        'entries': [
          {'id': 'feed', 'label': 'Legacy source'},
        ],
      });
      expect(legacy.capabilities.entries.single['label'], 'Legacy source');
    },
  );
  test(
    'persisted default errors and legacy host status localize after restart',
    () {
      HostStrings.locale = const Locale('en');
      expect(
        ErrorMessage.fromJson({
          'code': 'storage',
          'messageArgs': {},
        }, '下载失败，请重试').render(),
        'Download failed. Try again',
      );
      expect(hostLabel('Sign in'), 'Sign in');
      HostStrings.locale = const Locale('zh');
      expect(hostLabel('Sign in'), '登录');
      expect(renderHostStatus('Download failed. Try again'), '下载失败，请重试');
    },
  );
}
