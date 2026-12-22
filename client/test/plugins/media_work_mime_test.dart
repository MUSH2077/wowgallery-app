import 'dart:io';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'device_work_media_quality_test.dart' as device;
import 'media_work_session_test.dart' as work;

class JpegTransport implements HttpClientAdapter {
  int reads = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    reads++;
    return ResponseBody.fromBytes(
      device.originalJpeg,
      200,
      headers: {
        'content-type': ['image/jpeg'],
        'content-length': ['${device.originalJpeg.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class PausedExistsFile implements File {
  PausedExistsFile(this.file);
  final File file;
  final started = Completer<void>(), release = Completer<void>();
  @override
  String get path => file.path;
  @override
  Future<bool> exists() async {
    if (!started.isCompleted) started.complete();
    await release.future;
    return file.exists();
  }

  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    work.root = await Directory.systemTemp.createTemp('working-mime-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => work.root.path,
        );
  });
  tearDownAll(() => work.root.delete(recursive: true));

  for (final mime in ['video/mp4', 'video/webm']) {
    test(
      'decodable image bytes with $mime declaration create only a controlled bin copy',
      () async {
        final f = await work.fixture(
          rawResource: {
            'kind': 'document',
            'locator': 'synthetic-read-only',
            'quality': 'original',
            'mimeType': mime,
          },
        );
        // The work remains an image and these are valid image bytes, not a video.
        // The mismatch exercises suffix selection without adding video support.
        await f.platform.file.writeAsBytes(device.originalPng);
        final session = f.session();
        final input = await session.prepare();
        expect(input.mimeType, mime);
        expect((input.width, input.height), (4, 3));
        await session.use((file, supplied, _) async {
          expect(supplied.mimeType, mime);
          expect(file.path.endsWith('.bin'), isTrue);
          expect(await file.readAsBytes(), device.originalPng);
        });
        final cache = await f.registry.prepareCache();
        final files = await cache.temporary.list().toList();
        expect(
          files.where((f) => RegExp(r'\.(mp4|webm|zip)$').hasMatch(f.path)),
          isEmpty,
        );
      },
    );
  }

  test(
    'zip declaration is still rejected before creating any working copy',
    () async {
      final f = await work.fixture(
        rawResource: {
          'kind': 'document',
          'locator': 'synthetic-read-only',
          'quality': 'original',
          'mimeType': 'application/zip',
        },
      );
      await f.platform.file.writeAsBytes(device.originalPng);
      await expectLater(
        f.session().prepare(),
        throwsA(work.code('unsupported')),
      );
      expect(f.platform.reads, 0);
      final cache = await f.registry.prepareCache();
      expect(
        (await cache.temporary.list().toList()).where(
          (f) => f.path.endsWith('.zip'),
        ),
        isEmpty,
      );
    },
  );

  for (final warm in [false, true]) {
    test(
      'undeclared MIME stays unknown for working input (cached=$warm)',
      () async {
        final f = await work.fixture(
          rawResource: {
            'kind': 'document',
            'locator': 'synthetic-read-only',
            'quality': 'original',
          },
        );
        await f.platform.file.writeAsBytes(device.originalPng);
        if (warm) await f.registry.media(AssetRef(f.work.ref, 'page-1'));
        await f.session().use((file, input, _) async {
          expect(input.mimeType, isNull);
          expect(file.path.endsWith('.bin'), isTrue);
          expect(await file.readAsBytes(), device.originalPng);
        });
        expect(f.platform.reads, 1);
      },
    );
  }

  test(
    'cache hit keeps file and MIME paired across same-key fresh replacement',
    () async {
      final f = await work.fixture(actualQuality: 'original');
      await f.platform.file.writeAsBytes(device.originalPng);
      final paused = PausedExistsFile(f.platform.file);
      f.platform.returnedFile = (_) => paused;
      final ref = AssetRef(f.work.ref, 'page-1');
      await f.registry.media(ref);
      final mimes = <String?>[];
      final old = f.registry.mediaForWorkSession(
        f.work,
        ref,
        cancellation: CancelToken(),
        onMimeType: mimes.add,
      );
      await paused.started.future;
      final jpeg = await File(
        '${work.root.path}/replacement.jpg',
      ).writeAsBytes(device.originalJpeg);
      f.platform.returnedFile = (_) => jpeg;
      f.registry.nextResource = {
        'kind': 'document',
        'locator': 'synthetic-read-only',
        'quality': 'original',
        'mimeType': 'image/jpeg',
      };
      await f.registry.media(ref, fresh: true);
      paused.release.complete();
      final file = await old;
      expect(await file.readAsBytes(), device.originalPng);
      expect(mimes, ['image/png']);
      final current = <String?>[];
      expect(
        await f.registry.mediaForWorkSession(
          f.work,
          ref,
          cancellation: CancelToken(),
          onMimeType: current.add,
        ),
        jpeg,
      );
      expect(current, ['image/jpeg']);
    },
  );

  for (final declared in [false, true]) {
    test(
      'HTTP descriptor reuse preserves MIME proof (declared=$declared)',
      () async {
        final raw = <String, dynamic>{
          'kind': 'http',
          'locator': 'https://images.example/image?signature=synthetic',
          'quality': 'original',
          if (declared) 'mimeType': 'image/jpeg',
        };
        final f = await work.fixture(kind: 'http', rawResource: raw);
        final transport = JpegTransport();
        f.registry.bridge.http.httpClientAdapter = transport;
        final cached = await f.registry.media(
          AssetRef(f.work.ref, 'page-1', quality: 'medium'),
        );
        expect(await cached.readAsBytes(), device.originalJpeg);
        f.registry.nextResource = {...raw, 'mimeType': 'image/jpeg'};
        await f.session().use((file, input, _) async {
          expect(input.mimeType, 'image/jpeg');
          expect(file.path.endsWith('.jpg'), isTrue);
          expect(await file.readAsBytes(), device.originalJpeg);
        });
        // A defaulted SDK MIME cannot certify a new explicit declaration.
        // Identical explicit proofs still reuse one authorized transport.
        expect(transport.reads, declared ? 1 : 2);
      },
    );
  }

  for (final extension in ['image', 'jpg', 'png', 'bin']) {
    test(
      'orphan .$extension is discovered without deleting its active lease',
      () async {
        final cache = HostCacheManager(await work.root.createTemp('orphan-'));
        final orphan = await File(
          '${cache.temporary.path}/wowgallery-work-${'a' * 32}.$extension',
        ).writeAsBytes(device.originalPng);
        final unrelated = await File(
          '${cache.temporary.path}/other.$extension',
        ).writeAsBytes(device.originalPng);
        final lease = cache.retain(orphan);
        expect((await cache.clear({CacheCategory.sharing})).skipped, 1);
        lease.release();
        expect((await cache.clear({CacheCategory.sharing})).deletedFiles, 1);
        expect(await unrelated.exists(), isTrue);
      },
    );
  }

  for (final extension in ['image', 'jpg', 'png', 'bin']) {
    test(
      'orphan .$extension still consumes the shared working budget',
      () async {
        final f = await work.fixture();
        await f.platform.file.writeAsBytes(device.originalPng);
        final cache = await f.registry.prepareCache();
        final orphan = await File(
          '${cache.temporary.path}/wowgallery-work-${'b' * 32}.$extension',
        ).writeAsBytes(device.originalPng);
        try {
          await expectLater(
            f.session(totalBytes: device.originalPng.length).prepare(),
            throwsA(work.code('space')),
          );
        } finally {
          await orphan.delete();
        }
      },
    );
  }
}
