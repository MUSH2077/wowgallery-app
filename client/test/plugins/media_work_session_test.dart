import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9YQAAAAASUVORK5CYII=',
);
late Directory root;

class RealHttpOverrides extends HttpOverrides {}

// Pause only the source stream; bytes, path and length remain the real HTTP file.
class PausedReadFile implements File {
  PausedReadFile(this.file, this.started, this.release);
  final File file;
  final Completer<void> started, release;
  @override
  String get path => file.path;
  @override
  Future<int> length() => file.length();
  @override
  Stream<List<int>> openRead([int? start, int? end]) async* {
    started.complete();
    await release.future;
    yield* file.openRead(start, end);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class WorkRegistry extends SourceRegistry {
  WorkRegistry(super.store, super.packages, super.bridge, super.platform)
    : super(useHostPersistence: false);
  Map<String, dynamic>? nextResource;
  int resolutions = 0;
  Completer<void>? copyStarted, allowCopy;
  @override
  Future<File> mediaForWorkSession(
    SourceWork work,
    AssetRef ref, {
    required CancelToken cancellation,
    Set<String>? allowedKinds,
    void Function(int, int)? onProgress,
    void Function(String?)? onMimeType,
  }) async {
    final file = await super.mediaForWorkSession(
      work,
      ref,
      cancellation: cancellation,
      allowedKinds: allowedKinds,
      onProgress: onProgress,
      onMimeType: onMimeType,
    );
    return copyStarted == null
        ? file
        : PausedReadFile(file, copyStarted!, allowCopy!);
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final result = await super.call(
      id,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (operation != 'resolveMedia') return result;
    resolutions++;
    return nextResource ?? result;
  }
}

class WorkPlatform extends PlatformSourceBridge {
  WorkPlatform(super.store, this.file);
  final File file;
  File Function(File)? returnedFile;
  int reads = 0;
  bool allowed = true;
  Future<bool> Function()? permissionCheck;
  Completer<void>? started, release;
  @override
  Future<bool> canReadCachedMedia(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref,
    String? kind,
  ) async => permissionCheck == null ? allowed : await permissionCheck!();
  @override
  Future<File> readMedia(
    SourceInstance instance,
    MediaResource resource,
    CancelToken cancel, {
    void Function(int, int)? onProgress,
  }) async {
    reads++;
    started?.complete();
    await release?.future;
    if (!allowed) {
      throw const PluginExecutionException(
        'Synthetic grant revoked',
        code: 'permission',
      );
    }
    return returnedFile?.call(file) ?? file;
  }
}

class ImageHttp implements HttpClientAdapter {
  Uint8List responseBytes = png;
  int reads = 0;
  int status = 200;
  String? authorization;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    reads++;
    authorization = options.headers['Authorization'] as String?;
    expect(options.uri.queryParameters['signature'], 'synthetic');
    return ResponseBody.fromBytes(
      responseBytes,
      status,
      headers: {
        'content-type': ['image/png'],
        'content-length': ['${responseBytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class Fixture {
  Fixture(this.registry, this.platform, this.work, this.http);
  final WorkRegistry registry;
  final WorkPlatform platform;
  final SourceWork work;
  final ImageHttp http;
  MediaWorkSession session({
    int page = 1,
    String quality = 'original',
    int maxBytes = 1024,
    int totalBytes = 4096,
    Set<String>? allowedKinds,
  }) {
    final session = MediaWorkSession(
      registry,
      work,
      asset: AssetRef(work.ref, 'page-$page', quality: quality),
      page: page,
      purpose: MediaWorkPurpose.edit,
      maxBytes: maxBytes,
      totalBytes: totalBytes,
      allowedKinds: allowedKinds,
    );
    addTearDown(session.close);
    return session;
  }
}

Future<Fixture> fixture({
  String kind = 'document',
  String category = 'online',
  List<String>? permissions,
  String? actualQuality,
  bool corrupt = false,
  String? httpUrl,
  bool omitQuality = false,
  Map<String, dynamic>? rawResource,
  Map<String, dynamic>? detailResource,
  String detailQuality = 'original',
}) async {
  SharedPreferences.setMockInitialValues({});
  final values = <String, String>{};
  final store = SourceStore(
    await SharedPreferences.getInstance(),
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
  final directory = await root.createTemp('fixture-');
  final file = await File(
    '${directory.path}/source.png',
  ).writeAsBytes(corrupt ? [1, 2, 3] : png);
  final platform = WorkPlatform(store, file);
  final http = ImageHttp();
  final dio = Dio();
  if (httpUrl == null) dio.httpClientAdapter = http;
  if (httpUrl != null) {
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => RealHttpOverrides().createHttpClient(null),
    );
  }
  final resource = <String, dynamic>{
    'kind': kind,
    'locator': kind == 'http'
        ? httpUrl ?? 'https://images.example/image?signature=synthetic'
        : 'synthetic-read-only',
    'mimeType': 'image/png',
    if (actualQuality != null) 'quality': actualQuality,
    if (kind == 'http') 'headers': {'Authorization': 'Bearer synthetic'},
  };
  await store.save(
    SourceInstance(
      id: 'one',
      pluginId: 'fixture',
      name: 'One',
      config: {
        'resource': rawResource ?? resource,
        'omitQuality': omitQuality || rawResource != null,
        if (detailResource != null) 'detailResource': detailResource,
        'detailQuality': detailQuality,
        if (httpUrl != null) 'baseUrl': httpUrl,
      },
    ),
  );
  final package = SourcePackage(
    PluginManifest.fromJson({
      'id': 'fixture',
      'name': 'Fixture',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'category': category,
      'permissions':
          permissions ??
          ['documents', 'media', 'http', 'webdav', 'smb', 'secrets'],
      'domains': [httpUrl == null ? 'images.example' : '@configured'],
    }),
    '''
Future<dynamic> sourcePlugin(Map r) async {
 if(r['operation']=='describe') return {'operations':['getWork','resolveMedia','refreshAuth']};
 if(r['operation']=='getWork') return {'id':'work','assets':[
   {'id':'page-0','mimeType':'image/png'}, {'id':'page-1','mimeType':'image/png',
    if(r['config']['detailResource']!=null) 'variants':[
      {'quality':r['config']['detailQuality'],'resource':r['config']['detailResource']}
    ]}]};
 if(r['operation']=='refreshAuth') {
   await hostCall('secretWrite',{'field':'accessToken','value':'synthetic-renewal'}); return {};
 }
 if(r['parameters']['assetId']!='page-0' && r['parameters']['assetId']!='page-1') throw 'Wrong page';
 return <String, dynamic>{...r['config']['resource'],
   if(r['config']['omitQuality']!=true) 'quality':r['config']['resource']['quality'] ?? r['parameters']['quality']};
}
''',
  );
  final registry = WorkRegistry(
    store,
    PluginPackages(
      directory,
      store.preferences,
      bundled: {'fixture': package},
      validate: (_) async {},
    ),
    SourceHostBridge(store, http: dio, platformCall: platform.call),
    platform,
  );
  addTearDown(() async {
    if (platform.release?.isCompleted == false) platform.release!.complete();
    await registry.disposeCache();
    await registry.closePlayback();
  });
  return Fixture(
    registry,
    platform,
    await registry.getWork(const WorkRef('one', 'work')),
    http,
  );
}

Matcher code(String code) =>
    isA<PluginExecutionException>().having((e) => e.code, 'code', code);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('media-work-tests-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => root.path,
        );
  });
  tearDownAll(() async => root.delete(recursive: true));

  test(
    'real Registry cache hit avoids another transport; edits isolate source and cache',
    () async {
      final f = await fixture();
      final ref = AssetRef(f.work.ref, 'page-1');
      final source = await f.registry.mediaForWork(f.work, ref);
      final s = f.session();
      final input = await s.prepare();
      expect(
        (input.page, input.width, input.height, input.quality),
        (1, 1, 1, 'original'),
      );
      await s.use((file, input, cancel) async {
        expect(file.path, isNot(source.path));
        await file.writeAsBytes([9, 8, 7]);
      });
      expect(await source.readAsBytes(), png);
      expect(f.platform.reads, 1);
      expect(await f.registry.media(ref), source);
      await s.close();
      expect(await f.platform.file.exists(), isTrue);
    },
  );

  test('page/identity validation rejects mismatches without reads', () async {
    final f = await fixture();
    expect(
      () => MediaWorkSession(
        f.registry,
        f.work,
        asset: AssetRef(f.work.ref, 'page-0'),
        page: 1,
        purpose: MediaWorkPurpose.wallpaper,
      ),
      throwsArgumentError,
    );
    final s = f.session(page: 0);
    expect((await s.prepare()).asset.id, 'page-0');
    expect(f.platform.reads, 1);
  });

  test(
    'original failure is explicit; lower quality requires a new explicit request',
    () async {
      final f = await fixture(actualQuality: 'medium');
      final original = f.session();
      await expectLater(original.prepare(), throwsA(code('quality')));
      expect(original.progress.value.$1, MediaWorkPhase.failed);
      expect(f.platform.reads, 0);
      final selected = f.session(quality: 'medium');
      expect((await selected.prepare()).quality, 'medium');
    },
  );

  test('strict request rejects a previously cached lower quality', () async {
    final f = await fixture(actualQuality: 'medium');
    await f.registry.media(AssetRef(f.work.ref, 'page-1'));
    await expectLater(f.session().prepare(), throwsA(code('quality')));
    expect(f.platform.reads, 1);
  });

  test('close settles failed preparation across error zones', () async {
    final f = await fixture(actualQuality: 'medium');
    final prepared = Completer<void>();
    final uncaught = <Object>[];
    late MediaWorkSession session;
    runZonedGuarded(
      () async {
        session = MediaWorkSession(
          f.registry,
          f.work,
          asset: AssetRef(f.work.ref, 'page-1'),
          page: 1,
          purpose: MediaWorkPurpose.edit,
        );
        await expectLater(session.prepare(), throwsA(code('quality')));
        prepared.complete();
      },
      (error, stack) {
        uncaught.add(error);
        if (!prepared.isCompleted) prepared.completeError(error, stack);
      },
    );
    await prepared.future.timeout(const Duration(seconds: 5));
    await session.close().timeout(const Duration(seconds: 2));
    expect(uncaught, isEmpty);
    expect(session.progress.value.$1, MediaWorkPhase.closed);
  });

  test(
    'mismatched cache retries resolution after original recovers without deleting a lease',
    () async {
      final f = await fixture(kind: 'http', actualQuality: 'medium');
      final ref = AssetRef(f.work.ref, 'page-1');
      final before = f.registry.browseSessionContext('one');
      final lower = await f.registry.media(ref);
      final lease = f.registry.retainMedia(lower);
      addTearDown(lease.release);
      await expectLater(f.session().prepare(), throwsA(code('quality')));
      expect(f.registry.resolutions, 2);
      expect(await f.registry.media(ref), lower);
      expect(f.http.reads, 1);
      f.registry.nextResource = {
        ...jsonMap(f.registry.store.find('one').config['resource']),
        'quality': 'original',
      };
      final recovered = f.session();
      expect((await recovered.prepare()).quality, 'original');
      expect(f.registry.resolutions, 3);
      expect(f.http.reads, 2);
      expect(f.registry.browseSessionContext('one'), before);
      expect(
        (await (await f.registry.prepareCache()).clear({
          CacheCategory.browsing,
        })).skipped,
        greaterThanOrEqualTo(1),
      );
      expect(await lower.exists(), isTrue);
    },
  );

  test(
    'unverified HTTP cache cannot certify recovery even when its descriptor matches',
    () async {
      final f = await fixture(kind: 'http', omitQuality: true);
      final ref = AssetRef(f.work.ref, 'page-1');
      final before = f.registry.browseSessionContext('one');
      final unknown = await f.registry.media(ref);
      final lease = f.registry.retainMedia(unknown);
      addTearDown(lease.release);
      await expectLater(
        f.session().prepare(),
        throwsA(code('quality_unverified')),
      );
      expect(f.registry.resolutions, 2);
      expect(await f.registry.media(ref), unknown);
      expect(f.http.reads, 1);
      f.registry.nextResource = {
        ...jsonMap(f.registry.store.find('one').config['resource']),
        'quality': 'original',
      };
      expect((await f.session().prepare()).quality, 'original');
      expect(f.registry.resolutions, 3);
      expect(f.http.reads, 2);
      expect((await f.registry.media(ref)).path, isNot(unknown.path));
      expect(f.registry.browseSessionContext('one'), before);
      expect(
        (await (await f.registry.prepareCache()).clear({
          CacheCategory.browsing,
        })).skipped,
        greaterThanOrEqualTo(1),
      );
      expect(await unknown.exists(), isTrue);
    },
  );

  test(
    'ordinary cross-quality reuse cannot upgrade unknown bytes before strict input',
    () async {
      final f = await fixture(kind: 'http', omitQuality: true);
      final medium = AssetRef(f.work.ref, 'page-1', quality: 'medium');
      final unknown = await f.registry.media(medium);
      final lease = f.registry.retainMedia(unknown);
      addTearDown(lease.release);
      f.registry.nextResource = {
        ...jsonMap(f.registry.store.find('one').config['resource']),
        'quality': 'original',
      };
      final original = await f.registry.media(AssetRef(f.work.ref, 'page-1'));
      expect(original.path, isNot(unknown.path));
      expect(f.http.reads, 2);
      final session = f.session();
      expect((await session.prepare()).quality, 'original');
      await session.use((file, _, __) async {
        expect(await file.readAsBytes(), png);
      });
      expect(f.http.reads, 2);
      expect(await unknown.exists(), isTrue);
    },
  );

  test(
    'restricted kinds snapshot caller permissions and cannot be widened',
    () async {
      final f = await fixture(kind: 'http', actualQuality: 'original');
      final allowed = <String>{'photo', 'document'};
      final session = f.session(allowedKinds: allowed);
      allowed.add('http');
      expect(session.allowedKinds, {'photo', 'document'});
      expect(() => session.allowedKinds!.add('http'), throwsUnsupportedError);
      await expectLater(session.prepare(), throwsA(code('unsupported')));
      expect(f.http.reads, 0);
    },
  );

  test(
    'restricted kinds reject cross-quality HTTP reuse without deleting warm bytes',
    () async {
      final f = await fixture(kind: 'http', actualQuality: 'original');
      final cached = await f.registry.media(
        AssetRef(f.work.ref, 'page-1', quality: 'medium'),
      );
      expect(
        f.http.reads,
        1,
        reason: 'Separate authorized browsing warmup GET',
      );
      final session = f.session(allowedKinds: {'photo', 'document'});
      await expectLater(session.prepare(), throwsA(code('unsupported')));
      expect(f.http.reads, 1);
      expect(await cached.readAsBytes(), png);
    },
  );

  test(
    'equal actual quality still permits authorized cross-request reuse',
    () async {
      final f = await fixture(kind: 'http', actualQuality: 'original');
      final medium = await f.registry.media(
        AssetRef(f.work.ref, 'page-1', quality: 'medium'),
      );
      final original = await f.registry.media(AssetRef(f.work.ref, 'page-1'));
      expect(original.path, medium.path);
      expect(f.http.reads, 1);
      final session = f.session();
      expect((await session.prepare()).quality, 'original');
      await session.use((file, _, __) async {
        expect(await file.readAsBytes(), png);
      });
      expect(f.http.reads, 1);
    },
  );

  for (final quality in [
    'original',
    'medium',
    'large',
    'thumbnail',
    'preview',
  ]) {
    test(
      'unlabelled $quality is unknown, never the SDK original default',
      () async {
        final f = await fixture(omitQuality: true);
        final ref = AssetRef(f.work.ref, 'page-1', quality: quality);
        final browserFile = await f.registry.media(ref);
        await expectLater(
          f.session(quality: quality).prepare(),
          throwsA(code('quality_unverified')),
        );
        expect(f.registry.resolutions, 2);
        expect(f.platform.reads, 1);
        expect(await f.registry.media(ref), browserFile);
      },
    );
    test('explicit actual $quality is accepted for that selection', () async {
      final f = await fixture(actualQuality: quality);
      expect((await f.session(quality: quality).prepare()).quality, quality);
    });
  }

  test(
    'an outer original label does not certify an unlabelled detail resource',
    () async {
      final f = await fixture(
        actualQuality: 'medium',
        detailResource: {
          'kind': 'document',
          'locator': 'synthetic-preview',
          'mimeType': 'image/png',
        },
      );
      await expectLater(f.session().prepare(), throwsA(code('quality')));
      expect(f.registry.resolutions, 1);
      expect(f.platform.reads, 0);
    },
  );

  test('cancel before start and late results never reach a consumer', () async {
    final f = await fixture();
    final before = f.session();
    await before.cancel();
    await expectLater(before.prepare(), throwsA(code('cancelled')));
    expect(f.platform.reads, 0);
    f.platform.started = Completer<void>();
    f.platform.release = Completer<void>();
    final s = f.session();
    final pending = expectLater(s.prepare(), throwsA(anything));
    await f.platform.started!.future;
    final close = s.cancel();
    f.platform.release!.complete();
    await pending;
    await close;
    await expectLater(
      s.use((_, __, ___) async => fail('stale consumer')),
      throwsA(anything),
    );
    expect(s.progress.value.$1, MediaWorkPhase.cancelled);
  });

  for (final change in [
    'account',
    'credentials',
    'config',
    'disabled',
    'plugin',
    'permission',
  ]) {
    test(
      'submission revalidates $change and never invokes old consumer',
      () async {
        final f = await fixture();
        final s = f.session();
        await s.prepare();
        switch (change) {
          case 'account':
            await f.registry.invalidateAccount('one');
          case 'credentials':
            await f.registry.store.secrets.write(
              'one',
              'accessToken',
              'other-account',
            );
          case 'config':
            await f.registry.store.save(
              f.registry.store.find('one').copyWith(config: {'changed': true}),
            );
          case 'disabled':
            await f.registry.store.save(
              f.registry.store.find('one').copyWith(enabled: false),
            );
          case 'plugin':
            await f.registry.packages.setEnabled('fixture', false);
          case 'permission':
            f.platform.allowed = false;
        }
        await expectLater(
          s.use((_, __, ___) async => fail('stale consumer')),
          throwsA(anything),
        );
      },
    );
  }

  test('normal guarded renewal and navigation preserve the session', () async {
    final f = await fixture();
    final s = f.session();
    await s.prepare();
    await f.registry.call('one', 'refreshAuth', {});
    await f.registry.store.save(
      f.registry.store.find('one').copyWith(navigation: {'entry': 'other'}),
    );
    await s.use((file, _, __) async => expect(await file.readAsBytes(), png));
  });

  test('switch during delayed read rejects preparation', () async {
    final f = await fixture();
    f.platform.started = Completer<void>();
    f.platform.release = Completer<void>();
    final s = f.session();
    final pending = expectLater(s.prepare(), throwsA(code('auth_changed')));
    await f.platform.started!.future;
    await f.registry.invalidateAccount('one');
    f.platform.release!.complete();
    await pending;
  });

  test(
    'space cap and decoding failure release reservations and clean copies',
    () async {
      final f = await fixture();
      await expectLater(
        f.session(maxBytes: 1).prepare(),
        throwsA(code('space')),
      );
      final broken = await fixture(corrupt: true);
      await expectLater(broken.session().prepare(), throwsA(anything));
      final good = f.session(totalBytes: png.length);
      await good.prepare();
      await good.close();
      expect(
        root.listSync().whereType<File>().where(
          (f) => f.path.contains('wowgallery-work-'),
        ),
        isEmpty,
      );
    },
  );

  test(
    'concurrent leases survive cache clear; close waits for consumer',
    () async {
      final f = await fixture();
      final a = f.session(), b = f.session();
      await Future.wait([a.prepare(), b.prepare()]);
      final cache = await f.registry.prepareCache();
      final result = await cache.clear({CacheCategory.sharing});
      expect(result.skipped, 2);
      await a.close();
      final entered = Completer<void>(), release = Completer<void>();
      late File copy;
      final use = b.use((file, _, cancel) async {
        copy = file;
        entered.complete();
        await release.future;
        expect(cancel.isCancelled, isTrue);
        expect(await file.exists(), isTrue);
      });
      await entered.future;
      final close = b.close();
      expect(await copy.exists(), isTrue);
      final rejected = expectLater(use, throwsA(code('cancelled')));
      release.complete();
      await rejected;
      await close;
      expect(await copy.exists(), isFalse);
    },
  );

  test('orphan discovery is narrow and active files remain leased', () async {
    final cache = HostCacheManager(root);
    final orphan = await File(
      '${root.path}/wowgallery-work-${'a' * 32}.image',
    ).writeAsBytes(png);
    final unrelated = await File('${root.path}/other.image').writeAsBytes(png);
    final lease = cache.retain(orphan);
    expect((await cache.clear({CacheCategory.sharing})).skipped, 1);
    lease.release();
    expect((await cache.clear({CacheCategory.sharing})).deletedFiles, 1);
    expect(await unrelated.exists(), isTrue);
    await unrelated.delete();
  });

  test(
    'concurrent reservations and ready copies share one space cap',
    () async {
      final f = await fixture();
      final a = f.session(totalBytes: png.length);
      final b = f.session(totalBytes: png.length);
      final results = await Future.wait([
        for (final s in [a, b])
          s.prepare().then(
            (_) => true,
            onError: (Object error) {
              expect(error, code('space'));
              return false;
            },
          ),
      ]);
      expect(results.where((success) => success).length, 1);
      await a.close();
      await b.close();
      await f.session(totalBytes: png.length).prepare();
    },
  );

  test(
    'cancel during copying cleans partial file and retains source',
    () async {
      final f = await fixture();
      final s = f.session();
      Future<void>? cancellation;
      s.progress.addListener(() {
        if (s.progress.value.$1 == MediaWorkPhase.copying &&
            cancellation == null) {
          cancellation = s.cancel();
        }
      });
      await expectLater(s.prepare(), throwsA(code('cancelled')));
      await cancellation;
      expect(await f.platform.file.readAsBytes(), png);
      expect(
        root.listSync().whereType<File>().where(
          (f) => f.path.contains('wowgallery-work-'),
        ),
        isEmpty,
      );
    },
  );

  test('disable then re-enable never revives a prepared copy', () async {
    final f = await fixture();
    final s = f.session();
    await s.prepare();
    final instance = f.registry.store.find('one');
    await f.registry.store.save(instance.copyWith(enabled: false));
    await f.registry.store.save(instance.copyWith(enabled: true));
    await expectLater(
      s.use((_, __, ___) async => fail('revived')),
      throwsA(code('auth_changed')),
    );
  });

  test(
    'HTTP auth failure stays explicit and deletes partial transport file',
    () async {
      final f = await fixture(kind: 'http');
      f.http.status = 401;
      final s = f.session();
      await expectLater(s.prepare(), throwsA(code('auth')));
      expect(s.progress.value.$1, MediaWorkPhase.failed);
      expect(f.http.reads, 1);
    },
  );

  test(
    'loopback HTTP streams signed authenticated input once and reports progress',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var reads = 0;
      server.listen((request) async {
        reads++;
        expect(request.uri.queryParameters['signature'], 'synthetic');
        expect(request.headers.value('authorization'), 'Bearer synthetic');
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.contentLength = png.length;
        request.response.add(png);
        await request.response.close();
      });
      final f = await fixture(
        kind: 'http',
        httpUrl: 'http://127.0.0.1:${server.port}/page-1?signature=synthetic',
      );
      final s = f.session();
      final progress = <(MediaWorkPhase, int, int)>[];
      s.progress.addListener(() => progress.add(s.progress.value));
      await s.prepare();
      await s.use((file, _, __) async => expect(await file.readAsBytes(), png));
      expect(reads, 1);
      expect(
        progress.any(
          (p) => p.$1 == MediaWorkPhase.reading && p.$2 == png.length,
        ),
        isTrue,
      );
    },
  );

  test('modified copy growth consumes the shared budget', () async {
    final f = await fixture();
    final a = f.session(maxBytes: 1024, totalBytes: 1024);
    await a.use((file, _, __) async => file.writeAsBytes(List.filled(1024, 0)));
    await expectLater(
      f.session(maxBytes: 1024, totalBytes: 1024).prepare(),
      throwsA(code('space')),
    );
    await a.close();
    await f.session(maxBytes: 1024, totalBytes: 1024).prepare();
  });

  test('oversized consumer output is rejected and removed', () async {
    final f = await fixture();
    final a = f.session(maxBytes: 100, totalBytes: 100);
    await expectLater(
      a.use((file, _, __) async => file.writeAsBytes(List.filled(101, 0))),
      throwsA(code('space')),
    );
    expect(
      root.listSync().whereType<File>().where(
        (f) => f.path.contains('wowgallery-work-'),
      ),
      isEmpty,
    );
  });

  test('unrelated plugin changes preserve the prepared work session', () async {
    final f = await fixture();
    final s = f.session();
    await s.prepare();
    await f.registry.packages.setEnabled('unrelated', false);
    await s.use((file, _, __) async => expect(await file.readAsBytes(), png));
  });

  test(
    'browsing cache cleanup skips the source lease during copying',
    () async {
      final f = await fixture(kind: 'http');
      final source = await f.registry.media(AssetRef(f.work.ref, 'page-1'));
      final cache = await f.registry.prepareCache();
      final s = f.session();
      f.registry.copyStarted = Completer<void>();
      final release = f.registry.allowCopy = Completer<void>();
      final preparing = s.prepare();
      try {
        await f.registry.copyStarted!.future.timeout(
          const Duration(seconds: 5),
        );
        expect(s.progress.value.$1, MediaWorkPhase.copying);
        final clearing = await cache.clear({CacheCategory.browsing});
        expect(clearing.skipped, greaterThanOrEqualTo(1));
        expect(await source.exists(), isTrue);
      } finally {
        release.complete();
        await preparing;
      }
      await s.close();
    },
  );

  for (final kind in ['http', 'photo', 'webdav', 'smb']) {
    test('$kind synthetic transport through actual Registry media入口', () async {
      final f = await fixture(kind: kind);
      final s = f.session();
      expect((await s.prepare()).bytes, png.length);
      await s.use((file, _, __) async => expect(await file.readAsBytes(), png));
      if (kind == 'http') {
        expect(f.http.reads, 1);
        expect(f.http.authorization, 'Bearer synthetic');
      } else {
        expect(f.platform.reads, 1);
      }
    });
  }
}
