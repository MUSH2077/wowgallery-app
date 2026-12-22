import 'dart:io';
import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

class CountingPlaybackRegistry extends SourceRegistry {
  CountingPlaybackRegistry(
    super.store,
    super.packages,
    super.bridge,
    super.platform, {
    super.mediaResourceClock,
  }) : super(useHostPersistence: false);
  int resolves = 0, packageReads = 0;
  final descriptionPackageReads = <int>[];

  @override
  Future<SourcePackage> package(String id) {
    packageReads++;
    return super.package(id);
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) {
    if (operation == 'resolveMedia') resolves++;
    if (operation == 'describe') descriptionPackageReads.add(packageReads);
    return super.call(id, operation, parameters, cancellation: cancellation);
  }
}

Future<CountingPlaybackRegistry> fixture({
  Duration Function()? clock,
  Dio? http,
}) async {
  SharedPreferences.setMockInitialValues({});
  final store = SourceStore(
    await SharedPreferences.getInstance(),
    SourceSecrets(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
    ),
  );
  await store.save(
    const SourceInstance(id: 'sample.one', pluginId: 'sample', name: 'Sample'),
  );
  final source = SourcePackage(
    PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'permissions': ['http'],
      'domains': ['example.test'],
    }),
    '''
  dynamic sourcePlugin(Map r) {
    if(r['operation']=='describe') return {
      'operations':['getWork','browse','search','creatorWorks','resolveMedia'],
      'playback':{'containers':['video/mp4']},
      'performance':{'coalesceReadOperations':['getWork','browse']}
    };
    if(r['operation']=='resolveMedia') return {
      'kind':'http','locator':'https://example.test/live','mimeType':'video/mp4'
    };
    final p=r['parameters'];
    final work={'id':'post','assets':[{'id':'video','mediaKind':'video','mimeType':'video/mp4',
      'variants':[for(final id in ['high','low']) {'id':id,'mimeType':'video/mp4',
        'purposes':p['downloadOnly']==true ? ['download'] : ['playback'], 'resource':{'kind':'http',
          'locator':p['forbidden']==true ? 'https://forbidden.test/file' : 'https://example.test/'+id,
          'mimeType':p['malformed']==true ? 'image/jpeg' : 'video/mp4'}}]}]};
    if(p['empty']==true) work['assets']=[];
    if(p['duplicate']==true) work['assets'].add(work['assets'].first);
    return r['operation']=='getWork' ? work : {'items':[work,
      if(p['two']==true) {...work,'id':'second'}]};
  }
  ''',
  );
  final platform = PlatformSourceBridge(store);
  final registry = CountingPlaybackRegistry(
    store,
    PluginPackages(
      Directory.systemTemp,
      store.preferences,
      validate: (_) async {},
      bundled: {'sample': source},
    ),
    SourceHostBridge(store, http: http, platformCall: platform.call),
    platform,
    mediaResourceClock: clock,
  );
  addTearDown(() async {
    await registry.closePlayback();
    await registry.disposeCache();
  });
  return registry;
}

const ref = AssetRef(WorkRef('sample.one', 'post'), 'video', variantId: 'high');

