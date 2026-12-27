import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

import 'image_search_role_test.dart' show manifest;
import 'media_work_session_test.dart' as media;
import 'source_upload_lease_test.dart' show UploadPeer;
import 'image_search_codec_test.dart' as codec;

const serviceScript = """
Future<dynamic> sourcePlugin(Map r) async {
 final config = r['config'];
 final operation = r['operation'];
 if (operation == 'describe') return {
  'operations': ['imageSearch'],
  'imageSearch': {
   'acceptedMimeTypes': ['image/png'], 'maxBytes': 1024,
   'maxWidth': 64, 'maxHeight': 64,
   'uploadTargets': [{'origin': 'https://search.example', 'path': '/search'}]
  },
  if (config['renew'] == true) 'auth': {
   'refreshOperation': 'refreshAuth', 'identityOperation': 'identityAuth',
   'identityCredential': 'userId'
  }
 };
 if (operation == 'refreshAuth') {
  await hostCall('secretWrite', {'field':'accessToken','value':'synthetic-renewed'});
  await hostCall('secretWrite', {'field':'expiresAt','value':'2060-01-01T00:00:00Z'});
  return {'ok':true};
 }
 if (operation == 'identityAuth') {
  final credentials = await hostCall('credentials', {});
  return {'id':credentials['userId']};
 }
 if (operation == 'beginAuth') {
  return await hostCall('imageUpload', {
   ...r['parameters'], 'url':'https://search.example/search'
  });
 }
 if (operation != 'imageSearch') throw 'Unexpected operation';
 final parameters = r['parameters'];
 if (parameters.length != 2 ||
     parameters['inputHandle'] == null || parameters['attemptId'] == null) {
  throw 'Unexpected service input';
 }
 if (config['gate'] == true) await hostCall('fixtureGate', {'parameters':parameters});
 final credentials = await hostCall('credentials', {});
 final args = {
  'inputHandle':config['forgedHandle'] ?? parameters['inputHandle'],
  'attemptId':parameters['attemptId'],
  'url':config['target'] ?? 'https://search.example/search',
  'headers':{'X-Api-Key':credentials['apiKey'] ?? ''}
 };
 final response = await hostCall('imageUpload', args);
 if (config['repeat'] == true) await hostCall('imageUpload', args);
 if (response['status'] == 401) return {'_error':'Synthetic rejected upload','code':'auth'};
 return response['data'];
}
""";

class ServicePeer extends UploadPeer {
  int mediaReads = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    if (options.uri.host == 'images.example') {
      mediaReads++;
      return Future.value(
        ResponseBody.fromBytes(
          media.png,
          200,
          headers: {
            'content-type': ['image/png'],
          },
        ),
      );
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}

class ServiceBridge extends SourceHostBridge {
  ServiceBridge(super.store, Dio http, PlatformSourceCall platformCall)
    : super(http: http, platformCall: platformCall);
  final entered = Completer<void>(), release = Completer<Object?>();
  final bothEntered = Completer<void>();
  int gates = 0;
  Map<String, dynamic>? observedParameters;
  @override
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String operation,
    Map<String, dynamic> args,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) async {
    if (operation != 'fixtureGate') {
      return super.call(
        manifest,
        instance,
        operation,
        args,
        cancel,
        allowReadOnlyHttpWrite: allowReadOnlyHttpWrite,
      );
    }
    observedParameters = jsonMap(args['parameters']);
    if (++gates == 2) bothEntered.complete();
    if (!entered.isCompleted) entered.complete();
    return Future.any([
      release.future,
      cancel.whenCancel.then<Object?>(
        (_) => throw const PluginExecutionException(
          'Synthetic cancelled gate',
          code: 'cancelled',
        ),
      ),
    ]);
  }
}

class PreflightPeer extends ServicePeer {
  final modelReads = <RequestOptions>[];
  bool oversized = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancel,
  ) {
    if (options.uri.path == '/models') {
      modelReads.add(options);
      expect(stream, isNull);
      return Future.value(
        ResponseBody.fromString(
          jsonEncode({'models': oversized ? 'x' * 32769 : 'ok'}),
          200,
          headers: {
            'content-type': ['application/json'],
          },
        ),
      );
    }
    return super.fetch(options, stream, cancel);
  }
}

