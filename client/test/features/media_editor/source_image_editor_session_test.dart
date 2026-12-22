import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:share_plus/share_plus.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/features/media_editor/editor_image_policy.dart';
import 'package:wowgallery/features/media_editor/source_image_editor_session.dart';

import '../../plugins/media_work_session_test.dart' as support;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('wowgallery/editor-test');
  // Match MainActivity's actual split: source_platform does not save media.
  const nativeStorage = MethodChannel('io.wowgallery.wowgallery/local_storage');
  const nativeSource = MethodChannel(
    'io.wowgallery.wowgallery/source_platform',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(() async {
    support.root = await Directory.systemTemp.createTemp(
      'editor-session-tests-',
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => support.root.path,
    );
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(nativeStorage, null);
    messenger.setMockMethodCallHandler(nativeSource, null);
  });
  tearDownAll(() async {
    if (await support.root.exists()) await support.root.delete(recursive: true);
  });

  Future<(support.Fixture, SourceImageEditorSession, Uint8List)> prepared({
    Future<ShareResult> Function(ShareParams)? share,
    bool defaultChannel = false,
  }) async {
    final f = await support.fixture(
      actualQuality: 'original',
      category: 'library',
      permissions: ['documents'],
    );
    final raster = image.Image(width: 8, height: 4, numChannels: 4);
    image.fill(raster, color: image.ColorRgba8(240, 20, 30, 255));
    final valid = Uint8List.fromList(image.encodePng(raster));
    // Do not reuse the historical fixture's invalid 1x1 compressed constant.
    await f.platform.file.writeAsBytes(valid);
    final editor = defaultChannel
        ? SourceImageEditorSession(f.registry, f.work, 1, share: share)
        : SourceImageEditorSession(
            f.registry,
            f.work,
            1,
            channel: channel,
            share: share,
          );
    addTearDown(editor.close);
    final input = await editor.prepare();
    await editor.acceptRendered(input.bytes);
    return (f, editor, valid);
  }

  for (final kind in ['document', 'photo']) {
    test('ICC $kind input edits and exports through guarded session', () async {
      final original = await File(
        'test/fixtures/icc/scRGB-v2.png',
      ).readAsBytes();
      final f = await support.fixture(
        kind: kind,
        category: 'library',
        permissions: [kind == 'document' ? 'documents' : 'media', 'http'],
        actualQuality: 'original',
      );
      await f.platform.file.writeAsBytes(original);
      final editor = SourceImageEditorSession(
        f.registry,
        f.work,
        1,
        channel: channel,
      );
      addTearDown(editor.close);
      final working = await editor.prepare();
      final edited = image.decodePng(working.bytes)!;
      expect(edited.getPixel(16, 16).r, closeTo(188, 1));
      image.fillRect(
        edited,
        x1: 0,
        y1: 0,
        x2: 7,
        y2: 7,
        color: image.ColorRgb8(240, 20, 10),
      );
      await editor.acceptRendered(Uint8List.fromList(image.encodePng(edited)));
      final writes = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'saveMedia') {
          final args = call.arguments as Map;
          final output = File(args['path'] as String);
          expect(output.path, isNot(f.platform.file.path));
          final decoded = image.decodeImage(await output.readAsBytes())!;
          expect(decoded.getPixel(48, 16).r, closeTo(208, 3));
          expect(decoded.getPixel(3, 3).r, closeTo(240, 8));
          writes.add(args['mimeType'] as String);
          await output.delete();
          return 'content://media/external/images/media/${200 + writes.length}';
        }
        return null;
      });
      for (final format in EditorOutputFormat.values) {
        await editor.save(format);
      }
      expect(writes, ['image/png', 'image/jpeg']);
      expect(await f.platform.file.readAsBytes(), original);
      f.platform.allowed = false;
      await expectLater(
        editor.outputFor(EditorOutputFormat.png),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(writes, hasLength(2));
      expect(await f.platform.file.readAsBytes(), original);
    });
  }

  for (final (category, permissions, kind) in [
    ('online', ['http'], 'http'),
    ('online', ['media'], 'photo'),
    ('online', ['documents'], 'document'),
    ('selfhost', ['http'], 'http'),
    ('library', ['http'], 'http'),
  ]) {
    test(
      '$category $permissions editor input is rejected before original resolution',
      () async {
        final f = await support.fixture(
          kind: kind,
          category: category,
          permissions: permissions,
          actualQuality: 'original',
        );
        final editor = SourceImageEditorSession(
          f.registry,
          f.work,
          1,
          channel: channel,
        );
        addTearDown(editor.close);
        await expectLater(
          editor.inspect(),
          throwsA(
            isA<PluginExecutionException>()
                .having((error) => error.code, 'code', 'unsupported')
                .having(
                  (error) => error.messageKey,
                  'localized generic unsupported key',
                  'rTargetSourceDoesNotSupportThisAction316',
                ),
          ),
        );
        expect(f.registry.resolutions, 0);
        expect(f.platform.reads, 0);
        expect(f.http.reads, 0);
      },
    );
  }

  for (final warm in [false, true]) {
    test(
      'native library rejects ${warm ? "warm cached" : "fresh resolved"} HTTP before editor reads',
      () async {
        final f = await support.fixture(
          kind: 'http',
          category: 'library',
          permissions: ['http', 'media'],
          actualQuality: 'original',
        );
        final bytes = Uint8List.fromList(
          image.encodePng(image.Image(width: 8, height: 4, numChannels: 4)),
        );
        f.http.responseBytes = bytes;
        File? cached;
        if (warm) {
          cached = await f.registry.mediaForWork(
            f.work,
            AssetRef(f.work.ref, 'page-1', quality: 'original'),
          );
          expect(f.http.reads, 1, reason: 'One authorized browsing warmup GET');
        }
        final readsBefore = f.http.reads;
        var writes = 0;
        messenger.setMockMethodCallHandler(channel, (_) async {
          writes++;
          return null;
        });
        final editor = SourceImageEditorSession(
          f.registry,
          f.work,
          1,
          channel: channel,
        );
        addTearDown(editor.close);
        await expectLater(
          editor.prepare(),
          throwsA(support.code('unsupported')),
        );
        expect(
          f.http.reads,
          readsBefore,
          reason: 'No editor media GET, including warm cache',
        );
        expect(f.platform.reads, 0);
        expect(editor.prepared, isNull);
        expect(writes, 0);
        if (cached != null) {
          expect(
            await cached.readAsBytes(),
            bytes,
            reason: 'Rejected editor preserves browsing cache',
          );
        }
      },
    );
  }

  test(
    'accepted detail HTTP is rejected before fetching or making editor output',
    () async {
      final f = await support.fixture(
        kind: 'http',
        category: 'library',
        permissions: ['http', 'media'],
        actualQuality: 'original',
        detailResource: {
          'kind': 'http',
          'locator': 'https://images.example/detail?signature=synthetic',
          'quality': 'original',
          'mimeType': 'image/png',
        },
      );
      final editor = SourceImageEditorSession(
        f.registry,
        f.work,
        1,
        channel: channel,
      );
      addTearDown(editor.close);
      await expectLater(editor.prepare(), throwsA(support.code('unsupported')));
      expect(
        f.registry.resolutions,
        0,
        reason: 'Accepted detail used in the same guarded acquisition',
      );
      expect(f.http.reads, 0);
      expect(f.platform.reads, 0);
      expect(editor.prepared, isNull);
    },
  );

  test(
    'export reauthorization rejects a cache replaced by HTTP and preserves it',
    () async {
      final f = await support.fixture(
        category: 'library',
        permissions: ['documents', 'http'],
        actualQuality: 'original',
      );
      final bytes = Uint8List.fromList(
        image.encodePng(image.Image(width: 8, height: 4, numChannels: 4)),
      );
      await f.platform.file.writeAsBytes(bytes);
      f.http.responseBytes = bytes;
      final editor = SourceImageEditorSession(
        f.registry,
        f.work,
        1,
        channel: channel,
      );
      addTearDown(editor.close);
      final input = await editor.prepare();
      await editor.acceptRendered(input.bytes);
      f.registry.nextResource = {
        'kind': 'http',
        'locator': 'https://images.example/replacement?signature=synthetic',
        'quality': 'original',
        'mimeType': 'image/png',
      };
      final cached = await f.registry.media(
        AssetRef(f.work.ref, 'page-1', quality: 'original'),
        fresh: true,
      );
      expect(
        f.http.reads,
        1,
        reason: 'Separate authorized browsing replacement GET',
      );
      var writes = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        writes++;
        return null;
      });
      await expectLater(
        editor.save(EditorOutputFormat.png),
        throwsA(support.code('unsupported')),
      );
      expect(
        f.http.reads,
        1,
        reason: 'Editor reauthorization performs no additional HTTP fetch',
      );
      expect(writes, 0);
      expect(await cached.readAsBytes(), bytes);
      expect(await f.platform.file.readAsBytes(), bytes);
    },
  );

  test('default export uses the native storage contract and rollback', () async {
    final (f, editor, original) = await prepared(defaultChannel: true);
    final sourceCalls = <String>[];
    final storageCalls = <String>[];
    final jobs = <String>[];
    var failStorage = true;
    messenger.setMockMethodCallHandler(nativeSource, (call) async {
      sourceCalls.add(call.method);
      throw MissingPluginException('Source platform has no media writer');
    });
    messenger.setMockMethodCallHandler(nativeStorage, (call) async {
      storageCalls.add(call.method);
      final args = Map<String, dynamic>.from(call.arguments as Map);
      jobs.add(args['id'] as String);
      if (call.method == 'saveMedia') {
        expect(
          args.keys,
          unorderedEquals(['id', 'path', 'displayName', 'mimeType']),
        );
        final output = File(args['path'] as String);
        expect(output.path, isNot(f.platform.file.path));
        expect(args['displayName'], 'WowGallery_Edit_${args['id']}');
        expect(args['mimeType'], 'image/png');
        expect(image.decodePng(await output.readAsBytes())!.width, 8);
        if (failStorage) throw PlatformException(code: 'storage_full');
        await output.delete();
        return 'content://media/external/images/media/127';
      }
      expect(call.method, anyOf('cancelMediaSave', 'finishMediaSave'));
      return null;
    });
    Object? failure;
    try {
      await editor.save(EditorOutputFormat.png);
    } catch (error) {
      failure = error;
    }
    expect(
      sourceCalls,
      isEmpty,
      reason: failure is EditorExportFailure
          ? 'Original=${failure.original.runtimeType}; '
                'cleanup=${failure.cleanup.map((e) => e.runtimeType).toList()}; '
                'resultMayExist=${failure.resultMayExist}'
          : 'Default export must use the native storage namespace',
    );
    expect(
      failure,
      isA<PlatformException>().having((e) => e.code, 'code', 'storage_full'),
    );
    expect(storageCalls, ['saveMedia', 'cancelMediaSave', 'finishMediaSave']);
    expect(jobs.take(3).toSet(), hasLength(1));
    expect(editor.closed, isFalse);
    failStorage = false;
    expect(
      (await editor.save(EditorOutputFormat.png)).uri.pathSegments.last,
      '127',
    );
    expect(storageCalls, [
      'saveMedia',
      'cancelMediaSave',
      'finishMediaSave',
      'saveMedia',
      'finishMediaSave',
    ]);
    expect(jobs.skip(3).toSet(), hasLength(1));
    expect(jobs[3], isNot(jobs[0]));
    expect(sourceCalls, isEmpty);
    expect(await f.platform.file.readAsBytes(), original);
  });

  test(
    'native save consumes only a derivative and retains exact source/cache',
    () async {
      final (f, editor, original) = await prepared();
      final source = await f.registry.mediaForWork(
        f.work,
        AssetRef(f.work.ref, 'page-1', quality: 'original'),
      );
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'saveMedia') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final output = File(args['path'] as String);
          expect(output.path, isNot(source.path));
          expect(output.path, isNot(f.platform.file.path));
          expect(args['mimeType'], 'image/png');
          expect(image.decodePng(await output.readAsBytes())!.width, 8);
          await output
              .delete(); // Matches successful MediaSaveWriter consumption.
          return 'content://media/external/images/media/123';
        }
        return null;
      });
      expect(
        (await editor.save(EditorOutputFormat.png)).uri.pathSegments.last,
        '123',
      );
      expect(calls, ['saveMedia', 'finishMediaSave']);
      expect(await source.readAsBytes(), original);
      expect(await f.platform.file.readAsBytes(), original);
      await editor.close();
      expect(await source.readAsBytes(), original);
      expect(await f.platform.file.readAsBytes(), original);
    },
  );

  test(
    'storage failure rolls back and preserves an authorized edit for retry',
    () async {
      final (f, editor, original) = await prepared();
      var attempts = 0;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'saveMedia') {
          if (++attempts == 1) throw PlatformException(code: 'storage_full');
          await File((call.arguments as Map)['path'] as String).delete();
          return 'content://media/external/images/media/124';
        }
        return null;
      });
      await expectLater(
        editor.save(EditorOutputFormat.png),
        throwsA(isA<PlatformException>()),
      );
      expect(editor.closed, isFalse);
      expect(
        (await editor.save(EditorOutputFormat.png)).uri.pathSegments.last,
        '124',
      );
      expect(calls, [
        'saveMedia',
        'cancelMediaSave',
        'finishMediaSave',
        'saveMedia',
        'finishMediaSave',
      ]);
      expect(await f.platform.file.readAsBytes(), original);
    },
  );

  test(
    'native grant revoked while save is pending rolls back the returned URI',
    () async {
      final (f, editor, _) = await prepared();
      final entered = Completer<void>(), release = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'saveMedia') {
          entered.complete();
          await release.future;
          return 'content://media/external/images/media/125';
        }
        return null;
      });
      final save = editor.save(EditorOutputFormat.png);
      final rejected = expectLater(
        save,
        throwsA(isA<PluginExecutionException>()),
      );
      await entered.future;
      f.platform.allowed = false;
      release.complete();
      await rejected;
      expect(calls, ['saveMedia', 'cancelMediaSave', 'finishMediaSave']);
    },
  );

  test(
    'account change rejects a new export before any native submission',
    () async {
      final (f, editor, _) = await prepared();
      var called = false;
      messenger.setMockMethodCallHandler(channel, (_) async {
        called = true;
        return null;
      });
      await f.registry.invalidateAccount('one');
      await expectLater(
        editor.save(EditorOutputFormat.jpeg),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(called, isFalse);
    },
  );

  test(
    'close and duplicate export cannot release a pending share input early',
    () async {
      final entered = Completer<void>(), release = Completer<ShareResult>();
      late File shared;
      final (_, editor, _) = await prepared(
        share: (params) async {
          shared = File(params.files!.single.path);
          expect(await shared.exists(), isTrue);
          entered.complete();
          return release.future;
        },
      );
      final pending = editor.share(EditorOutputFormat.png);
      final rejected = expectLater(
        pending,
        throwsA(isA<PluginExecutionException>()),
      );
      await entered.future;
      await expectLater(editor.share(EditorOutputFormat.png), throwsStateError);
      var closed = false;
      final close = editor.close().then((_) {
        closed = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(closed, isFalse);
      expect(await shared.exists(), isTrue);
      release.complete(
        const ShareResult('synthetic', ShareResultStatus.dismissed),
      );
      await rejected;
      await close;
      expect(await shared.exists(), isFalse);
    },
  );

  test(
    'close cancels native save but waits for its late result and rollback',
    () async {
      final (_, editor, _) = await prepared();
      final entered = Completer<void>(), release = Completer<void>();
      var cancelled = false, finished = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'saveMedia') {
          entered.complete();
          await release.future;
          return 'content://media/external/images/media/126';
        }
        if (call.method == 'cancelMediaSave') cancelled = true;
        if (call.method == 'finishMediaSave') finished = true;
        return null;
      });
      final rejected = expectLater(
        editor.save(EditorOutputFormat.png),
        throwsA(isA<PluginExecutionException>()),
      );
      await entered.future;
      var closed = false;
      final close = editor.close().then((_) {
        closed = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, isTrue);
      expect(closed, isFalse);
      release.complete();
      await rejected;
      await close;
      expect(finished, isTrue);
    },
  );
}
