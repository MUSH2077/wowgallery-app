import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_capability_policy.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

class _OfflineBridge extends SourceHostBridge {
  _OfflineBridge(super.store)
    : super(platformCall: (_, __, ___, ____) async => null);

  final requests = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> request(
    PluginManifest manifest,
    SourceInstance instance,
    Map<String, dynamic> arguments,
    CancelToken cancel,
  ) async {
    requests.add(arguments);
    return {'items': []};
  }
}

Future<(SourceRegistry, _OfflineBridge)> _fixture() async {
  SharedPreferences.setMockInitialValues({});
  final store = SourceStore(
    await SharedPreferences.getInstance(),
    SourceSecrets(
      read: (_) async => null,
      write: (_, __) async {},
      delete: (_) async {},
    ),
  );
  await store.save(
    const SourceInstance(id: 'one', pluginId: 'sample', name: 'One'),
  );
  final package = SourcePackage(
    PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'permissions': ['http'],
      'domains': ['example.invalid'],
    }),
    '''
Future<dynamic> sourcePlugin(Map r) async {
  if (r['operation'] == 'describe') return {
    'operations':['browse','search','accountInfo'],
    'entries':[
      {'id':'home','label':'Home'},
      {'id':'updates','label':'Updates'}
    ],
    'navigation':{'destinations':[
      {'id':'home','label':'Home','kind':'browse','section':'browse','entries':['home']},
      {'id':'updates','label':'Updates','kind':'browse','section':'activity','entries':['updates']}
    ]}
  };
  return await hostCall('http',{
    'method':'POST',
    'url':'https://example.invalid/check',
    '_hostAllowReadOnlyHttpWrite':true
  });
}
''',
  );
  final bridge = _OfflineBridge(store);
  return (
    SourceRegistry(
      store,
      PluginPackages(
        Directory.systemTemp,
        store.preferences,
        bundled: {'sample': package},
        validate: (_) async {},
      ),
      bridge,
      PlatformSourceBridge(store),
      useHostPersistence: false,
    ),
    bridge,
  );
}

void main() {
  final disabled = throwsA(
    isA<PluginExecutionException>().having(
      (e) => e.code,
      'code',
      'capability_disabled',
    ),
  );

  test(
    'only host lifecycle operations may send read-only HTTP writes',
    () async {
      final (registry, bridge) = await _fixture();
      await registry.capabilityPolicies.setReadOnly('one', true);
      await expectLater(registry.call('one', 'search', {}), disabled);
      await expectLater(registry.call('one', 'otherAuth', {}), disabled);
      expect(bridge.requests, isEmpty);
      await registry.call('one', 'accountInfo', {});
      expect(bridge.requests.single['method'], 'POST');
      expect(
        bridge.requests.single.containsKey('_hostAllowReadOnlyHttpWrite'),
        isFalse,
      );
    },
  );

  test(
    'domain restrictions apply before the first UI specification load',
    () async {
      final (registry, bridge) = await _fixture();
      await registry.capabilityPolicies.setDomainEnabled(
        'one',
        CapabilityDomain.search,
        false,
      );
      expect(registry.cachedRawDescription('one'), isNull);
      await expectLater(registry.call('one', 'search', {}), disabled);
      expect(bridge.requests, isEmpty);
      await registry.capabilityPolicies.setDomainEnabled(
        'one',
        CapabilityDomain.search,
        true,
      );
      await registry.call('one', 'search', {});
      expect(bridge.requests, hasLength(1));
    },
  );

  test(
    'browse entries stay protected after UI metadata invalidation',
    () async {
      final (registry, bridge) = await _fixture();
      await registry.specification('one');
      expect(registry.cachedRawDescription('one'), isNotNull);
      await registry.capabilityPolicies.setDomainEnabled(
        'one',
        CapabilityDomain.personalRemote,
        false,
      );
      expect(registry.cachedRawDescription('one'), isNull);
      await expectLater(
        registry.call('one', 'browse', {'entry': 'updates'}),
        disabled,
      );
      expect(bridge.requests, isEmpty);
      await registry.call('one', 'browse', {'entry': 'home'});
      await registry.capabilityPolicies.setEntryEnabled('one', 'home', false);
      await expectLater(
        registry.call('one', 'browse', {'entry': 'home'}),
        disabled,
      );
      expect(bridge.requests, hasLength(1));
    },
  );
}
