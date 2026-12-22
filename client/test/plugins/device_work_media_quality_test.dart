import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

const documentRoot = 'content://synthetic.documents/tree/root';
const documentId =
    '$documentRoot/document/root%3Afolder%2F%E5%90%88%E6%88%90.png';
const photoId = 'synthetic-photo-1';
final originalPng = image.encodePng(
  image.fill(
    image.Image(width: 4, height: 3),
    color: image.ColorRgba8(20, 80, 140, 255),
  ),
);
final thumbnailPng = image.encodePng(
  image.fill(
    image.Image(width: 2, height: 1),
    color: image.ColorRgba8(140, 80, 20, 255),
  ),
);
// Legacy PNG export retained for frozen #69 QA imports; #70 transport uses JPEG.
final originalJpeg = image.encodeJpg(
  image.fill(
    image.Image(width: 4, height: 3),
    color: image.ColorRgb8(20, 80, 140),
  ),
);
final thumbnailJpeg = image.encodeJpg(
  image.fill(
    image.Image(width: 2, height: 1),
    color: image.ColorRgb8(140, 80, 20),
  ),
);
late Directory _root;

/// Synthetic native boundary, not a system permission or photo-library test.
/// The complete device plugin and Registry remain the production code paths.
class DeviceNativeFixture extends PlatformSourceBridge {
  DeviceNativeFixture(
    super.store,
    this.locator,
    this.mime,
    this.original,
    this.thumbnail,
  );
  final String locator, mime;
  final File original, thumbnail;
  bool allowed = true;
  final metadataReads = <String>[];
  final reads = <MediaResource>[];
  Completer<void>? started, release;

  void _grant(SourceInstance instance, String target) {
    if (!allowed ||
        target != locator ||
        locator.startsWith('content://') &&
            instance.config['directoryUri'] != documentRoot) {
      throw const PluginExecutionException(
        'Synthetic native grant revoked',
        code: 'permission',
      );
    }
  }

  @override
  Future<Object?> call(
    SourceInstance instance,
    String operation,
    Map<String, dynamic> arguments,
    CancelToken cancel,
  ) async {
    if (cancel.isCancelled) {
      throw const PluginExecutionException(
        'Synthetic native call cancelled',
        code: 'cancelled',
      );
    }
    if (!['media', 'documents'].contains(operation) ||
        arguments['action'] != 'detail') {
      throw StateError('Unexpected native fixture operation');
    }
    final target = '${arguments['id']}';
    _grant(instance, target);
    metadataReads.add('$operation:$target');
    return {
      'id': target,
      'title': 'Synthetic input',
      'assets': [
        {
          'id': target,
          'mimeType': mime,
          'fileName': mime.startsWith('video/')
              ? 'synthetic.mp4'
              : 'synthetic.png',
        },
      ],
    };
  }

  @override
  Future<bool> canReadCachedMedia(
    PluginManifest manifest,
    SourceInstance instance,
    WorkRef ref,
    String? kind,
  ) async {
    _grant(instance, ref.id);
    return manifest.permissions.contains(
      kind == 'photo' ? 'media' : 'documents',
    );
  }

  @override
  Future<File> readMedia(
    SourceInstance instance,
    MediaResource resource,
    CancelToken cancel, {
    void Function(int, int)? onProgress,
  }) async {
    _grant(instance, resource.locator);
    reads.add(resource);
    started?.complete();
    await release?.future;
    // Models the inspected branches only. Actual PhotoManager/SAF execution
    // and real thumbnail encoding are separate local-device acceptance gates.
    final file = resource.kind == 'photo' && resource.quality == 'thumbnail'
        ? thumbnail
        : original;
    final length = await file.length();
    onProgress?.call(length, length);
    return file;
  }
}

