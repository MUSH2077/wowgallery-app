import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/core/network/system_proxy.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'source_media_context_test.dart' show ContextPlatform;

class AcceptedPlatform extends ContextPlatform {
  AcceptedPlatform(super.store, super.file);
  bool cachedAllowed = true;
  Object? failure;
  @override
  Future<File> readMedia(
    SourceInstance instance,
    MediaResource resource,
    CancelToken cancel, {
    void Function(int, int)? onProgress,
  }) async {
    final result = await super.readMedia(
      instance,
      resource,
      cancel,
      onProgress: onProgress,
    );
    if (failure != null) throw failure!;
    return result;
  }

  @override
  Future<bool> canReadCachedMedia(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref,
    String? kind,
  ) async => cachedAllowed;
}

class AcceptedRegistry extends SourceRegistry {
  AcceptedRegistry(
    super.store,
    super.packages,
    super.bridge,
    super.platform,
    this.cache,
  ) : super(useHostPersistence: false);
  final HostCacheManager cache;
  final calls = <String>[];
  Duration elapsed = Duration.zero;
  @override
  Duration Function()? get mediaResourceClock =>
      () => elapsed;
  @override
  Future<HostCacheManager> prepareCache() async => cache;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(operation);
    return super.call(id, operation, parameters, cancellation: cancellation);
  }
}

Future<(AcceptedRegistry, AcceptedPlatform, Map<String, SourcePackage>)>
fixture({bool previews = false}) async {
  SharedPreferences.setMockInitialValues({});
  final secrets = <String, String>{};
  final store = SourceStore(
    await SharedPreferences.getInstance(),
    SourceSecrets(
      read: (k) async => secrets[k],
      write: (k, v) async {
        secrets[k] = v;
      },
      delete: (k) async {
        secrets.remove(k);
      },
    ),
  );
  final resource = {
    'kind': 'document',
    'locator': 'accepted',
    'mimeType': 'image/png',
  };
  final work = {
    'id': 'work',
    'assets': [
      {
        'id': 'asset',
        'mimeType': 'image/png',
        'variants': [
          for (final q in ['original', 'large', 'medium'])
            {'quality': q, 'resource': resource},
        ],
      },
    ],
  };
  await store.save(
    SourceInstance(
      id: 'one',
      pluginId: 'fixture',
      name: 'One',
      config: {'work': work},
    ),
  );
  final dir = await Directory.systemTemp.createTemp('accepted-work-');
  addTearDown(() => dir.delete(recursive: true));
  final platform = AcceptedPlatform(
    store,
    await File('${dir.path}/image').writeAsString('synthetic'),
  );
  final bundled = {
    'fixture': SourcePackage(
      PluginManifest.fromJson({
        'id': 'fixture',
        'name': 'Fixture',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': ['documents', 'secrets'],
      }),
      '''
Future<dynamic> sourcePlugin(Map r) async {
 if(r['operation']=='describe') return {'operations':['getWork','resolveMedia','refreshAuth','browse'],
   'performance':{'reuseImagePreviews':$previews,'visibleThumbnails':${previews ? 4 : 2}}};
 if(r['operation']=='browse') return {'items':[{'id':'work','assets':[
   {'id':'asset','kind':'image','originalUrl':'https://example.com/full.png',
     'largeUrl':'https://unrelated.example/large.png',
     'thumbnailResource':{'kind':'http','locator':'https://example.com/small.png','mimeType':'image/png'}}]}]};
 if(r['operation']=='getWork') return r['config']['work'];
 if(r['operation']=='refreshAuth') {await hostCall('secretWrite',{'field':'accessToken','value':'synthetic-renewal'});return {};}
 return {'kind':'document','locator':'live','mimeType':'image/png'};
}
''',
    ),
  };
  final r = AcceptedRegistry(
    store,
    PluginPackages(
      dir,
      store.preferences,
      bundled: bundled,
      validate: (_) async {},
    ),
    SourceHostBridge(store, platformCall: platform.call),
    platform,
    HostCacheManager(dir),
  );
  addTearDown(r.closePlayback);
  return (r, platform, bundled);
}

