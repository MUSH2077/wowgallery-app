import 'dart:io';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'media_work_session_test.dart' as media;
import 'image_search_codec_test.dart' as codec;

class _PickerCacheRegistry extends SourceRegistry {
  _PickerCacheRegistry(SourceRegistry source, this.cache)
    : super(
        source.store,
        source.packages,
        source.bridge,
        source.platform,
        useHostPersistence: false,
      );
  final HostCacheManager cache;
  @override
  Future<HostCacheManager> prepareCache() async => cache;
}

class _RegisteringCache extends HostCacheManager {
  _RegisteringCache(super.temporary);
  void Function(File)? onRegistered;
  @override
  void register(File file, CacheCategory category, {String? instanceId}) {
    super.register(file, category, instanceId: instanceId);
    onRegistered?.call(file);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUpAll(() async {
    root = media.root = await Directory.systemTemp.createTemp(
      'image-search-picker-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
  });
  tearDownAll(() async {
    expect(
      root.absolute.path.startsWith(Directory.systemTemp.absolute.path),
      isTrue,
    );
    expect(
      root.path.split(Platform.pathSeparator).last,
      startsWith('image-search-picker-'),
    );
    await root.delete(recursive: true);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(sourcePlatformChannel, null);
  });
  test('cancelled system selection creates no image input', () async {
    final f = await media.fixture();
    addTearDown(f.registry.disposeCache);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(sourcePlatformChannel, (call) async {
          expect(call.method, 'chooseImageSearchInput');
          return null;
        });
    expect(await f.registry.pickImageSearchInput(), isNull);
    expect(f.platform.reads, 0);
  });
  for (final canonicalReply in [false, true]) {
    test(
      'system cache alias preserves input and lease (canonical=$canonicalReply)',
      () async {
        final f = await media.fixture();
        addTearDown(f.registry.disposeCache);
        final original = await f.platform.file.readAsBytes();
        final real = await root.createTemp('picker-real-');
        final alias = Link(p.join(root.path, 'picker-cache-alias'));
        await alias.create(real.path);
        addTearDown(alias.delete);
        final cache = HostCacheManager(Directory(alias.path));
        final registry = _PickerCacheRegistry(f.registry, cache);
        addTearDown(registry.disposeCache);
        final imageBytes = img.encodePng(codec.quadrants());
        final picked = await File(
          p.join(alias.path, 'wowgallery-work-${'c' * 32}.image'),
        ).writeAsBytes(imageBytes);
        expect(await picked.resolveSymbolicLinks(), isNot(picked.path));
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              sourcePlatformChannel,
              (_) async => {
                'path': canonicalReply
                    ? await picked.resolveSymbolicLinks()
                    : picked.path,
                'mimeType': 'image/png',
                'bytes': imageBytes.length,
              },
            );
        final receipt = (await registry.pickImageSearchInput())!;
        final input = MediaWorkSession.selectedImage(registry, receipt);
        try {
          expect(
            (await cache.previewClear({CacheCategory.sharing})).skipped,
            1,
          );
          if (!canonicalReply) {
            // The selected copy plus a 32 MiB consumer reservation exactly
            // fills the fixed 72 MiB budget; do not count its copy again.
            final orphan = File(
              p.join(real.path, 'wowgallery-work-${'9' * 32}.bin'),
            );
            final handle = await orphan.open(mode: FileMode.write);
            try {
              await handle.truncate(40 * 1024 * 1024 - imageBytes.length);
            } finally {
              await handle.close();
            }
            addTearDown(orphan.delete);
          }
          await input.use((copy, metadata, _) async {
            expect(await copy.readAsBytes(), imageBytes);
            expect(metadata.quality, 'selected');
            final prepared = await registry.prepareImageSearchImage(
              input,
              codec.limits(),
            );
            final encoding = await prepared.encoding;
            expect(
              (encoding.mimeType, encoding.width, encoding.height),
              ('image/png', 24, 16),
            );
          });
        } finally {
          await input.close();
        }
        expect(await picked.exists(), isFalse);
        expect((await cache.previewClear({CacheCategory.sharing})).skipped, 0);
        expect(await f.platform.file.readAsBytes(), original);
        expect(f.platform.reads, 0);
      },
    );
  }
  test(
    'changing the cache alias revokes input without deleting its new target',
    () async {
      final f = await media.fixture();
      addTearDown(f.registry.disposeCache);
      final real = await root.createTemp('picker-pinned-');
      final alias = Link(p.join(root.path, 'picker-revalidation-alias'));
      await alias.create(real.path);
      addTearDown(alias.delete);
      final registry = _PickerCacheRegistry(
        f.registry,
        HostCacheManager(Directory(alias.path)),
      );
      addTearDown(registry.disposeCache);
      final name = 'wowgallery-work-${'f' * 32}.image';
      final picked = await File(
        p.join(alias.path, name),
      ).writeAsBytes(media.png);
      final pinned = File(await picked.resolveSymbolicLinks());
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            sourcePlatformChannel,
            (_) async => {
              'path': picked.path,
              'mimeType': 'image/png',
              'bytes': media.png.length,
            },
          );
      final receipt = (await registry.pickImageSearchInput())!;
      final input = MediaWorkSession.selectedImage(registry, receipt);
      late File derived;
      await input.use((copy, _, _) async {
        derived = File(await copy.resolveSymbolicLinks());
        expect(await derived.readAsBytes(), media.png);
      });
      final foreign = await root.createTemp('picker-retarget-');
      final keep = await File(
        p.join(foreign.path, name),
      ).writeAsBytes(media.png);
      final keepDerived = await File(
        p.join(foreign.path, p.basename(derived.path)),
      ).writeAsBytes(media.png);
      await alias.delete();
      await alias.create(foreign.path);
      try {
        await expectLater(
          input.revalidate(),
          throwsA(media.code('input_permission')),
        );
      } finally {
        await input.close();
      }
      expect(await pinned.exists(), isFalse);
      expect(await keep.readAsBytes(), media.png);
      expect(await keepDerived.exists(), isTrue);
      expect(await keepDerived.readAsBytes(), media.png);
      expect(await derived.exists(), isFalse);
    },
  );
  test(
    'encoding stage cleanup stays pinned after cache alias changes',
    () async {
      final f = await media.fixture();
      addTearDown(f.registry.disposeCache);
      final real = await root.createTemp('picker-stage-');
      final foreign = await root.createTemp('picker-stage-foreign-');
      final alias = Link(p.join(root.path, 'picker-stage-alias'));
      await alias.create(real.path);
      addTearDown(alias.delete);
      final cache = _RegisteringCache(Directory(alias.path));
      final registry = _PickerCacheRegistry(f.registry, cache);
      addTearDown(registry.disposeCache);
      final name = 'wowgallery-work-${'8' * 32}.image';
      final imageBytes = img.encodePng(codec.quadrants());
      final picked = await File(
        p.join(alias.path, name),
      ).writeAsBytes(imageBytes);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            sourcePlatformChannel,
            (_) async => {
              'path': picked.path,
              'mimeType': 'image/png',
              'bytes': imageBytes.length,
            },
          );
      final input = MediaWorkSession.selectedImage(
        registry,
        (await registry.pickImageSearchInput())!,
      );
      late File pinnedStage, keepStage;
      try {
        await expectLater(
          input.use((_, _, _) async {
            cache.onRegistered = (file) {
              cache.onRegistered = null;
              pinnedStage = File(file.resolveSymbolicLinksSync());
              alias.deleteSync();
              alias.createSync(foreign.path);
              File(p.join(foreign.path, name)).writeAsBytesSync(imageBytes);
              keepStage = File(p.join(foreign.path, p.basename(file.path)))
                ..writeAsBytesSync([7, 6, 5]);
            };
            await registry.prepareImageSearchImage(input, codec.limits());
          }),
          throwsA(media.code('input_permission')),
        );
      } finally {
        await input.close();
      }
      expect(await keepStage.exists(), isTrue);
      expect(await keepStage.readAsBytes(), [7, 6, 5]);
      expect(await pinnedStage.exists(), isFalse);
    },
  );
  test('outside file and leaf link are not admitted or deleted', () async {
    final f = await media.fixture();
    addTearDown(f.registry.disposeCache);
    final cache = await f.registry.prepareCache();
    final foreign = await root.createTemp('picker-foreign-');
    final original = await File(
      p.join(foreign.path, 'wowgallery-work-${'d' * 32}.image'),
    ).writeAsBytes(media.png);
    final link = Link(
      p.join(cache.temporary.path, 'wowgallery-work-${'e' * 32}.image'),
    );
    await link.create(original.path);
    addTearDown(link.delete);
    for (final path in [original.path, link.path]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            sourcePlatformChannel,
            (_) async => {
              'path': path,
              'mimeType': 'image/png',
              'bytes': media.png.length,
            },
          );
      await expectLater(
        f.registry.pickImageSearchInput(),
        throwsA(isA<FormatException>()),
      );
      expect(await original.readAsBytes(), media.png);
      expect(
        await FileSystemEntity.type(link.path, followLinks: false),
        FileSystemEntityType.link,
      );
    }
  });
  test(
    'registry close cancels and settles its own in-flight chooser before cache cleanup',
    () async {
      final f = await media.fixture();
      addTearDown(f.registry.disposeCache);
      final cache = await f.registry.prepareCache();
      final picked = await File(
        '${cache.temporary.path}/wowgallery-work-${'b' * 32}.image',
      ).writeAsBytes(media.png);
      final entered = Completer<void>(), cancelled = Completer<void>();
      final response = Completer<Map<String, Object>>();
      String? requestId;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(sourcePlatformChannel, (call) async {
            if (call.method == 'chooseImageSearchInput') {
              requestId = (call.arguments as Map?)?['requestId'] as String?;
              entered.complete();
              return response.future;
            }
            expect(call.method, 'cancelImageSearchInput');
            expect((call.arguments as Map)['requestId'], requestId);
            cancelled.complete();
            return null;
          });
      final choosing = f.registry.pickImageSearchInput();
      await entered.future;
      var closed = false;
      final closing = f.registry.disposeCache().then((_) {
        closed = true;
      });
      try {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(closed, isFalse);
        expect(cancelled.isCompleted, isTrue);
      } finally {
        response.complete({
          'path': picked.path,
          'mimeType': 'image/png',
          'bytes': media.png.length,
        });
        await expectLater(choosing, throwsA(anything));
        await closing;
      }
      expect(await picked.exists(), isFalse);
    },
  );
  test(
    'system selection owns only its temporary copy and survives unrelated account changes',
    () async {
      final f = await media.fixture();
      addTearDown(f.registry.disposeCache);
      final original = await f.platform.file.readAsBytes();
      final cache = await f.registry.prepareCache();
      final picked = await File(
        '${cache.temporary.path}/wowgallery-work-${'a' * 32}.image',
      ).writeAsBytes(media.png);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            sourcePlatformChannel,
            (_) async => {
              'path': picked.path,
              'mimeType': 'image/png',
              'bytes': media.png.length,
            },
          );
      final receipt = (await f.registry.pickImageSearchInput())!;
      final input = MediaWorkSession.selectedImage(f.registry, receipt);
      try {
        await input.use((copy, metadata, _) async {
          expect(metadata.quality, 'selected');
          expect(metadata.width, 1);
          expect(copy.path, isNot(picked.path));
          await f.registry.invalidateAccount(
            'one',
            revokeFavoriteCovers: false,
          );
          await input.revalidate();
          expect(await copy.readAsBytes(), media.png);
          expect(f.platform.reads, 0);
        });
      } finally {
        await input.close();
      }
      expect(await picked.exists(), isFalse);
      expect(await f.platform.file.readAsBytes(), original);
    },
  );
  test(
    'a path outside the narrowly owned picker filenames is never accepted or deleted',
    () async {
      final f = await media.fixture();
      addTearDown(f.registry.disposeCache);
      final original = await f.platform.file.readAsBytes();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            sourcePlatformChannel,
            (_) async => {
              'path': f.platform.file.path,
              'mimeType': 'image/png',
              'bytes': original.length,
            },
          );
      await expectLater(
        f.registry.pickImageSearchInput(),
        throwsA(isA<FormatException>()),
      );
      expect(await f.platform.file.readAsBytes(), original);
    },
  );
}