class UploadRegistry extends SourceRegistry {
  UploadRegistry(super.store, super.packages, super.bridge, super.platform)
    : super(useHostPersistence: false);
  Duration time = Duration.zero;
  @override
  Duration Function()? get imageUploadClock =>
      () => time;
}

Matcher registryError(String code) => throwsA(
  isA<PluginExecutionException>().having((e) => e.code, 'code', code),
);

void pendingImageSearchEngine(SourceRegistry registry) {
  final package = registry.packages.bundled['engine']!;
  registry.packages.bundled['engine'] = SourcePackage(
    PluginManifest.fromJson({
      ...package.manifest.toJson(),
      'requiredHostCapabilities': [
        ...package.manifest.requiredHostCapabilities,
        'imageSearch.providerMetadata',
      ],
      'imageSearchProvider': {
        'category': 'artwork',
        'delivery': 'structured',
        'status': 'pending',
        'website': 'https://search.example/',
      },
    }),
    package.source,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory fixtureRoot;
  late UploadRegistry registry;
  late ServiceBridge bridge;
  late ServicePeer peer;
  late SourceWork work;
  late media.WorkPlatform platform;
  late Completer<void> writeEntered, allowWrite;
  String? gatedSecret;
  setUpAll(() async {
    fixtureRoot = media.root = await Directory.systemTemp.createTemp(
      'image-search-registry-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => fixtureRoot.path,
        );
  });
  tearDownAll(() async {
    final absolute = fixtureRoot.absolute.path;
    if (!absolute.startsWith(Directory.systemTemp.absolute.path) ||
        !fixtureRoot.uri.pathSegments
            .where((v) => v.isNotEmpty)
            .last
            .startsWith('image-search-registry-')) {
      throw StateError('Unexpected fixture cleanup target');
    }
    await fixtureRoot.delete(recursive: true);
  });
  setUp(() async {
    final base = await media.fixture(kind: 'http');
    gatedSecret = null;
    writeEntered = Completer<void>();
    allowWrite = Completer<void>();
    final secrets = <String, String>{};
    final store = SourceStore(
      base.registry.store.preferences,
      SourceSecrets(
        read: (key) async => secrets[key],
        write: (key, value) async {
          if (key == gatedSecret) {
            writeEntered.complete();
            await allowWrite.future;
          }
          secrets[key] = value;
        },
        delete: (key) async {
          secrets.remove(key);
        },
      ),
    );
    platform = media.WorkPlatform(store, base.platform.file);
    peer = ServicePeer()
      ..respond = (_) async => ResponseBody.fromString(
        '{"candidates":[{"id":"hit","sourceUrl":"https://public.example/work/42","page":1}]}',
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
    final http = Dio()..httpClientAdapter = peer;
    bridge = ServiceBridge(store, http, platform.call);
    registry = UploadRegistry(store, base.registry.packages, bridge, platform);
    registry.packages.bundled['engine'] = SourcePackage(
      PluginManifest.fromJson({
        ...manifest(service: true),
        'id': 'engine',
        'permissions': ['upload', 'auth', 'secrets'],
      }),
      serviceScript,
    );
    for (final id in ['engine.one', 'engine.two']) {
      await registry.store.save(
        SourceInstance(
          id: id,
          pluginId: 'engine',
          name: id,
          role: SourcePluginRole.imageSearch,
        ),
      );
      await registry.store.secrets.write(id, 'apiKey', '$id-key');
      await registry.store.secrets.write(id, 'userId', 'same-account');
      await registry.store.secrets.write(
        id,
        'expiresAt',
        '2000-01-01T00:00:00Z',
      );
    }
    work = await registry.getWork(const WorkRef('one', 'work'));
    addTearDown(() async {
      if (!allowWrite.isCompleted) allowWrite.complete();
      if (!bridge.release.isCompleted) bridge.release.complete({});
      await registry.disposeCache();
      http.close(force: true);
    });
  });

  MediaWorkSession input({
    MediaWorkPurpose purpose = MediaWorkPurpose.imageSearch,
  }) {
    final value = MediaWorkSession(
      registry,
      work,
      asset: AssetRef(work.ref, 'page-1'),
      page: 1,
      purpose: purpose,
      maxBytes: 1024,
      totalBytes: 4096,
    );
    addTearDown(value.close);
    return value;
  }

  Future<SourceImageSearchPage> search(
    MediaWorkSession value, {
    String service = 'engine.one',
    PluginCancellation? cancellation,
  }) => registry.searchPreparedImage(
    service,
    value,
    encoding: (mimeType: 'image/png', width: 1, height: 1),
    cancellation: cancellation,
  );
  Future<void> config(
    Map<String, dynamic> values, [
    String id = 'engine.one',
  ]) => registry.store.save(registry.store.find(id).copyWith(config: values));

  test(
    'candidate validation requires explicit send and keeps provider pending',
    () async {
      pendingImageSearchEngine(registry);
      final value = input();
      await value.use((file, _, _) async {
        await file.writeAsBytes(img.encodePng(img.Image(width: 1, height: 1)));
        final prepared = await registry.prepareImageSearchImage(
          value,
          codec.limits(),
        );
        await ImageSearchController.run(registry, value, prepared, (
          review,
        ) async {
          await expectLater(
            review.select(['engine.one']),
            registryError('unsupported'),
          );
        });
        expect(peer.requests, isEmpty);
        await ImageSearchController.run(registry, value, prepared, (
          review,
        ) async {
          final selection = await review.select(['engine.one']);
          expect(peer.requests, isEmpty);
          expect(
            () => registry.validatePreparedImage(
              'engine.one',
              value,
              review: review,
              encoding: (mimeType: 'image/png', width: 1, height: 1),
            ),
            registryError('upload_grant'),
          );
          await expectLater(search(value), registryError('unsupported'));
          await review.submit(selection);
          expect(review.groups.single.status, ImageSearchGroupStatus.success);
          expect(
            review.groups.single.candidates.single.sourceUrl,
            Uri.parse('https://public.example/work/42'),
          );
          expect(review.canNextPage('engine.one'), isFalse);
          await expectLater(
            registry.resubmitImageSearchPage(
              'engine.one',
              value,
              review.groups.single.result!,
              encoding: await prepared.encoding,
            ),
            registryError('page_grant'),
          );
          await review.submit(selection);
        }, purpose: ImageSearchReviewPurpose.candidateValidation);
      });
      expect(peer.requests, hasLength(1));
      expect(
        registry
            .packages
            .bundled['engine']!
            .manifest
            .imageSearchProvider!
            .status,
        'pending',
      );
    },
  );

  for (final change in [
    'cancel',
    'service-config',
    'source-account',
    'close',
  ]) {
    test('candidate validation rejects $change before uploading', () async {
      pendingImageSearchEngine(registry);
      await config({'gate': true});
      final value = input();
      Future<void> run() => value.use((file, _, _) async {
        await file.writeAsBytes(img.encodePng(img.Image(width: 1, height: 1)));
        final prepared = await registry.prepareImageSearchImage(
          value,
          codec.limits(),
        );
        await ImageSearchController.run(registry, value, prepared, (
          review,
        ) async {
          final selection = await review.select(['engine.one']);
          final sending = review.submit(selection);
          await bridge.entered.future;
          switch (change) {
            case 'cancel':
              await review.cancel('engine.one');
            case 'close':
              await review.close();
            case 'service-config':
              await config({'changed': true});
            case 'source-account':
              await registry.invalidateAccount(
                'one',
                revokeFavoriteCovers: false,
              );
          }
          await sending;
          if (change != 'close') {
            expect(review.groups.single.candidates, isEmpty);
            expect(
              review.groups.single.status,
              change == 'cancel'
                  ? ImageSearchGroupStatus.cancelled
                  : ImageSearchGroupStatus.invalidated,
            );
          }
        }, purpose: ImageSearchReviewPurpose.candidateValidation);
      });
      if (change == 'source-account') {
        await expectLater(run(), registryError('auth_changed'));
      } else {
        await run();
      }
      expect(peer.requests, isEmpty);
    });
  }

  for (final scenario in [
    'allowed',
    'repeat',
    'outside',
    'oversized',
    'query',
  ]) {
    test(
      'a model preflight is scoped to one bodyless declared request: $scenario',
      () async {
        final package = registry.packages.bundled['engine']!;
        registry.packages.bundled['engine'] = SourcePackage(
          PluginManifest.fromJson({
            ...package.manifest.toJson(),
            'permissions': ['upload', 'http', 'auth', 'secrets'],
            'requiredHostCapabilities': [
              'imageSearch.service',
              'imageUpload.scoped',
              'imageSearch.preflight',
            ],
          }),
          serviceScript
              .replaceFirst(
                "'uploadTargets':",
                "'preflightTargets':[{'origin':'https://search.example','path':'/models'}], 'uploadTargets':",
              )
              .replaceFirst('final args = {', '''
 await hostCall('http',{'url':config['preflightTarget'],'redirectPolicy':'reject'});
 if(config['repeatPreflight']==true) await hostCall('http',{'url':config['preflightTarget'],'redirectPolicy':'reject'});
 final args = {'''),
        );
        final models = PreflightPeer()
          ..respond = peer.respond
          ..oversized = scenario == 'oversized';
        peer = models;
        bridge.http.httpClientAdapter = models;
        bridge.http.options.headers['Authorization'] =
            'Bearer unrelated-default';
        await config({
          'preflightTarget':
              'https://search.example/${scenario == 'outside' ? 'other' : 'models'}${scenario == 'query' ? '?arbitrary=1' : ''}',
          'repeatPreflight': scenario == 'repeat',
        });
        final value = input();
        if (scenario == 'allowed') {
          final result = await value.use((_, _, _) => search(value));
          expect(result.candidates, hasLength(1));
          expect(models.requests, hasLength(1));
        } else {
          await expectLater(
            value.use((_, _, _) => search(value)),
            registryError(scenario == 'oversized' ? 'content' : 'upload_grant'),
          );
          expect(models.requests, isEmpty);
        }
        expect(
          models.modelReads,
          hasLength(scenario == 'outside' || scenario == 'query' ? 0 : 1),
        );
        if (models.modelReads.isNotEmpty) {
          expect(models.modelReads.single.method, 'GET');
          expect(
            models.modelReads.single.headers.keys.map((k) => k.toLowerCase()),
            isNot(contains('authorization')),
          );
        }
      },
    );
  }

  test(
    'real Registry interpreter uploads only the active working copy and returns bounded hits',
    () async {
      final value = input();
      await value.prepare();
      expect(peer.requests, isEmpty);
      bridge.http.options.headers['Cookie'] = 'synthetic-source-cookie';
      final page = await value.use((file, metadata, cancel) => search(value));
      expect(page.candidates.single.page, 1);
      expect(peer.requests, hasLength(1));
      expect(peer.requests.single.headers.containsKey('Cookie'), isFalse);
      expect(peer.requests.single.headers['X-Api-Key'], 'engine.one-key');
      final body = utf8.decode(peer.bodies.single, allowMalformed: true);
      expect(body, contains('filename="image.png"'));
      for (final private in [
        'Bearer synthetic',
        'signature=synthetic',
        'source.png',
        'page-1',
        'images.example',
      ]) {
        expect(body, isNot(contains(private)));
      }
      expect(peer.mediaReads, 1);
    },
  );

  test(
    'prepared input uploads only after an explicit search and cannot be rewritten during it',
    () async {
      await config({'gate': true});
      final value = input();
      final original = await platform.file.readAsBytes();
      late Uint8List preparedBytes;
      await value.use((file, _, _) async {
        await file.writeAsBytes(
          img.encodeJpg(codec.quadrants()..exif.imageIfd.orientation = 6),
        );
        final prepared = await registry.prepareImageSearchImage(
          value,
          codec.limits(bytes: 1024, width: 64, height: 64),
        );
        expect(peer.requests, isEmpty);
        preparedBytes = await file.readAsBytes();
        final pending = registry.searchPreparedImage(
          'engine.one',
          value,
          encoding: await prepared.encoding,
        );
        await bridge.entered.future;
        try {
          await expectLater(
            registry.prepareImageSearchImage(value, codec.limits()),
            registryError('image_search_busy'),
          );
          expect((await prepared.encoding).width, 16);
        } finally {
          bridge.release.complete({});
        }
        expect((await pending).candidates, hasLength(1));
      });
      expect(peer.requests, hasLength(1));
      final body = latin1.decode(peer.bodies.single);
      expect(body, contains('content-type: image/png'));
      final payloadStart = body.indexOf('\r\n\r\n') + 4;
      expect(
        peer.bodies.single.sublist(
          payloadStart,
          payloadStart + preparedBytes.length,
        ),
        preparedBytes,
      );
      expect(await platform.file.readAsBytes(), original);
    },
  );

  test(
    'outside a use callback and other work purposes cannot authorize an upload',
    () async {
      final value = input();
      await value.prepare();
      await expectLater(search(value), registryError('upload_grant'));
      final editor = input(purpose: MediaWorkPurpose.edit);
      await expectLater(
        editor.use((_, _, _) => search(editor)),
        registryError('upload_grant'),
      );
      expect(peer.requests, isEmpty);
    },
  );

  for (final change in [
    'source-config',
    'service-config',
    'source-account',
    'service-account',
    'service-toggle',
    'credentials',
    'expired',
  ]) {
    test('a delayed upload rejects $change before sending bytes', () async {
      await config({'gate': true});
      final value = input();
      final rejected = expectLater(
        value.use((_, _, _) => search(value)),
        registryError(change == 'expired' ? 'upload_grant' : 'auth_changed'),
      );
      await bridge.entered.future;
      switch (change) {
        case 'source-config':
          await registry.store.save(
            registry.store
                .find('one')
                .copyWith(
                  config: {
                    ...registry.store.find('one').config,
                    'changed': true,
                  },
                ),
          );
        case 'service-config':
          await config({'gate': true, 'changed': true});
        case 'source-account':
          await registry.invalidateAccount('one', revokeFavoriteCovers: false);
        case 'service-account':
          await registry.invalidateAccount(
            'engine.one',
            revokeFavoriteCovers: false,
          );
        case 'service-toggle':
          await registry.packages.setEnabled('engine', false);
          await registry.packages.setEnabled('engine', true);
        case 'credentials':
          await registry.store.secrets.write(
            'engine.one',
            'apiKey',
            'changed-external-secret',
          );
        case 'expired':
          registry.time = const Duration(minutes: 3);
      }
      if (!bridge.release.isCompleted) bridge.release.complete({});
      await rejected;
      expect(peer.requests, isEmpty);
    });
  }

  test(
    'ordinary source and service renewals remain valid in their existing account',
    () async {
      await config({'renew': true});
      final value = input();
      final sourceEpoch = registry.accountVersion('one'),
          serviceEpoch = registry.accountVersion('engine.one');
      final result = await value.use((_, _, _) async {
        await registry.call('one', 'refreshAuth', {});
        return search(value);
      });
      expect(result.candidates, hasLength(1));
      expect(registry.accountVersion('one'), sourceEpoch);
      expect(registry.accountVersion('engine.one'), serviceEpoch);
      expect(
        await registry.store.secrets.read('engine.one', 'accessToken'),
        'synthetic-renewed',
      );
      expect(peer.requests, hasLength(1));
    },
  );

  for (final renewal in ['source', 'service']) {
    test(
      'an unrelated store notification during a pending $renewal credential write preserves renewal',
      () async {
        await config(renewal == 'source' ? {'gate': true} : {'renew': true});
        final value = input();
        Object? failure;
        SourceImageSearchPage? result;
        final owner = renewal == 'source' ? 'one' : 'engine.one';
        gatedSecret = 'wowgallery_source:$owner:accessToken';
        final pending = value
            .use((_, _, _) => search(value))
            .then<void>(
              (v) {
                result = v;
              },
              onError: (Object e) {
                failure = e;
              },
            );
        Future<Map<String, dynamic>>? refreshing;
        if (renewal == 'source') {
          await bridge.entered.future;
          refreshing = registry.call('one', 'refreshAuth', {});
        }
        await writeEntered.future;
        try {
          await registry.store.save(
            registry.store
                .find('engine.two')
                .copyWith(name: 'Unrelated rename'),
          );
        } finally {
          allowWrite.complete();
          await refreshing;
          if (!bridge.release.isCompleted) bridge.release.complete({});
        }
        await pending;
        expect(failure, isNull);
        expect(result!.candidates, hasLength(1));
        expect(peer.requests, hasLength(1));
      },
    );
  }

  test(
    'revoking the native source grant after use starts prevents any upload',
    () async {
      await config({'gate': true});
      final value = input();
      final epoch = registry.accountVersion('engine.one');
      final rejected = expectLater(
        value.use((_, _, _) => search(value)),
        registryError('input_permission'),
      );
      await bridge.entered.future;
      platform.allowed = false;
      bridge.release.complete({});
      await rejected;
      expect(peer.requests, isEmpty);
      expect(registry.accountVersion('engine.one'), epoch);
    },
  );

  test(
    'revoking the native source grant before result publication rejects late hits',
    () async {
      peer.respond = (_) async {
        platform.allowed = false;
        return ResponseBody.fromString(
          '{"candidates":[]}',
          200,
          headers: {
            'content-type': ['application/json'],
          },
        );
      };
      final value = input();
      final epoch = registry.accountVersion('engine.one');
      await expectLater(
        value.use((_, _, _) => search(value)),
        registryError('input_permission'),
      );
      expect(peer.requests, hasLength(1));
      expect(registry.accountVersion('engine.one'), epoch);
    },
  );

  test(
    'another instance cannot reuse a registered handle through generic call',
    () async {
      await config({'gate': true});
      final value = input();
      final result = value.use((_, _, _) async {
        final first = search(value);
        await bridge.entered.future;
        expect(bridge.observedParameters!.keys.toSet(), {
          'inputHandle',
          'attemptId',
        });
        await expectLater(
          registry.call(
            'engine.two',
            'imageSearch',
            bridge.observedParameters!,
          ),
          registryError('upload_grant'),
        );
        await expectLater(
          registry.call('engine.one', 'beginAuth', bridge.observedParameters!),
          registryError('upload_grant'),
        );
        bridge.release.complete({});
        return first;
      });
      expect((await result).candidates, hasLength(1));
      expect(peer.requests, hasLength(1));
    },
  );

  test(
    'navigation-only updates preserve an active source and service attempt',
    () async {
      await config({'gate': true});
      final value = input();
      final pending = value.use((_, _, _) => search(value));
      await bridge.entered.future;
      for (final id in ['one', 'engine.one']) {
        await registry.store.save(
          registry.store
              .find(id)
              .copyWith(navigation: {'entry': 'kept', 'offset': 99}),
        );
      }
      bridge.release.complete({});
      expect((await pending).candidates, hasLength(1));
      expect(registry.store.find('engine.one').navigation['offset'], 99);
    },
  );

  test('an explicit cancellation before upload sends no bytes', () async {
    await config({'gate': true});
    final value = input(), cancellation = PluginCancellation();
    final rejected = expectLater(
      value.use((_, _, _) => search(value, cancellation: cancellation)),
      registryError('cancelled'),
    );
    await bridge.entered.future;
    cancellation.cancel();
    await rejected;
    expect(peer.requests, isEmpty);
  });

  for (final values in <Map<String, dynamic>>[
    {'target': 'https://search.example/other'},
    {'forgedHandle': 'not-the-owned-handle'},
    {'repeat': true},
  ]) {
    test('the real callback enforces ${values.keys.single}', () async {
      await config(values);
      final value = input();
      await expectLater(
        value.use((_, _, _) => search(value)),
        registryError('upload_grant'),
      );
      expect(peer.requests, hasLength(values.containsKey('repeat') ? 1 : 0));
    });
  }

  test(
    'a malformed result fails its own group without inventing an empty result',
    () async {
      peer.respond = (request) async => ResponseBody.fromString(
        request.headers['X-Api-Key'] == 'engine.one-key'
            ? '{"wrongSchema":true}'
            : '{"candidates":[{"id":"hit","sourceUrl":"https://public.example/42"}]}',
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
      final value = input();
      final failures = <Object>[];
      final results = await value.use(
        (_, _, _) => Future.wait<SourceImageSearchPage?>([
          search(value).then<SourceImageSearchPage?>(
            (v) => v,
            onError: (Object error) {
              failures.add(error);
              return null;
            },
          ),
          search(value, service: 'engine.two'),
        ]),
      );
      expect(
        failures.single,
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'content',
        ),
      );
      expect(results.first, isNull);
      expect(results.last!.candidates, hasLength(1));
      expect(peer.requests, hasLength(2));
    },
  );

  for (final change in ['service-account', 'source-account', 'credentials']) {
    test('a response received after $change cannot publish a result', () async {
      final entered = Completer<void>();
      var responseClosed = false;
      final body = StreamController<Uint8List>(
        onListen: () => entered.complete(),
        onCancel: () {
          responseClosed = true;
        },
      );
      peer.respond = (_) async => ResponseBody(
        body.stream,
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
      final value = input();
      final rejected = expectLater(
        value.use((_, _, _) => search(value)),
        registryError('auth_changed'),
      );
      await entered.future;
      if (change == 'credentials') {
        await registry.store.secrets.write(
          'engine.one',
          'apiKey',
          'external-change',
        );
        body.add(Uint8List.fromList(utf8.encode('{"candidates":[]}')));
      } else {
        await registry.invalidateAccount(
          change == 'source-account' ? 'one' : 'engine.one',
          revokeFavoriteCovers: false,
        );
      }
      await rejected;
      expect(responseClosed, isTrue);
      expect(peer.requests, hasLength(1));
      await body.close();
    });
  }

  test(
    'disposing the registry cancels uploads and waits for the input consumer',
    () async {
      final entered = Completer<void>();
      var responseClosed = false;
      final body = StreamController<Uint8List>(
        onListen: () => entered.complete(),
        onCancel: () {
          responseClosed = true;
        },
      );
      peer.respond = (_) async => ResponseBody(
        body.stream,
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
      final value = input();
      final rejected = expectLater(
        value.use((_, _, _) => search(value)),
        registryError('cancelled'),
      );
      await entered.future;
      await registry.disposeCache();
      await rejected;
      expect(responseClosed, isTrue);
      await expectLater(search(value), registryError('cancelled'));
      await body.close();
    },
  );

  test(
    'a third concurrent service is rejected before its interpreter or transport',
    () async {
      await config({'gate': true});
      await config({'gate': true}, 'engine.two');
      await registry.store.save(
        const SourceInstance(
          id: 'engine.three',
          pluginId: 'engine',
          name: 'Third',
          role: SourcePluginRole.imageSearch,
        ),
      );
      final value = input();
      await value.use((_, _, _) async {
        final first = search(value),
            second = search(value, service: 'engine.two');
        await bridge.bothEntered.future;
        await expectLater(
          search(value, service: 'engine.three'),
          registryError('image_search_busy'),
        );
        bridge.release.complete({});
        await Future.wait([first, second]);
      });
      expect(peer.requests, hasLength(2));
    },
  );

  test(
    'an unawaited job cannot outlive its exact use callback generation',
    () async {
      await config({'gate': true});
      final value = input();
      Object? failure;
      late Future<void> pending;
      await value.use((_, _, _) async {
        pending = search(value).then<void>(
          (_) {},
          onError: (Object error) {
            failure = error;
          },
        );
        await bridge.entered.future;
      });
      await pending;
      expect(
        failure,
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'cancelled',
        ),
      );
      expect(peer.requests, isEmpty);
    },
  );

  test('an auth failure after upload is not replayed', () async {
    await config({'renew': true});
    peer.respond = (_) async => ResponseBody.fromString(
      '{}',
      401,
      headers: {
        'content-type': ['application/json'],
      },
    );
    final value = input();
    await expectLater(
      value.use((_, _, _) => search(value)),
      registryError('auth'),
    );
    expect(peer.requests, hasLength(1));
  });

  test(
    'input close waits for the real response consumer before deleting its copy',
    () async {
      final entered = Completer<void>(),
          cancelling = Completer<void>(),
          release = Completer<void>();
      final body = StreamController<Uint8List>(
        onListen: () => entered.complete(),
        onCancel: () async {
          cancelling.complete();
          await release.future;
        },
      );
      peer.respond = (_) async => ResponseBody(
        body.stream,
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
      final value = input();
      late File copy;
      final rejected = expectLater(
        value.use((file, _, _) {
          copy = file;
          return search(value);
        }),
        registryError('cancelled'),
      );
      await entered.future;
      var closed = false;
      final closing = value.close().then((_) {
        closed = true;
      });
      await cancelling.future;
      try {
        expect(closed, isFalse);
        expect(await copy.exists(), isTrue);
      } finally {
        release.complete();
        await closing;
        await rejected;
        await body.close();
      }
      expect(await copy.exists(), isFalse);
    },
  );

  test(
    'two service jobs share one use callback; a busy service is rejected separately',
    () async {
      await config({'gate': true});
      final value = input();
      final results = await value.use((_, _, _) async {
        final first = search(value);
        await bridge.entered.future;
        await expectLater(search(value), registryError('image_search_busy'));
        final second = await search(value, service: 'engine.two');
        bridge.release.complete({});
        return [await first, second];
      });
      expect(results.every((r) => r.candidates.length == 1), isTrue);
      expect(peer.requests, hasLength(2));
      expect(peer.mediaReads, 1);
    },
  );
}
