import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/media_editor/editor_source_policy.dart';
import 'package:wowgallery/features/source_host/plugin_capability_tree.dart';
import 'package:wowgallery/features/source_host/settings_search_catalog.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/playback_capabilities.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'package:wowgallery/plugins/source_media_policy.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/source_user_backup.dart';

class BoundaryRegistry extends SourceRegistry {
  BoundaryRegistry(super.store, super.packages, super.bridge, super.platform)
    : super(useHostPersistence: false);
  final calls = <String>[];
  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    calls.add(operation);
    return super.call(
      instanceId,
      operation,
      parameters,
      cancellation: cancellation,
    );
  }
}

Future<Map<String, dynamic>> exercisePackages(
  Map<String, dynamic> input, {
  required String origin,
  Future<void> Function(BoundaryRegistry, String, bool)? render,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final root = Directory.systemTemp.createTempSync('plugin-boundary-');
  final packages = PluginPackages(root, prefs, validate: validateSourcePackage);
  final values = <String, String>{};
  final store = SourceStore(
    prefs,
    SourceSecrets(
      read: (k) async => values[k],
      write: (k, v) async {
        values[k] = v;
      },
      delete: (k) async {
        values.remove(k);
      },
    ),
  );
  final platform = PlatformSourceBridge(store);
  final registry = BoundaryRegistry(
    store,
    packages,
    SourceHostBridge(store, platformCall: platform.call),
    platform,
  );
  final entries = jsonMap(input['packages']);
  final key = base64Decode(input['key'] as String);
  SignedPluginPackage package(String name) {
    final entry = jsonMap(entries[name]);
    final bytes = base64Decode(entry['bytes'] as String);
    expect(sha256.convert(bytes).toString(), entry['sha256']);
    return SignedPluginPackage(
      bytes,
      base64Decode(entry['signature'] as String),
      key,
    );
  }

  Future<String> install(String name) async {
    final active = await packages.install(package(name));
    expect(active.manifest.id, entries[name]['id']);
    return active.manifest.id;
  }

  Future<String> add(
    String id,
    String label, {
    SourcePluginRole role = SourcePluginRole.content,
  }) async {
    final instance = await store.add(id, label, role: role);
    await store.save(
      instance.copyWith(config: {'baseUrl': origin, 'label': label}),
    );
    return instance.id;
  }

  final stages = <String>[];
  try {
    expect(packages.bundled, isEmpty);
    final candidate = package('plain');
    await expectLater(
      packages.install(candidate),
      throwsA(isA<PluginTrustRequired>()),
    );
    await packages.trust(input['publisher'] as String, key);
    final stream = await install('plain');
    final instance = await add(stream, 'Independent movie');
    final upgraded = package('track');
    await expectLater(
      packages.install(
        SignedPluginPackage(upgraded.bytes, List.filled(64, 0), key),
      ),
      throwsFormatException,
    );
    await expectLater(
      packages.install(package('expanded')),
      throwsA(isA<PluginPermissionRequired>()),
    );
    for (final invalid in ['future', 'broken']) {
      await expectLater(
        packages.install(package(invalid)),
        throwsFormatException,
      );
      expect((await packages.active(stream))!.manifest.version, '1.0.0');
    }
    stages.add('rejected-before-activation');
    Future<void> video(String stage, bool track) async {
      final offline = await registry.localPluginSpecification(stream);
      final spec = await registry.descriptionFor(instance);
      final expected = track ? 'timeline' : null;
      for (final d in [offline, spec]) {
        final features = PlaybackCapabilities(d);
        expect(features.supported, isTrue, reason: stage);
        expect(
          features.forAsset(VideoFeature.danmaku, {'danmaku': true}),
          expected,
          reason: stage,
        );
        expect(features.forAsset(VideoFeature.danmaku, {}), isNull);
        expect(
          videoControlsFor(
            playback: features,
          ).any((c) => c.id == 'video:danmakuStyle'),
          track,
        );
        expect(
          PluginCapabilityProfile.build(
            description: d,
            manifest: (await packages.active(stream))!.manifest,
            isZh: false,
          ).allLeaves.any((l) => l.id == 'videoDanmaku' && l.supported),
          track,
        );
      }
      expect(
        offersVideoSetting(registry, instance, VideoFeature.danmaku),
        track,
      );
      final media = await registry.openPlayback(
        AssetRef(WorkRef(instance, 'movie'), 'clip'),
        variantId: 'original',
      );
      await media.close();
      final before = registry.calls.length;
      if (render != null) await render(registry, instance, track);
      if (!track) {
        expect(registry.calls.skip(before), isNot(contains('timeline')));
      }
      stages.add(stage);
    }

    await video('plain', false);
    await install('track');
    await video('track', true);
    await packages.rollback(stream);
    await video('rollback', false);
    for (final name in ['local', 'remote']) {
      final id = await install(name);
      final d = await registry.localPluginSpecification(id);
      final policy = SourceMediaPolicy(d);
      final item = SourceMediaItem.fromJson({
        'id': 'photo',
        'mediaKind': 'image',
        'mimeType': 'image/jpeg',
      });
      expect(
        EditorSourcePolicy.allows((await packages.active(id))!.manifest),
        name == 'local',
      );
      expect(policy.forItem(item, SourceMediaUse.edit), name == 'local');
      expect(policy.forItem(item, SourceMediaUse.preview), isTrue);
      expect(policy.forItem(item, SourceMediaUse.download), isFalse);
      expect(policy.forItem(item, SourceMediaUse.offline), isFalse);
      stages.add(name);
    }
    final id = await install('content');
    final guest = await add(id, 'Guest'), signed = await add(id, 'Member');
    await store.secrets.write(signed, 'userId', 'synthetic');
    final d = await registry.descriptionFor(guest);
    final member = await registry.descriptionFor(signed);
    expect(SourceComments(d).send, isNull);
    expect(SourceComments(member).send, 'sendComment');
    final rejected = throwsA(
      isA<PluginExecutionException>().having(
        (e) => e.code,
        'code',
        'unsupported',
      ),
    );
    await expectLater(
      registry.call(guest, 'sendComment', {'id': 'same', 'text': 'no'}),
      rejected,
    );
    for (final instance in [guest, signed]) {
      final response = await registry.call(instance, 'comments', {
        'id': 'same',
      });
      expect(
        response['comments'][0]['text'],
        instance == guest ? 'Guest' : 'Member',
      );
    }
    final shelf = input['shelf'] as String, list = input['list'] as String;
    expect(
      creatorFilterKey(d.capabilities.controls('browse', list)),
      'authorAlias',
    );
    expect(d.searchEntry('works', null), list);
    expect(
      d.collectionDestination({'id': 'one'}, entry: shelf)?.parameters['group'],
      'one',
    );
    expect(SourceUserBackup.availableListIds(d), [shelf]);
    expect(d.canOpenPage('commitShelf'), isFalse);
    expect(
      (await registry.call(guest, 'search', {
        'query': 'example',
        'entry': list,
      }))['works'],
      isEmpty,
    );
    stages.add('remapped-content');
    final snapshot = registry.captureCompletedAuthentication(signed);
    await store.secrets.delete(signed, 'userId');
    await registry.invalidateAccount(signed);
    expect(snapshot.checkCurrent, throwsA(isA<PluginExecutionException>()));
    expect(SourceComments(await registry.descriptionFor(signed)).send, isNull);
    final prior = registry.captureCompletedAuthentication(guest);
    await packages.setEnabled(id, false);
    expect(prior.checkCurrent, throwsA(isA<PluginExecutionException>()));
    expect(packages.isEnabled(id), isFalse);
    await expectLater(
      registry.call(guest, 'comments', {'id': 'same'}),
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'disabled',
        ),
      ),
    );
    await packages.uninstall(id);
    await install('content');
    expect(prior.checkCurrent, throwsA(isA<PluginExecutionException>()));
    stages.add('isolation');
    final engine = await install('service');
    final pending = await add(
      engine,
      'Pending',
      role: SourcePluginRole.imageSearch,
    );
    final provider = (await packages.active(
      engine,
    ))!.manifest.imageSearchProvider!;
    expect(provider.structuredEnabled, isFalse);
    await expectLater(registry.call(pending, 'imageSearch', {}), rejected);
    await expectLater(
      registry.call(pending, 'browse', {}),
      throwsA(isA<PluginExecutionException>()),
    );
    stages.add('pending-provider');
    return {
      'stages': stages,
      'calls': registry.calls,
      'bundled': packages.bundled.length,
      'ids': packages.pluginIds.toList(),
      'digests': {for (final e in entries.entries) e.key: e.value['sha256']},
    };
  } finally {
    await registry.closePlayback();
    await registry.disposeCache();
    await store.pendingSaves;
    store.dispose();
    await root.delete(recursive: true);
  }
}
