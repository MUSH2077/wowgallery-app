import 'dart:async';
import 'dart:convert';
import 'dart:io';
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

import 'package:wowgallery/plugins/video_playback.dart';

import 'dash_media_description_test.dart' as fixture;
import 'video_playback_test.dart' show Engine;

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

class _BlockedAudioEngine extends Engine {
  _BlockedAudioEngine(this.uri, this.client) : super([]);
  final Uri uri;
  final HttpClient client;
  final released = Completer<void>();

  @override
  Future<void> initialize() async {
    final request = await client.getUrl(uri.resolve('audio'));
    request.headers.set('range', 'bytes=0-1');
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode == 206) return super.initialize();
    // A decoder waiting on a rejected audio track cannot produce a frame.
    await released.future;
  }

  @override
  Future<void> release() async {
    released.complete();
    await super.release();
  }
}

class _AudioRedirects implements HttpClientAdapter {
  _AudioRedirects({this.denyAll = false});
  final bool denyAll;
  final requests = <Uri>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.uri);
    if (denyAll || requests.length <= 2) {
      return ResponseBody.fromBytes(
        [],
        302,
        headers: {
          'location': ['https://outside.example/denied'],
        },
      );
    }
    return ResponseBody.fromBytes(
      [1, 2],
      206,
      headers: {
        'content-type': ['audio/mp4'],
        'content-range': ['bytes 0-1/12'],
        'content-length': ['2'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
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
  for (final scenario in ['refresh', 'revoked', 'blocked', 'automatic']) {
    final revoke = scenario == 'revoked';
    test(
      'denied audio redirects refresh the exact selection once: $scenario',
      () async {
        final automatic = scenario == 'automatic';
        final raw = fixture.description();
        (raw['video'] as Map<String, dynamic>).addAll({
          'width': 768,
          'height': 480,
        });
        (raw['audio'] as Map)['backupResources'] = [
          {
            ...fixture.track('audio')['resource'] as Map,
            'locator': 'https://media.example/backup',
          },
        ];
        final package = SourcePackage(
          PluginManifest.fromJson({
            'id': 'dash',
            'name': 'Dash',
            'version': '1.0.0',
            'sdkMajor': 1,
            'publisher': 'test',
            'permissions': ['http'],
            'domains': ['media.example'],
            'requiredHostCapabilities': ['media.dash', 'media.formatCatalog'],
          }),
          '''
dynamic sourcePlugin(Map request) {
  if (request['operation']=='describe') return {
    'operations':['resolveMedia','mediaFormats'],
    'playback':{'formatsOperation':'mediaFormats','containers':['application/dash+xml','video/mp4'],
        'automaticMp4Fallback':true,'dashRedirectRecovery':true}
  };
  if (request['operation']=='mediaFormats') return {
    'workId':'video:BVfixture','assetId':'cid:100','durationMs':120000,'hasAudio':true,
    'saving':{'downloadAllowed':false,'previewExcluded':true},
    'videoFormats':[{'id':'80-avc','kind':'video','width':768,'height':480}],
    'audioFormats':[{'id':'30280-aac','kind':'audio'}]
  };
  final p=request['parameters'];
  if(p['dashRedirectsExhausted']!=null) return {};
  if(p['automaticMp4MaxHeight']!=null && (!$automatic || p['automaticMp4MaxHeight']!=480)) return {};
  final result=${jsonEncode(raw)};
  result['variantId']=p['variantId'];
  return result;
}
''',
        );
        final source = await registry(raw, sourcePackage: package);
        addTearDown(source.disposeCache);
        final adapter = _AudioRedirects(denyAll: scenario == 'blocked');
        source.bridge.http.httpClientAdapter = adapter;
        final selection = SourceMediaSelection.choose(
          await source.mediaCatalog(ref),
          videoId: '80-avc',
          audioId: '30280-aac',
        );
        if (scenario == 'blocked') {
          final client = HttpClient();
          addTearDown(() => client.close(force: true));
          final player = VideoPlaybackController(
            pool: VideoPlaybackPool(),
            reference: ref,
            open: (_, cancel) =>
                source.openSelectedPlayback(selection, cancellation: cancel),
            engine: (uri) => _BlockedAudioEngine(uri, client),
          );
          addTearDown(player.dispose);
          await player.start().timeout(const Duration(seconds: 3));
          expect(player.didFallbackToMpv, isFalse);
          expect(
            player.errorObject,
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'permission',
            ),
          );
          expect(adapter.requests, hasLength(4));
          expect(adapter.requests.map((uri) => uri.host).toSet(), {
            'media.example',
          });
          return;
        }
        final session = await source.openSelectedPlayback(
          selection,
          automatic: automatic,
        );
        addTearDown(session.close);
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        Future<int> read(Uri manifest) async {
          final request = await client.getUrl(manifest.resolve('audio'));
          request.headers.set('range', 'bytes=0-1');
          final response = await request.close();
          await response.drain<void>();
          return response.statusCode;
        }

        expect(await read(session.uri), 502);
        expect(adapter.requests.map((u) => u.host), [
          'media.example',
          'media.example',
        ]);
        final blocked = session.blockedDashStartup;
        expect(blocked, isNotNull);
        final recover = await blocked!.timeout(const Duration(seconds: 2));
        await session.close();
        if (revoke) {
          await source.invalidateAccount('dash.one');
          await expectLater(
            Future.sync(recover),
            throwsA(isA<PluginExecutionException>()),
          );
          expect(adapter.requests, hasLength(2));
        } else {
          final fresh = await recover();
          addTearDown(fresh.close);
          expect(fresh.automaticMp4Height, isNull);
          expect(await read(fresh.uri), 206);
          expect(adapter.requests.last.host, 'media.example');
        }
      },
    );
  }

  test(
    'DASH session tolerates minor bandwidth and frameRate jitter between catalog and resolve',
    () async {
      final raw = fixture.description();
      (raw['video'] as Map<String, dynamic>)['bandwidth'] = 950000;
      (raw['video'] as Map<String, dynamic>)['frameRate'] = '24';
      (raw['audio'] as Map<String, dynamic>)['bandwidth'] = 128000;
      final package = SourcePackage(
        PluginManifest.fromJson({
          'id': 'dash',
          'name': 'Dash',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': ['http'],
          'domains': ['media.example'],
          'requiredHostCapabilities': ['media.dash', 'media.formatCatalog'],
        }),
        '''
dynamic sourcePlugin(Map request) {
  if (request['operation']=='describe') return {
    'operations':['resolveMedia','mediaFormats'],
    'playback':{'formatsOperation':'mediaFormats','containers':['application/dash+xml']}
  };
  if (request['operation']=='mediaFormats') return {
    'workId':'video:BVfixture','assetId':'cid:100','durationMs':120000,'hasAudio':true,
    'videoFormats':[{'id':'80-avc','kind':'video','codecs':'avc1.640028','mimeType':'video/mp4','width':1920,'height':1080,'bitRate':800000,'frameRate':'23.976'}],
    'audioFormats':[{'id':'30280-aac','kind':'audio','codecs':'mp4a.40.2','mimeType':'audio/mp4','bitRate':192000}]
  };
  final result=${jsonEncode(raw)};
  result['variantId']=request['parameters']['variantId'];
  return result;
}
''',
      );
      final source = await registry(raw, sourcePackage: package);
      addTearDown(source.disposeCache);
      final selection = SourceMediaSelection.choose(
        await source.mediaCatalog(ref),
        videoId: '80-avc',
        audioId: '30280-aac',
      );
      final session = await source.openSelectedPlayback(selection);
      addTearDown(session.close);
      expect(session.dashVideoUri?.path, endsWith('/video'));
      expect(session.dashAudioUri?.path, endsWith('/audio'));
    },
  );

  test(
    'silent prepared DASH opens cleanly without null crash and exposes null dashAudioUri',
    () async {
      final raw = fixture.description();
      final expiry = DateTime.now().millisecondsSinceEpoch + 600000;
      final package = SourcePackage(
        PluginManifest.fromJson({
          'id': 'dash',
          'name': 'Dash',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': ['http'],
          'domains': ['media.example'],
          'requiredHostCapabilities': [
            'media.dash',
            'media.formatCatalog',
            'media.preparedDashPlayback',
          ],
        }),
        '''
dynamic sourcePlugin(Map request) {
  if (request['operation']=='describe') return {
    'operations':['resolveMedia','mediaFormats'],
    'playback':{'formatsOperation':'mediaFormats','containers':['application/dash+xml']}
  };
  if (request['operation']=='mediaFormats') return {
    'workId':'video:BVfixture','assetId':'cid:100','durationMs':120000,'hasAudio':false,
    'videoFormats':[{'id':'80-avc','kind':'video','codecs':'avc1.640028','mimeType':'video/mp4','width':1920,'height':1080,'bitRate':1500000}],
    'audioFormats':[],
    'preparedPlayback':{
      'validUntilMs':$expiry,
      'hasAudio':false,
      'video':${jsonEncode(raw['video'])}
    }
  };
  return {};
}
''',
      );
      final source = await registry(raw, sourcePackage: package);
      addTearDown(source.disposeCache);
      final selection = SourceMediaSelection.choose(
        await source.mediaCatalog(ref),
        videoId: '80-avc',
        audioId: null,
      );
      final session = await source.openSelectedPlayback(selection);
      addTearDown(session.close);
      expect(session.dashVideoUri?.path, endsWith('/video'));
      expect(session.dashAudioUri, isNull);
    },
  );

  test(
    'automatic MP4 fallback tolerates slight duration drift without previewExcluded gate',
    () async {
      final package = SourcePackage(
        PluginManifest.fromJson({
          'id': 'dash',
          'name': 'Dash',
          'version': '1.0.0',
          'sdkMajor': 1,
          'publisher': 'test',
          'permissions': ['http'],
          'domains': ['media.example'],
          'requiredHostCapabilities': ['media.dash', 'media.formatCatalog'],
        }),
        '''
dynamic sourcePlugin(Map request) {
  if (request['operation']=='describe') return {
    'operations':['resolveMedia','mediaFormats'],
    'playback':{'formatsOperation':'mediaFormats','containers':['application/dash+xml','video/mp4'],
      'automaticMp4Fallback':true}
  };
  if (request['operation']=='mediaFormats') return {
    'workId':'video:BVfixture','assetId':'cid:100','durationMs':120000,'hasAudio':true,
    'videoFormats':[{'id':'80-avc','kind':'video','width':1280,'height':720}],
    'audioFormats':[{'id':'30280-aac','kind':'audio'}]
  };
  return {
    'kind':'http','mimeType':'video/mp4','locator':'https://media.example/full.mp4',
    'headers':{},'workId':'video:BVfixture','assetId':'cid:100',
    'durationMs':121500,'fallbackFor':request['parameters']['variantId'],'fallbackHeight':720
  };
}
''',
      );
      final source = await registry(
        fixture.description(),
        sourcePackage: package,
      );
      addTearDown(source.disposeCache);
      final selection = SourceMediaSelection.choose(
        await source.mediaCatalog(ref),
        videoId: '80-avc',
        audioId: '30280-aac',
      );
      final session = await source.openSelectedPlayback(
        selection,
        automatic: true,
      );
      addTearDown(session.close);
      expect(session.automaticMp4Height, 720);
    },
  );
}
