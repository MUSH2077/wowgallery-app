import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

import 'dash_media_description_test.dart' as fixture;

Future<SourceRegistry> registry(
  Map<String, dynamic> media, {
  bool grantDash = true,
  SourcePackage? sourcePackage,
  SourceSecrets? sourceSecrets,
  Duration Function()? mediaResourceClock,
  PluginPackages Function(PluginPackages)? wrapPackages,
  PluginRuntime runtime = const PluginRuntime(),
}) async {
  SharedPreferences.setMockInitialValues({});
  final store = SourceStore(
    await SharedPreferences.getInstance(),
    sourceSecrets ??
        SourceSecrets(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
        ),
  );
  await store.save(
    const SourceInstance(id: 'dash.one', pluginId: 'dash', name: 'Dash'),
  );
  final source =
      sourcePackage ??
      SourcePackage(
        PluginManifest.fromJson({
          'id': 'dash',
          'name': 'Dash',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': ['http'],
          'domains': ['media.example'],
          if (grantDash) 'requiredHostCapabilities': ['media.dash'],
        }),
        '''
dynamic sourcePlugin(Map request) {
  if(request['operation']=='describe') return {
    'operations':['resolveMedia'],
    'playback':{'containers':['application/dash+xml']}
  };
  return ${jsonEncode(media)};
}
''',
      );
  final platform = PlatformSourceBridge(store);
  final packages = PluginPackages(
    Directory.systemTemp,
    store.preferences,
    validate: (_) async {},
    bundled: {'dash': source},
  );
  return SourceRegistry(
    store,
    wrapPackages?.call(packages) ?? packages,
    SourceHostBridge(store, platformCall: platform.call),
    platform,
    runtime: runtime,
    useHostPersistence: false,
    mediaResourceClock: mediaResourceClock,
  );
}

void main() {
  const ref = AssetRef(
    WorkRef('dash.one', 'video:BVfixture'),
    'cid:100',
    variantId: '80-avc-30280-aac',
  );
  test(
    'registry authorizes DASH and revokes all tracks on account invalidation',
    () async {
      final source = await registry(fixture.description());
      final session = await source.openPlayback(ref);
      addTearDown(session.close);
      expect(session.uri.path, endsWith('/manifest.mpd'));
      await source.invalidateAccount('dash.one');
      expect(session.isClosed, isTrue);
    },
  );
  test(
    'unauthorized track and mirror domains cannot hide behind an authorized video',
    () async {
      for (final mirror in [false, true]) {
        final raw = fixture.description();
        if (mirror) {
          (raw['video'] as Map)['backupResources'] = [
            <String, dynamic>{
              'kind': 'http',
              'mimeType': 'video/mp4',
              'locator': 'https://forbidden.example/mirror',
            },
          ];
        } else {
          ((raw['audio'] as Map)['resource'] as Map)['locator'] =
              'https://forbidden.example/audio';
        }
        final source = await registry(raw);
        addTearDown(source.disposeCache);
        await expectLater(
          source.openPlayback(ref),
          throwsA(isA<PluginExecutionException>()),
        );
      }
    },
  );
  test(
    'DASH requires a signed capability and preserves the requested selection',
    () async {
      final ungranted = await registry(fixture.description(), grantDash: false);
      await expectLater(
        ungranted.openPlayback(ref),
        throwsA(isA<PluginExecutionException>()),
      );
      final raw = fixture.description()..['variantId'] = 'different';
      final changed = await registry(raw);
      await expectLater(
        changed.openPlayback(ref),
        throwsA(isA<PluginExecutionException>()),
      );
    },
  );
}
