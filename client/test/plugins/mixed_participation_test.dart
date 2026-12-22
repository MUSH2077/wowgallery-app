import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/mixed_participation.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import '../features/mixed_creator_browser_test.dart' show MixedFixtureRegistry;
import '../features/source_host_test.dart' show fixture;

class CatalogRegistry extends MixedFixtureRegistry {
  CatalogRegistry(super.store);
  bool expired = false;
  bool distinctHosts = false;
  @override
  bool accountNeedsLogin(String id) => expired;
  @override
  SourceDescription? cachedDescription(String id) =>
      distinctHosts || expired ? null : declaration();
  @override
  Future<SourceDescription> localSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) async => distinctHosts
      ? SourceDescription.fromJson({
          'operations': ['creatorWorks'],
          'creatorIntegration': {
            'inputs': [
              {
                'type': 'creator',
                'kind': 'url',
                'hosts': [id == 'sample.one' ? 'one.example' : 'two.example'],
                'numericPathSegment': 0,
              },
            ],
          },
        })
      : SourceDescription.fromJson({
          'operations': ['health'],
        });
}

SourceDescription declaration({bool works = true}) =>
    SourceDescription.fromJson({
      'operations': [if (works) 'creatorWorks'],
      'creatorIntegration': {
        'inputs': [
          {
            'type': 'creator',
            'kind': 'url',
            'hosts': ['artists.example'],
            'numericPathSegment': 0,
          },
        ],
      },
    });
CreatorAccount account(String id, {String instance = '', String url = ''}) =>
    CreatorAccount.fromJson({
      'id': id,
      'name': id,
      'url': url,
      'instanceId': instance,
      'creatorId': instance.isEmpty ? '' : '42',
    });

void main() {
  test(
    'current runtime capabilities survive minimal local forms and login expiry stays visible',
    () async {
      final registry = CatalogRegistry((await fixture()).store);
      final bound = account('bound', instance: 'sample.one');
      final active = await MixedParticipationCatalog.load(registry);
      expect(active.describe(bound).selectable, true);
      registry.expired = true;
      final expired = await MixedParticipationCatalog.load(registry);
      expect(expired.describe(bound).status, MixedParticipationStatus.signIn);
      expect(expired.describe(bound).visible, true);
      expect(expired.describe(bound).selectable, false);
      expect(registry.pages, 0);
      expect(registry.calls, isEmpty);
    },
  );
  test(
    'all instance recognizers of the same plugin remain available',
    () async {
      final registry = CatalogRegistry((await fixture()).store)
        ..distinctHosts = true;
      final catalog = await MixedParticipationCatalog.load(registry);
      expect(
        catalog
            .describe(account('one', url: 'https://one.example/1'))
            .supported,
        true,
      );
      expect(
        catalog
            .describe(account('two', url: 'https://two.example/2'))
            .supported,
        true,
      );
    },
  );
  test('bound directory accounts use stream capabilities without a domain', () {
    final catalog = MixedParticipationCatalog(
      instances: {
        'directory': declaration(),
        'other': declaration(works: false),
      },
      instanceNames: {'directory': 'My directory'},
    );
    final local = catalog.describe(account('local', instance: 'directory'));
    expect(local.supported, true);
    expect(local.sourceName, 'My directory');
    expect(local.selectable, true);
    expect(
      catalog.describe(account('other', instance: 'other')).visible,
      false,
    );
  });
  test('only recognized author links with work streams are supported', () {
    final catalog = MixedParticipationCatalog(
      plugins: {'sample': declaration()},
    );
    final supported = catalog.describe(
      account('artist', url: 'https://artists.example/42'),
    );
    expect(supported.status, MixedParticipationStatus.unbound);
    expect(supported.selectable, false);
    expect(
      catalog
          .describe(account('external', url: 'https://outside.example/42'))
          .visible,
      false,
    );
  });
  test('disabled, expired and unknown accounts retain distinct states', () {
    final catalog = MixedParticipationCatalog(
      instances: {
        'disabled': declaration(),
        'login': declaration(),
        'unknown': null,
      },
      disabledInstances: {'disabled'},
      signInInstances: {'login'},
    );
    expect(
      catalog.describe(account('a', instance: 'disabled')).status,
      MixedParticipationStatus.disabled,
    );
    expect(
      catalog.describe(account('b', instance: 'login')).status,
      MixedParticipationStatus.signIn,
    );
    final unknown = catalog.describe(account('c', instance: 'unknown'));
    expect(unknown.status, MixedParticipationStatus.unknown);
    expect(unknown.visible, true);
    expect(unknown.selectable, false);
  });
}
