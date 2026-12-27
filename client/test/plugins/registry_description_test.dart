import 'dart:io';
import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

class DescriptionBridge extends SourceHostBridge {
  DescriptionBridge(super.store, {required this.cache})
    : super(platformCall: (_, __, ___, ____) async => null);
  final bool cache;
  int revision = 0;
  @override
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String operation,
    Map<String, dynamic> args,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) async => {
    'operations': ['search'],
    'performance': {'cacheValidatedDescription': cache},
    'actions': [
      {'label': '${instance.id}:${args['locale']}:$revision'},
    ],
  };
}

Future<(SourceRegistry, DescriptionBridge)> fixture({
  bool cache = true,
  String Function()? locale,
  String? sourceText,
  Directory? packageRoot,
}) async {
  SharedPreferences.setMockInitialValues({});
  final store = SourceStore(
    await SharedPreferences.getInstance(),
    SourceSecrets(
      read: (_) async => null,
      write: (_, __) async {},
      delete: (_) async {},
    ),
  );
  for (final id in ['one', 'two']) {
    await store.save(SourceInstance(id: id, pluginId: 'sample', name: id));
  }
  final source = SourcePackage(
    PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
    }),
    sourceText ??
        "Future<dynamic> sourcePlugin(Map r) async => await hostCall('http', {'locale':r['uiLocale']});",
  );
  final bridge = DescriptionBridge(store, cache: cache);
  return (
    SourceRegistry(
      store,
      PluginPackages(
        packageRoot ?? Directory.systemTemp,
        store.preferences,
        bundled: {'sample': source},
        validate: (_) async {},
      ),
      bridge,
      PlatformSourceBridge(store),
      uiLocale: locale,
      useHostPersistence: false,
    ),
    bridge,
  );
}

void main() {
  test(
    'disabled plugin declarations stay local and never reactivate the package',
    () async {
      final root = await Directory.systemTemp.createTemp('local-declarations-');
      addTearDown(() => root.delete(recursive: true));
      final (registry, _) = await fixture(
        sourceText:
            "Future<dynamic> sourcePlugin(Map r) async => {'operations':['creatorWorks']};",
        packageRoot: root,
      );
      final source = registry.packages.bundled['sample']!;
      final archive = Archive()
        ..addFile(
          ArchiveFile.string(
            'manifest.json',
            jsonEncode(source.manifest.toJson()),
          ),
        )
        ..addFile(ArchiveFile.string('main.dart', source.source));
      final bytes = ZipEncoder().encode(archive);
      final signer = Ed25519(), key = await Ed25519().newKeyPair();
      final public = await key.extractPublicKey();
      await registry.packages.trust('test', public.bytes);
      await registry.packages.install(
        SignedPluginPackage(
          bytes,
          (await signer.sign(bytes, keyPair: key)).bytes,
          public.bytes,
        ),
      );
      await registry.packages.setEnabled('sample', false);
      final before = registry.packages.activationRevision;
      expect(
        (await registry.localSpecification('one')).creatorIntegration.streams,
        hasLength(1),
      );
      expect(
        (await registry.localPluginSpecification(
          'sample',
        )).creatorIntegration.streams,
        hasLength(1),
      );
      expect(registry.packages.isEnabled('sample'), false);
      expect(registry.packages.activationRevision, before);
    },
  );
  test(
    'local declarations forbid plugin network access even when validateOnly is ignored',
    () async {
      final (registry, _) = await fixture();
      await expectLater(
        registry.localSpecification('one'),
        throwsA(
          isA<PluginExecutionException>().having(
            (error) => error.code,
            'code',
            'metadata_io',
          ),
        ),
      );
      final accepted = await registry.specification('one');
      final local = await registry.localSpecification('one');
      expect(local.actions.single['label'], accepted.actions.single['label']);
    },
  );
  for (final cache in [true, false]) {
    test(
      'declaration reuse follows source policy and isolates returned maps: $cache',
      () async {
        final (registry, bridge) = await fixture(cache: cache);
        final first = await registry.specification('one');
        expect(first.actions.single['label'], 'one:en:0');
        first.actions.single['label'] = 'caller edit';
        bridge.revision = 1;
        final next = await registry.specification('one');
        expect(next.actions.single['label'], cache ? 'one:en:0' : 'one:en:1');
      },
    );
  }

  test(
    'declarations isolate account invalidation and follow the current UI locale',
    () async {
      var locale = 'en';
      final (registry, bridge) = await fixture(locale: () => locale);
      await registry.specification('one');
      await registry.specification('two');
      bridge.revision = 1;
      await registry.invalidateAccount('one');
      expect(
        (await registry.specification('one')).actions.single['label'],
        'one:en:1',
      );
      expect(
        (await registry.specification('two')).actions.single['label'],
        'two:en:0',
      );
      locale = 'zh';
      expect(
        (await registry.specification('two')).actions.single['label'],
        'two:zh:1',
      );
    },
  );

  test(
    'settings declarations remain available for disabled instances',
    () async {
      final (registry, bridge) = await fixture();
      await registry.specification('one');
      bridge.revision = 1;
      await registry.store.save(
        registry.store.find('one').copyWith(enabled: false),
      );
      expect(
        (await registry.specification('one')).actions.single['label'],
        'one:en:1',
      );
    },
  );
}