class ExpiredResourceAdapter implements HttpClientAdapter {
  final entered = Completer<void>();
  Completer<void>? gate;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (!entered.isCompleted) entered.complete();
    await gate?.future;
    return ResponseBody.fromBytes(
      [1, 2],
      options.uri.path == '/live' ? 200 : 410,
      headers: {
        'content-type': ['video/mp4'],
        'content-length': ['2'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'accepted MP4 reuses the package but still reads live authorization',
    () async {
      final registry = await fixture();
      await registry.getWork(ref.work);
      registry.packageReads = 0;
      registry.descriptionPackageReads.clear();

      final session = await registry.openPlayback(ref);
      await session.close();

      expect(registry.descriptionPackageReads, [1]);
      expect(registry.resolves, 0);
    },
  );

  test(
    'switching between videos reuses each exact accepted work resource',
    () async {
      final registry = await fixture();
      await registry.call('sample.one', 'browse', {'two': true});
      for (final work in ['post', 'second', 'post']) {
        final session = await registry.openPlayback(
          AssetRef(WorkRef('sample.one', work), 'video', variantId: 'high'),
        );
        await session.close();
      }
      expect(registry.resolves, 0);
    },
  );
  for (final newerReceipt in [false, true]) {
    test(
      'failed reused URL is evicted without discarding a newer receipt (newer=$newerReceipt)',
      () async {
        final adapter = ExpiredResourceAdapter()..gate = Completer();
        final http = Dio()..httpClientAdapter = adapter;
        final registry = await fixture(http: http);
        await registry.call('sample.one', 'getWork', {'id': 'post'});
        final failed = await registry.openPlayback(ref);
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final request = await client.getUrl(failed.uri);
        final response = request.close();
        await adapter.entered.future;
        if (newerReceipt) {
          await registry.call('sample.one', 'getWork', {'id': 'post'});
        }
        adapter.gate!.complete();
        final result = await response;
        expect(result.statusCode, 502);
        await result.drain<void>();
        expect(failed.errorCode, 'not_found');
        expect(
          registry.resolves,
          0,
          reason: 'failures must not trigger automatic retries',
        );
        final retried = await registry.openPlayback(ref);
        expect(registry.resolves, newerReceipt ? 0 : 1);
        if (!newerReceipt) {
          final live = await (await client.getUrl(retried.uri)).close();
          expect(live.statusCode, 200);
          await live.drain<void>();
        }
      },
    );
  }
  test(
    'resource snapshots are detached from returned and later edited maps',
    () async {
      final registry = await fixture();
      final result = await registry.call('sample.one', 'getWork', {
        'id': 'post',
      });
      ((result['assets'] as List).first['variants'] as List)
              .first['resource']['locator'] =
          'https://forbidden.test/file';
      await registry.openPlayback(ref);
      expect(registry.resolves, 0);
    },
  );
  test('cached sessions are closed on account invalidation', () async {
    final registry = await fixture();
    await registry.call('sample.one', 'getWork', {'id': 'post'});
    final session = await registry.openPlayback(ref);
    expect(registry.resolves, 0);
    await registry.invalidateAccount('sample.one');
    expect(session.isClosed, isTrue);
    await registry.openPlayback(ref);
    expect(registry.resolves, 1);
  });
  test(
    'cancellation prevents opening even when the resource was accepted',
    () async {
      final registry = await fixture();
      await registry.call('sample.one', 'getWork', {'id': 'post'});
      final cancellation = PluginCancellation()..cancel();
      await expectLater(
        registry.openPlayback(ref, cancellation: cancellation),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(registry.resolves, 0);
    },
  );
  for (final operation in ['getWork', 'browse', 'search', 'creatorWorks']) {
    test(
      'fresh guarded $operation avoids redundant playback resolution',
      () async {
        final registry = await fixture();
        await registry.call('sample.one', operation, {'id': 'post'});
        final high = await registry.openPlayback(ref);
        final low = await registry.openPlayback(ref, variantId: 'low');
        expect(
          registry.resolves,
          0,
          reason: 'both exact variants arrived in the guarded read',
        );
        expect(high.isClosed, isFalse);
        expect(low.isClosed, isFalse);
      },
    );
  }
  test(
    'receipt expiry is fixed and is not extended by repeated reads',
    () async {
      var now = Duration.zero;
      final registry = await fixture(clock: () => now);
      await registry.call('sample.one', 'getWork', {'id': 'post'});
      now = const Duration(seconds: 29);
      await registry.openPlayback(ref);
      expect(registry.resolves, 0);
      now = const Duration(seconds: 30);
      await registry.openPlayback(ref);
      expect(registry.resolves, 1);
    },
  );
  for (final mode in ['empty', 'duplicate', 'malformed', 'downloadOnly']) {
    test('$mode metadata falls back and replaces the old receipt', () async {
      final registry = await fixture();
      await registry.call('sample.one', 'getWork', {'id': 'post'});
      await registry.call('sample.one', 'getWork', {'id': 'post', mode: true});
      await registry.openPlayback(ref);
      expect(registry.resolves, 1);
    });
  }
  test('a reused resource still needs the current domain grant', () async {
    final registry = await fixture();
    await registry.call('sample.one', 'getWork', {
      'id': 'post',
      'forbidden': true,
    });
    await expectLater(
      registry.openPlayback(ref),
      throwsA(isA<PluginExecutionException>()),
    );
    expect(registry.resolves, 0);
  });
  for (final change in [
    'account',
    'credential',
    'configABA',
    'pluginDisabled',
  ]) {
    test('$change invalidates accepted playback metadata', () async {
      final registry = await fixture();
      await registry.call('sample.one', 'getWork', {'id': 'post'});
      final original = registry.store.find('sample.one');
      if (change == 'account') await registry.invalidateAccount('sample.one');
      if (change == 'credential') {
        await registry.store.secrets.write(
          'sample.one',
          'accessToken',
          'changed',
        );
      }
      if (change == 'configABA') {
        await registry.store.save(original.copyWith(config: {'changed': true}));
        await registry.store.save(original);
      }
      if (change == 'pluginDisabled') {
        await registry.packages.setEnabled('sample', false);
        await expectLater(
          registry.openPlayback(ref),
          throwsA(isA<PluginExecutionException>()),
        );
        expect(registry.resolves, 0);
        return;
      }
      await registry.openPlayback(ref);
      expect(registry.resolves, 1);
    });
  }
  test(
    'other instances, unknown or default variants never use the receipt',
    () async {
      final registry = await fixture();
      await registry.store.save(
        const SourceInstance(
          id: 'sample.two',
          pluginId: 'sample',
          name: 'Other',
        ),
      );
      await registry.call('sample.one', 'getWork', {'id': 'post'});
      for (final requested in [
        const AssetRef(
          WorkRef('sample.two', 'post'),
          'video',
          variantId: 'high',
        ),
        const AssetRef(
          WorkRef('sample.one', 'post'),
          'video',
          variantId: 'missing',
        ),
        const AssetRef(WorkRef('sample.one', 'post'), 'video'),
      ]) {
        await registry.openPlayback(requested);
      }
      expect(registry.resolves, 3);
    },
  );
}
