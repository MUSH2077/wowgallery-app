import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/settings_metadata.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/playback_capabilities.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  test(
    'a new signed package can add and roll back optional playback without a bundled entry',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final root = await Directory.systemTemp.createTemp(
        'boundary-interpreter-',
      );
      addTearDown(() => root.delete(recursive: true));
      final signer = Ed25519();
      final key = await signer.newKeyPair();
      final public = await key.extractPublicKey();
      const runtime = PluginRuntime();
      final packages = PluginPackages(
        root,
        prefs,
        validate: (package) async {
          SourceDescription.fromJson(
            jsonMap(
              await runtime.execute(
                source: package.source,
                request: {'operation': 'describe', 'validateOnly': true},
                host: (op, args) async =>
                    throw StateError('Unexpected bridge call'),
              ),
            ),
          );
        },
      );
      await packages.trust('fixture', public.bytes);
      final id = 'stream-${DateTime.now().microsecondsSinceEpoch}';
      final store = SourceStore(
        prefs,
        SourceSecrets(
          read: (_) async => throw StateError('Unexpected credential read'),
          write: (_, _) async =>
              throw StateError('Unexpected credential write'),
          delete: (_) async =>
              throw StateError('Unexpected credential deletion'),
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
      addTearDown(registry.disposeCache);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final provider = inspectedManifestProvider((registry, id));
      final subscription = container.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      expect(await container.read(provider.future), isNull);

      Future<void> expectLocalVersion(String version, bool overlay) async {
        await container.pump();
        expect((await container.read(provider.future))?.version, version);
        final local = await registry.localPluginSpecification(id);
        expect(
          PlaybackCapabilities(
            local,
          ).forAsset(VideoFeature.danmaku, {'danmaku': true}),
          overlay ? 'timeline' : null,
        );
      }

      Future<SignedPluginPackage> signed(
        String version,
        Map<String, dynamic> description,
      ) async {
        final source =
            "import 'dart:convert'; Future<dynamic> sourcePlugin(Map request) async => jsonDecode(${jsonEncode(jsonEncode(description))});";
        final manifest = {
          'id': id,
          'name': 'Fixture',
          'version': version,
          'sdkMajor': 1,
          'publisher': 'fixture',
          'permissions': [],
        };
        final archive = Archive()
          ..addFile(ArchiveFile.string('manifest.json', jsonEncode(manifest)))
          ..addFile(ArchiveFile.string('main.dart', source));
        final bytes = ZipEncoder().encode(archive);
        return SignedPluginPackage(
          bytes,
          (await signer.sign(bytes, keyPair: key)).bytes,
          public.bytes,
        );
      }

      Future<SourceDescription> read() async {
        final package = (await packages.inspect(id))!;
        final raw = await runtime.execute(
          source: package.source,
          request: {'operation': 'describe'},
          host: (op, args) async => throw StateError(op),
        );
        return SourceDescription.fromJson(jsonMap(raw));
      }

      for (final overlay in [false, true]) {
        await packages.install(
          await signed(overlay ? '1.0.1' : '1.0.0', {
            'operations': ['resolveMedia', if (overlay) 'timeline'],
            'playback': {
              'containers': ['video/mp4'],
              if (overlay) 'danmakuOperation': 'timeline',
            },
          }),
        );
        expect(packages.bundled, isEmpty);
        expect(packages.pluginIds, contains(id));
        await expectLocalVersion(overlay ? '1.0.1' : '1.0.0', overlay);
        final description = await read();
        expect(description.playback.supported, isTrue);
        expect(
          description.playback.danmakuOperation,
          overlay ? 'timeline' : null,
        );
      }
      await packages.rollback(id);
      await expectLocalVersion('1.0.0', false);
      expect((await read()).playback.danmakuOperation, isNull);
    },
  );
}