class DeviceFixture {
  DeviceFixture(this.registry, this.native, this.work, this.manifest);
  final SourceRegistry registry;
  final DeviceNativeFixture native;
  final SourceWork work;
  final Map<String, dynamic> manifest;
  AssetRef ref([String quality = 'original']) =>
      AssetRef(work.ref, native.locator, quality: quality);
  MediaWorkSession session([String quality = 'original']) {
    final session = MediaWorkSession(
      registry,
      work,
      asset: ref(quality),
      page: 0,
      purpose: MediaWorkPurpose.edit,
    );
    addTearDown(session.close);
    return session;
  }

  Future<Map<String, dynamic>> resource(String quality) =>
      registry.call('device-fixture', 'resolveMedia', {
        'id': native.locator,
        'assetId': native.locator,
        'workId': work.id,
        'quality': quality,
      });
}

Future<DeviceFixture> deviceFixture(
  Directory root, {
  bool document = true,
  String mime = 'image/png',
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final secrets = <String, String>{};
  final store = SourceStore(
    prefs,
    SourceSecrets(
      read: (key) async => secrets[key],
      write: (key, value) async {
        secrets[key] = value;
      },
      delete: (key) async {
        secrets.remove(key);
      },
    ),
  );
  await store.save(
    SourceInstance(
      id: 'device-fixture',
      pluginId: 'device',
      name: 'Synthetic device',
      config: {'directoryUri': documentRoot},
    ),
  );
  final directory = await root.createTemp('device-fixture-');
  final native = DeviceNativeFixture(
    store,
    document ? documentId : photoId,
    mime,
    await File(
      '${directory.path}/original.image',
    ).writeAsBytes(mime == 'image/jpeg' ? originalJpeg : originalPng),
    await File('${directory.path}/thumbnail.jpg').writeAsBytes(thumbnailJpeg),
  );
  final manifest = jsonMap(
    jsonDecode(await File('../plugins/device/manifest.json').readAsString()),
  );
  final package = SourcePackage(
    PluginManifest.fromJson(manifest),
    await File('../plugins/device/main.dart').readAsString(),
  );
  // Only test-local bundled injection; signed production loading is unchanged.
  final registry = SourceRegistry(
    store,
    PluginPackages(
      directory,
      prefs,
      bundled: {'device': package},
      validate: (_) async {},
    ),
    SourceHostBridge(store, platformCall: native.call),
    native,
    useHostPersistence: false,
  );
  addTearDown(() async {
    if (native.release?.isCompleted == false) native.release!.complete();
    await registry.closePlayback();
    await registry.disposeCache();
  });
  final work = await registry.getWork(
    WorkRef('device-fixture', native.locator),
  );
  return DeviceFixture(registry, native, work, manifest);
}

Matcher _code(String code) =>
    isA<PluginExecutionException>().having((e) => e.code, 'code', code);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    _root = await Directory.systemTemp.createTemp('device-working-quality-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => _root.path,
        );
  });
  tearDownAll(() => _root.delete(recursive: true));

  test(
    'generated PNG and JPEG fixtures fully decode complete pixels',
    () async {
      for (final item in [
        (originalPng, 4, 3),
        (originalJpeg, 4, 3),
        (thumbnailJpeg, 2, 1),
      ]) {
        final codec = await ui.instantiateImageCodec(item.$1);
        try {
          final frame = await codec.getNextFrame();
          try {
            expect((frame.image.width, frame.image.height), (item.$2, item.$3));
            expect(
              (await frame.image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!.lengthInBytes,
              item.$2 * item.$3 * 4,
            );
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      }
    },
  );

  test(
    'SAF actual generated original prepares and consumes an independent copy',
    () async {
      final f = await deviceFixture(_root);
      final session = f.session();
      final input = await session.prepare();
      expect(
        (input.asset.id, input.width, input.height, input.quality),
        (documentId, 4, 3, 'original'),
      );
      await session.use((file, _, __) async {
        expect(file.path, isNot(f.native.original.path));
        expect(await file.readAsBytes(), originalPng);
        await file.writeAsBytes([9]);
      });
      expect(await f.native.original.readAsBytes(), originalPng);
      expect(f.native.reads, hasLength(1));
      expect(f.native.reads.single.kind, 'document');
      expect(f.native.reads.single.locator, documentId);
      expect(f.native.reads.single.mimeType, 'image/png');
    },
  );

  test(
    'photo medium cannot masquerade as an actually generated working quality',
    () async {
      final f = await deviceFixture(_root, document: false);
      await expectLater(
        f.session('medium').prepare(),
        throwsA(_code('quality')),
      );
      expect(f.native.reads, isEmpty);
    },
  );

  test('device MKV declaration requires the matching host patch', () async {
    final f = await deviceFixture(_root);
    final description = SourceDescription.fromJson(
      await f.registry.call('device-fixture', 'describe', {}),
    );
    expect(description.playback.containers, contains('video/x-matroska'));
    expect(
      description.playback.containers,
      containsAll(['video/mp4', 'video/webm']),
    );
    expect(f.manifest['sdk'], {'min': '1.22.2', 'maxExclusive': '2.0.0'});
    expect(f.native.reads, isEmpty);
  });

  test(
    'device retains publisher, grants, SDK and only two genuine media tiers',
    () async {
      final f = await deviceFixture(_root);
      expect(f.manifest['version'], '1.1.1');
      expect(f.manifest['publisher'], 'wowgallery.base');
      expect(f.manifest['permissions'], ['media', 'documents', 'download']);
      expect(f.manifest['sdkMajor'], 1);
      expect(f.manifest['sdk'], {'min': '1.22.2', 'maxExclusive': '2.0.0'});
      expect(
        (await f.registry.call(
          'device-fixture',
          'describe',
          {},
        ))['mediaQualities'],
        ['thumbnail', 'original'],
      );
    },
  );

  for (final document in [true, false]) {
    test(
      '${document ? 'SAF' : 'photo'} unknown browsing cache cannot acquire original proof',
      () async {
        final f = await deviceFixture(_root, document: document);
        final browser = await f.registry.media(
          f.ref(),
          hint: {
            'kind': document ? 'document' : 'photo',
            'locator': f.native.locator,
            'mimeType': 'image/png',
          },
        );
        expect(f.native.reads, hasLength(1));
        expect(await f.registry.media(f.ref()), browser);
        expect(f.native.reads, hasLength(1));
        await f.session().use((file, input, _) async {
          expect(input.quality, 'original');
          expect(await file.readAsBytes(), originalPng);
        });
        // Non-HTTP native transport must re-read, after the actual plugin has
        // provided explicit quality. An SDK default cannot certify the old hit.
        expect(f.native.reads, hasLength(2));
      },
    );

    for (final quality
        in document
            ? ['medium', 'large', 'thumbnail', 'preview']
            : ['large', 'preview']) {
      test(
        '${document ? 'SAF' : 'photo'} $quality declares actual original and strict use rejects',
        () async {
          final f = await deviceFixture(_root, document: document);
          final raw = await f.resource(quality);
          expect(raw, {
            'kind': document ? 'document' : 'photo',
            'locator': f.native.locator,
            'mimeType': 'image/png',
            'quality': 'original',
          });
          final browser = await f.registry.media(f.ref(quality));
          expect(await browser.readAsBytes(), originalPng);
          await expectLater(
            f.session(quality).prepare(),
            throwsA(_code('quality')),
          );
          expect(await f.registry.media(f.ref(quality)), browser);
          expect(f.native.reads, hasLength(1));
        },
      );
    }

    test(
      '${document ? 'SAF' : 'photo'} permission and account changes block old consumption',
      () async {
        final f = await deviceFixture(_root, document: document);
        final granted = f.session();
        await granted.prepare();
        f.native.allowed = false;
        await expectLater(
          granted.use((_, __, ___) async => fail('revoked')),
          throwsA(_code('permission')),
        );
        f.native.allowed = true;
        final account = f.session();
        await account.prepare();
        await f.registry.invalidateAccount('device-fixture');
        await expectLater(
          account.use((_, __, ___) async => fail('stale')),
          throwsA(_code('auth_changed')),
        );
      },
    );

    test(
      '${document ? 'SAF' : 'photo'} cancellation rejects a late native result',
      () async {
        final f = await deviceFixture(_root, document: document);
        f.native.started = Completer<void>();
        f.native.release = Completer<void>();
        final session = f.session();
        final rejected = expectLater(
          session.prepare(),
          throwsA(_code('cancelled')),
        );
        await f.native.started!.future;
        final closed = session.cancel();
        f.native.release!.complete();
        await rejected;
        await closed;
        expect(await f.native.original.readAsBytes(), originalPng);
      },
    );

    test(
      '${document ? 'SAF' : 'photo'} video original stays outside image working sessions',
      () async {
        final f = await deviceFixture(
          _root,
          document: document,
          mime: 'video/mp4',
        );
        final raw = await f.resource('original');
        expect(raw['mimeType'], 'video/mp4');
        expect(raw['quality'], 'original');
        expect(() => f.session(), throwsArgumentError);
        if (!document) {
          expect((await f.resource('thumbnail'))['mimeType'], 'image/jpeg');
          expect(() => f.session('thumbnail'), throwsArgumentError);
        }
        expect(f.native.reads, isEmpty);
      },
    );
  }

  for (final mime in ['image/png', 'image/jpeg']) {
    test(
      'actual photo $mime original and JPEG thumbnail keep resolved MIME through cache and consumer',
      () async {
        final f = await deviceFixture(_root, document: false, mime: mime);
        final original = mime == 'image/png' ? originalPng : originalJpeg;
        expect(
          original.take(mime == 'image/png' ? 8 : 2),
          mime == 'image/png'
              ? [137, 80, 78, 71, 13, 10, 26, 10]
              : [0xff, 0xd8],
        );
        expect(f.work.assets.single['mimeType'], mime);
        expect((await f.resource('original'))['mimeType'], mime);
        // The byte/MIME assertion deliberately precedes input metadata checks.
        expect((await f.resource('thumbnail'))['mimeType'], 'image/jpeg');
        await f.session().use((file, input, _) async {
          expect(await file.readAsBytes(), original);
          expect(input.mimeType, mime);
          expect(
            file.path.endsWith(mime == 'image/png' ? '.png' : '.jpg'),
            isTrue,
          );
        });
        // Fixture transport selects bytes by quality, never by declared MIME.
        final cached = await f.registry.media(f.ref('thumbnail'));
        expect(await cached.readAsBytes(), thumbnailJpeg);
        expect((await cached.readAsBytes()).take(2), [0xff, 0xd8]);
        final session = f.session('thumbnail');
        final input = await session.prepare();
        expect(input.mimeType, 'image/jpeg');
        expect(input.asset.quality, 'thumbnail');
        expect((input.width, input.height), (2, 1));
        await session.use((file, supplied, _) async {
          expect(identical(input, supplied), isTrue);
          expect(supplied.mimeType, 'image/jpeg');
          expect(file.path.endsWith('.jpg'), isTrue);
          expect(await file.readAsBytes(), thumbnailJpeg);
          expect(file.path, isNot(cached.path));
          await file.writeAsBytes([7]);
        });
        expect(await cached.readAsBytes(), thumbnailJpeg);
        expect(await f.registry.media(f.ref('thumbnail')), cached);
        expect(await f.native.original.readAsBytes(), original);
        expect(f.native.reads, hasLength(2));
      },
    );
  }
  test(
    'ordinary in-flight join keeps one JPEG transport and matching cached input',
    () async {
      final f = await deviceFixture(_root, document: false);
      f.native.started = Completer<void>();
      f.native.release = Completer<void>();
      final first = f.registry.media(f.ref('thumbnail'));
      final second = f.registry.media(f.ref('thumbnail'));
      await f.native.started!.future;
      f.native.release!.complete();
      final files = await Future.wait([first, second]);
      expect(files[0], files[1]);
      expect(f.native.reads, hasLength(1));
      await f.session('thumbnail').use((file, input, _) async {
        expect(input.mimeType, 'image/jpeg');
        expect(file.path.endsWith('.jpg'), isTrue);
        expect(await file.readAsBytes(), thumbnailJpeg);
      });
      expect(f.native.reads, hasLength(1));
    },
  );

  test('joined late JPEG results cannot cross an account generation', () async {
    final f = await deviceFixture(_root, document: false);
    f.native.started = Completer<void>();
    f.native.release = Completer<void>();
    final rejected = [
      expectLater(
        f.registry.media(f.ref('thumbnail')),
        throwsA(_code('auth_changed')),
      ),
      expectLater(
        f.registry.media(f.ref('thumbnail')),
        throwsA(_code('auth_changed')),
      ),
    ];
    await f.native.started!.future;
    await f.registry.invalidateAccount('device-fixture');
    f.native.release!.complete();
    await Future.wait(rejected);
    expect(f.native.reads, hasLength(1));
    f.native.started = null;
    f.native.release = null;
    final work = await f.registry.getWork(f.work.ref);
    final session = MediaWorkSession(
      f.registry,
      work,
      asset: f.ref('thumbnail'),
      page: 0,
      purpose: MediaWorkPurpose.edit,
    );
    addTearDown(session.close);
    await session.use((file, input, _) async {
      expect(input.mimeType, 'image/jpeg');
      expect(await file.readAsBytes(), thumbnailJpeg);
    });
    expect(f.native.reads, hasLength(2));
  });

  test(
    'SAF JPEG original retains its MIME and original encoded bytes',
    () async {
      final f = await deviceFixture(_root, mime: 'image/jpeg');
      expect((await f.resource('original'))['mimeType'], 'image/jpeg');
      await f.session().use((file, input, _) async {
        expect(input.mimeType, 'image/jpeg');
        expect(await file.readAsBytes(), originalJpeg);
      });
      expect(await f.native.original.readAsBytes(), originalJpeg);
    },
  );

  for (final quality in ['original', 'thumbnail']) {
    test(
      'photo $quality selects the inspected native branch and exact asset',
      () async {
        final f = await deviceFixture(_root, document: false);
        final raw = await f.resource(quality);
        expect(raw, {
          'kind': 'photo',
          'locator': photoId,
          'mimeType': quality == 'thumbnail' ? 'image/jpeg' : 'image/png',
          'quality': quality,
        });
        final session = f.session(quality);
        final input = await session.prepare();
        expect(
          input.mimeType,
          quality == 'thumbnail' ? 'image/jpeg' : 'image/png',
        );
        expect((
          input.width,
          input.height,
        ), quality == 'thumbnail' ? (2, 1) : (4, 3));
        await session.use(
          (file, _, __) async => expect(
            await file.readAsBytes(),
            quality == 'thumbnail' ? thumbnailJpeg : originalPng,
          ),
        );
        expect(f.native.reads, hasLength(1));
        expect(
          f.native.metadataReads.every((s) => s == 'media:$photoId'),
          isTrue,
        );
      },
    );
  }

  test('SAF root context replacement rejects the prepared input', () async {
    final f = await deviceFixture(_root);
    final session = f.session();
    await session.prepare();
    await f.registry.store.save(
      f.registry.store
          .find('device-fixture')
          .copyWith(
            config: {
              'directoryUri': 'content://synthetic.documents/tree/other',
            },
          ),
    );
    await expectLater(
      session.use((_, __, ___) async => fail('wrong root')),
      throwsA(_code('auth_changed')),
    );
    expect(
      f.native.metadataReads.every((s) => s == 'documents:$documentId'),
      isTrue,
    );
  });
}
