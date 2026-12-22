import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

import 'image_search_codec_test.dart' as codec;
import 'media_work_session_test.dart' as media;

MediaWorkSession session(
  media.Fixture fixture, {
  int maxBytes = 1024 * 1024,
  int? totalBytes,
  SourceRegistry? registry,
}) {
  final result = MediaWorkSession(
    registry ?? fixture.registry,
    fixture.work,
    asset: AssetRef(fixture.work.ref, 'page-1'),
    page: 1,
    purpose: MediaWorkPurpose.imageSearch,
    maxBytes: maxBytes,
    totalBytes: totalBytes ?? maxBytes * 3,
  );
  addTearDown(result.close);
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    media.root = await Directory.systemTemp.createTemp(
      'image-search-preparation-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => media.root.path,
        );
  });
  tearDownAll(() async {
    final target = p.normalize(p.absolute(media.root.path));
    expect(
      p.isWithin(p.normalize(p.absolute(Directory.systemTemp.path)), target),
      isTrue,
    );
    expect(p.basename(target), startsWith('image-search-preparation-'));
    await Directory(target).delete(recursive: true);
  });

  test(
    'real session prepares only its working copy and cleans leases and staged files',
    () async {
      final f = await media.fixture();
      final s = session(f);
      final original = await f.platform.file.readAsBytes();
      final cache = await f.registry.prepareCache();
      final baseline = await cache.previewClear({CacheCategory.sharing});
      late String path;
      late PreparedImageSearchImage prepared;
      await s.use((file, _, _) async {
        path = file.path;
        final image = codec.quadrants()..exif.imageIfd.orientation = 6;
        await file.writeAsBytes(img.encodeJpg(image));
        prepared = await f.registry.prepareImageSearchImage(s, codec.limits());
        final encoding = await prepared.encoding;
        expect(
          (encoding.mimeType, encoding.width, encoding.height),
          ('image/png', 16, 24),
        );
        expect(prepared.bytes, await file.length());
        expect(img.decodePng(await file.readAsBytes())!.exif.isEmpty, isTrue);
        expect(await f.platform.file.readAsBytes(), original);
        expect(f.http.reads, 0);
      });
      await expectLater(prepared.encoding, throwsA(media.code('upload_grant')));
      await s.close();
      expect(await File(path).exists(), isFalse);
      final cleared = await cache.previewClear({CacheCategory.sharing});
      expect(
        (cleared.files, cleared.skipped),
        (baseline.files, baseline.skipped),
      );
      // A probe at the retired working-copy path is no longer protected by a
      // leaked copy lease. Only this test-owned temporary file is touched.
      final probe = await File(path).writeAsBytes([1]);
      cache.register(probe, CacheCategory.sharing);
      expect(
        (await cache.previewClear({CacheCategory.sharing})).files,
        baseline.files + 1,
      );
      await probe.delete();
      await cache.forget(probe);
      final leftovers = await cache.temporary
          .list()
          .where((file) => p.basename(file.path).startsWith('wowgallery-work-'))
          .toList();
      expect(leftovers, isEmpty);
      expect(await f.platform.file.readAsBytes(), original);
    },
  );

  test(
    'a receipt rejects changed bytes, replacement preparations and callback reuse',
    () async {
      final f = await media.fixture();
      final s = session(f);
      late PreparedImageSearchImage old;
      await s.use((file, _, _) async {
        await file.writeAsBytes(img.encodePng(img.Image(width: 1, height: 1)));
        old = await f.registry.prepareImageSearchImage(s, codec.limits());
        final bytes = await file.readAsBytes();
        bytes[bytes.length - 1] ^= 1;
        await file.writeAsBytes(bytes);
        await expectLater(old.encoding, throwsA(media.code('upload_grant')));
        await file.writeAsBytes(img.encodePng(codec.quadrants()));
        final next = await f.registry.prepareImageSearchImage(
          s,
          codec.limits(),
        );
        await expectLater(old.encoding, throwsA(media.code('upload_grant')));
        expect((await next.encoding).width, 24);
      });
      await s.use(
        (_, _, _) async =>
            expectLater(old.encoding, throwsA(media.code('upload_grant'))),
      );
    },
  );

  test('wrong purpose and a session outside use cannot prepare', () async {
    final f = await media.fixture();
    final s = session(f);
    await s.prepare();
    await expectLater(
      f.registry.prepareImageSearchImage(s, codec.limits()),
      throwsA(media.code('upload_grant')),
    );
    final edit = f.session();
    await edit.use(
      (_, _, _) async => expectLater(
        f.registry.prepareImageSearchImage(edit, codec.limits()),
        throwsA(media.code('upload_grant')),
      ),
    );
  });

  test(
    'concurrent preparation and upload cannot mutate the same input',
    () async {
      final f = await media.fixture();
      final s = session(f);
      await s.use((file, _, _) async {
        await file.writeAsBytes(img.encodePng(img.Image(width: 1, height: 1)));
        final first = f.registry.prepareImageSearchImage(s, codec.limits());
        await expectLater(
          f.registry.prepareImageSearchImage(s, codec.limits()),
          throwsA(media.code('image_search_busy')),
        );
        await expectLater(
          f.registry.searchPreparedImage(
            'unused',
            s,
            encoding: (mimeType: 'image/png', width: 1, height: 1),
          ),
          throwsA(media.code('image_search_busy')),
        );
        expect((await (await first).encoding).width, 1);
      });
    },
  );

  for (final change in ['cancel', 'route', 'account', 'config', 'dispose']) {
    test(
      '$change during preparation discards output and releases the working copy',
      () async {
        final f = await media.fixture();
        final s = session(f);
        final cancel = PluginCancellation();
        Future<void>? closing;
        late String path;
        final consuming = s.use((file, _, _) async {
          path = file.path;
          await file.writeAsBytes(img.encodePng(codec.quadrants()));
          final preparing = f.registry.prepareImageSearchImage(
            s,
            codec.limits(),
            cancellation: cancel,
          );
          unawaited(
            preparing.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
          );
          switch (change) {
            case 'cancel':
              cancel.cancel();
            case 'route':
              closing = s.close();
            case 'account':
              await f.registry.invalidateAccount('one');
            case 'config':
              await f.registry.store.save(
                f.registry.store
                    .find('one')
                    .copyWith(config: {'changed': true}),
              );
            case 'dispose':
              closing = f.registry.disposeCache();
          }
          await preparing;
        });
        await expectLater(
          consuming,
          throwsA(
            media.code(
              const {'account', 'config'}.contains(change)
                  ? 'auth_changed'
                  : 'cancelled',
            ),
          ),
        );
        await closing;
        await s.close();
        expect(await File(path).exists(), isFalse);
        expect(await f.platform.file.readAsBytes(), media.png);
      },
    );
  }

  for (final change in ['cancel', 'route', 'dispose']) {
    test(
      '$change after CPU worker starts waits for its exit before releasing the input',
      () async {
        final f = await media.fixture();
        final cancel = PluginCancellation();
        final activity = <bool>[];
        late final MediaWorkSession input;
        Future<void>? closing;
        late final SourceRegistry registry;
        registry = SourceRegistry(
          f.registry.store,
          f.registry.packages,
          f.registry.bridge,
          f.platform,
          useHostPersistence: false,
          imagePreparationActivity: (running) {
            activity.add(running);
            if (!running) return;
            switch (change) {
              case 'cancel':
                cancel.cancel();
              case 'route':
                closing = input.close();
              case 'dispose':
                closing = registry.disposeCache();
            }
          },
        );
        addTearDown(registry.disposeCache);
        input = session(f, registry: registry);
        late String path;
        await expectLater(
          input.use((file, _, _) async {
            path = file.path;
            await file.writeAsBytes(
              img.encodePng(img.Image(width: 1024, height: 1024)),
            );
            await registry.prepareImageSearchImage(
              input,
              codec.limits(),
              cancellation: cancel,
            );
          }),
          throwsA(media.code('cancelled')),
        );
        await closing;
        expect(activity, [true, false]);
        expect(await File(path).exists(), isFalse);
        expect(await f.platform.file.readAsBytes(), media.png);
      },
    );
  }

  test('a revoked native input grant fails before decoding', () async {
    final f = await media.fixture();
    final s = session(f);
    await expectLater(
      s.use((_, _, _) async {
        f.platform.allowed = false;
        await f.registry.prepareImageSearchImage(s, codec.limits());
      }),
      throwsA(media.code('input_permission')),
    );
  });

  test(
    'native permission revoked while decoding prevents staging and publication',
    () async {
      final f = await media.fixture();
      final activity = <bool>[];
      final registry = SourceRegistry(
        f.registry.store,
        f.registry.packages,
        f.registry.bridge,
        f.platform,
        useHostPersistence: false,
        imagePreparationActivity: (running) {
          activity.add(running);
          if (running) f.platform.allowed = false;
        },
      );
      addTearDown(registry.disposeCache);
      final input = session(f, registry: registry);
      late String path;
      await expectLater(
        input.use((file, _, _) async {
          path = file.path;
          await file.writeAsBytes(img.encodePng(codec.quadrants()));
          await registry.prepareImageSearchImage(input, codec.limits());
        }),
        throwsA(media.code('input_permission')),
      );
      expect(activity, [true, false]);
      expect(await File(path).exists(), isFalse);
      expect(await f.platform.file.readAsBytes(), media.png);
    },
  );

  test(
    'input encoded limit is checked before reading a sparse oversized copy',
    () async {
      final f = await media.fixture();
      final s = session(f, maxBytes: 40 * 1024 * 1024);
      await expectLater(
        s.use((file, _, _) async {
          final handle = await file.open(mode: FileMode.append);
          try {
            await handle.truncate(32 * 1024 * 1024 + 1);
          } finally {
            await handle.close();
          }
          await f.registry.prepareImageSearchImage(s, codec.limits());
        }),
        throwsA(media.code('space')),
      );
    },
  );

  test(
    'failed decode and insufficient staging budget leave no prepared result',
    () async {
      final f = await media.fixture();
      final bad = session(f);
      await expectLater(
        bad.use((file, _, _) async {
          await file.writeAsBytes([1, 2, 3]);
          await f.registry.prepareImageSearchImage(bad, codec.limits());
        }),
        throwsA(media.code('unsupported')),
      );
      final input = img.encodePng(codec.quadrants());
      final tight = session(
        f,
        maxBytes: input.length,
        totalBytes: input.length,
      );
      await expectLater(
        tight.use((file, _, _) async {
          await file.writeAsBytes(input);
          // The source plus a separately staged output must both fit the budget.
          await f.registry.prepareImageSearchImage(tight, codec.limits());
        }),
        throwsA(media.code('space')),
      );
    },
  );
}