const asset = AssetRef(WorkRef('one', 'work'), 'asset', quality: 'original');
void main() {
  for (final enabled in [false, true]) {
    test('viewer and list preview reuse requires opt-in ($enabled)', () async {
      final (r, _, _) = await fixture(previews: enabled);
      final d = await r.describe(r.store.find('one'));
      expect(d.reuseImagePreviews, enabled);
      await r.gallery.setDisplay('one', 'previewQuality', 'original');
      final items = await r.call('one', 'browse', {});
      final card = SourceWork.fromJson('one', jsonMaps(items['items']).single);
      final receipt = r.acceptedCard(card);
      expect(receipt != null, enabled);
      if (enabled) {
        expect(
          jsonMaps(receipt!.assets.single['variants']).single['quality'],
          'original',
        );
        (card.data['assets'] as List).first['originalUrl'] =
            'https://example.com/edited.png';
        expect(r.acceptedCard(card), isNull);
      }
      final work = await r.getWork(asset.work);
      r.calls.clear();
      await r.viewerImage(r.gallery.present(work), asset, CancelToken());
      expect(r.calls, enabled ? isEmpty : contains('resolveMedia'));
    });
  }
  test('expired preview rechecks a live detail once', () async {
    final (r, _, _) = await fixture(previews: true);
    await r.describe(r.store.find('one'));
    final work = await r.getWork(asset.work);
    r.elapsed = const Duration(seconds: 31);
    r.calls.clear();
    await r.viewerImage(work, asset, CancelToken());
    expect(r.calls, ['getWork']);
  });
  test('accepted getWork image avoids resolveMedia', () async {
    final (r, p, _) = await fixture();
    final w = await r.getWork(asset.work);
    r.calls.clear();
    await r.mediaForWork(w, asset);
    expect(r.calls, isEmpty);
    expect(p.reads, 1);
  });
  for (final change in [
    'rebuilt',
    'mutated',
    'id',
    'config',
    'credentials',
    'account',
    'disabled',
    'package',
    'permission',
  ]) {
    test(
      'untrusted or changed $change does not reuse accepted resource',
      () async {
        final (r, p, packages) = await fixture();
        var w = await r.getWork(asset.work);
        r.calls.clear();
        if (change == 'rebuilt') {
          w = SourceWork.fromJson(
            'one',
            jsonMap(jsonDecode(jsonEncode(w.data))),
          );
        }
        if (change == 'mutated') {
          (w.data['assets'] as List).first['variants'] = [];
        }
        if (change == 'id') w.data['id'] = 'other';
        if (change == 'config') {
          await r.store.save(
            r.store
                .find('one')
                .copyWith(
                  config: {...r.store.find('one').config, 'changed': true},
                ),
          );
        }
        if (change == 'credentials') {
          await r.store.secrets.write(
            'one',
            'accessToken',
            'external-synthetic',
          );
        }
        if (change == 'account') await r.invalidateAccount('one');
        if (change == 'disabled') {
          await r.store.save(r.store.find('one').copyWith(enabled: false));
        }
        if (change == 'package' || change == 'permission') {
          final old = packages['fixture']!;
          packages['fixture'] = SourcePackage(
            PluginManifest.fromJson({
              ...old.manifest.toJson(),
              if (change == 'permission') 'permissions': ['secrets'],
            }),
            '${old.source}\n// new content',
          );
        }
        if (change == 'disabled' || change == 'permission') {
          await expectLater(
            r.mediaForWork(w, asset),
            throwsA(isA<PluginExecutionException>()),
          );
          expect(p.reads, 0);
        } else {
          await r.mediaForWork(w, asset);
          expect(r.calls, contains('resolveMedia'));
        }
      },
    );
  }
  test('normal guarded credential renewal retains accepted resource', () async {
    final (r, _, _) = await fixture();
    final w = await r.getWork(asset.work);
    await r.call('one', 'refreshAuth', {});
    r.calls.clear();
    await r.mediaForWork(w, asset);
    expect(r.calls, isEmpty);
  });
  test('cancelled image is not published and can retry', () async {
    final (r, p, _) = await fixture();
    final w = await r.getWork(asset.work);
    final cancel = CancelToken()..cancel();
    await expectLater(
      r.mediaForWork(w, asset, cancellation: cancel),
      throwsA(anything),
    );
    r.calls.clear();
    await r.mediaForWork(w, asset);
    expect(r.calls, contains('resolveMedia'));
    expect(p.reads, 1);
  });
  test('fixed TTL does not slide on a successful image read', () async {
    final (r, _, _) = await fixture();
    final w = await r.getWork(asset.work);
    r.elapsed = const Duration(seconds: 29);
    await r.mediaForWork(
      w,
      const AssetRef(WorkRef('one', 'work'), 'asset', quality: 'medium'),
    );
    expect(r.calls.where((op) => op == 'resolveMedia'), isEmpty);
    r.elapsed = const Duration(seconds: 30);
    await r.mediaForWork(w, asset);
    expect(r.calls.where((op) => op == 'resolveMedia'), hasLength(1));
  });
  test('fresh and download-style reads retain live resolution', () async {
    final (r, _, _) = await fixture();
    final w = await r.getWork(asset.work);
    r.calls.clear();
    await r.mediaForWork(w, asset, fresh: true);
    expect(r.calls, ['resolveMedia']);
    await r.media(
      const AssetRef(WorkRef('one', 'work'), 'asset', quality: 'large'),
      fresh: true,
    );
    expect(r.calls, ['resolveMedia', 'resolveMedia']);
  });
  for (final change in ['instance', 'package']) {
    test('disable then re-enable $change never revives a receipt', () async {
      final (r, _, _) = await fixture();
      final w = await r.getWork(asset.work);
      if (change == 'instance') {
        await r.store.save(r.store.find('one').copyWith(enabled: false));
        await r.store.save(r.store.find('one').copyWith(enabled: true));
      } else {
        await r.packages.setEnabled('fixture', false);
        await r.packages.setEnabled('fixture', true);
        // Toggling an uninstalled fixture intentionally leaves it unavailable.
        r.calls.clear();
        await expectLater(
          r.mediaForWork(w, asset),
          throwsA(isA<PluginExecutionException>()),
        );
        return;
      }
      r.calls.clear();
      await r.mediaForWork(w, asset);
      expect(r.calls, ['resolveMedia']);
    });
  }
  test('navigation alone keeps the accepted authorization context', () async {
    final (r, _, _) = await fixture();
    final w = await r.getWork(asset.work);
    await r.store.save(
      r.store.find('one').copyWith(navigation: {'entry': 'other'}),
    );
    r.calls.clear();
    await r.mediaForWork(w, asset);
    expect(r.calls, isEmpty);
  });
  test(
    'snapshot size bound falls back instead of retaining large resources',
    () async {
      final (r, _, _) = await fixture();
      final config = r.store.find('one').config;
      for (final v in (config['work']['assets'][0]['variants'] as List)) {
        v['resource']['locator'] = 'x' * 25000;
      }
      await r.store.save(r.store.find('one').copyWith(config: config));
      final w = await r.getWork(asset.work);
      r.calls.clear();
      await r.mediaForWork(w, asset);
      expect(r.calls, ['resolveMedia']);
    },
  );
  test(
    'cached permission failure clears this work receipt before retry',
    () async {
      final (r, p, _) = await fixture();
      final w = await r.getWork(asset.work);
      await r.mediaForWork(w, asset);
      p.cachedAllowed = false;
      await expectLater(
        r.mediaForWork(w, asset),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'permission',
          ),
        ),
      );
      p.cachedAllowed = true;
      r.calls.clear();
      await r.mediaForWork(
        w,
        const AssetRef(WorkRef('one', 'work'), 'asset', quality: 'large'),
      );
      expect(r.calls, ['resolveMedia']);
    },
  );
  test('proxy change rejects the old accepted locator', () async {
    final (r, _, _) = await fixture();
    final w = await r.getWork(asset.work);
    addTearDown(
      () => SystemProxyManager.instance.configure(const ProxyConfiguration()),
    );
    await SystemProxyManager.instance.configure(
      const ProxyConfiguration(mode: ProxyMode.direct),
    );
    r.calls.clear();
    await r.mediaForWork(w, asset);
    expect(r.calls, ['resolveMedia']);
  });
  test('mismatched getWork identity never seals returned resources', () async {
    final (r, _, _) = await fixture();
    final current = r.store.find('one');
    final config = jsonMap(jsonDecode(jsonEncode(current.config)));
    config['work']['id'] = 'other';
    await r.store.save(current.copyWith(config: config));
    final w = await r.getWork(asset.work);
    expect(w.id, 'other');
    r.calls.clear();
    await r.mediaForWork(w, asset);
    expect(r.calls, ['resolveMedia']);
  });
  test(
    'shared media failure clears every accepted consumer before retry',
    () async {
      final (r, p, _) = await fixture();
      final first = await r.getWork(asset.work),
          second = await r.getWork(asset.work);
      p.started = Completer<void>();
      p.release = Completer<void>();
      p.failure = const PluginExecutionException(
        'synthetic read failure',
        code: 'media',
      );
      final one = expectLater(
        r.mediaForWork(first, asset),
        throwsA(isA<PluginExecutionException>()),
      );
      await p.started!.future;
      final two = expectLater(
        r.mediaForWork(second, asset),
        throwsA(isA<PluginExecutionException>()),
      );
      // Drain asynchronous in-memory package/permission checks before releasing
      // the sole transport. This yields an event turn, not a timing threshold.
      await Future<void>.delayed(Duration.zero);
      p.release!.complete();
      await Future.wait([one, two]);
      expect(p.reads, 1);
      p.failure = null;
      r.calls.clear();
      await r.mediaForWork(
        second,
        const AssetRef(WorkRef('one', 'work'), 'asset', quality: 'large'),
      );
      expect(r.calls, ['resolveMedia']);
    },
  );
  test(
    'malformed optional image metadata never breaks successful getWork',
    () async {
      final (r, _, _) = await fixture();
      final current = r.store.find('one');
      final config = jsonMap(jsonDecode(jsonEncode(current.config)));
      config['work']['assets'][0]['mimeType'] = 42;
      await r.store.save(current.copyWith(config: config));
      final w = await r.getWork(asset.work);
      expect(w.id, 'work');
      r.calls.clear();
      await r.mediaForWork(w, asset);
      expect(r.calls, ['resolveMedia']);
    },
  );
}
