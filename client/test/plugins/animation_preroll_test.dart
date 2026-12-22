import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/plugins/animation_preroll.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/video_playback_trace.dart';

import 'media_resource_reuse_test.dart' show ImageRegistry;

Uint8List _archive({bool stored = false, int frameCount = 2}) {
  final archive = Archive();
  for (var i = 0; i < frameCount; i++) {
    final picture = img.Image(width: 8, height: 8);
    final red = (i % 2) * 255;
    img.fill(picture, color: img.ColorRgb8(red, 0, 255 - red));
    final data = img.encodePng(picture);
    final name = '$i.png';
    archive.addFile(
      stored
          ? ArchiveFile.noCompress(name, data.length, data)
          : ArchiveFile(name, data.length, data),
    );
  }
  final remainder = Uint8List(750 * 1024);
  archive.addFile(
    ArchiveFile.noCompress('remaining', remainder.length, remainder),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

class _ArchiveTransport implements HttpClientAdapter {
  _ArchiveTransport(this.bytes, {this.scenario = 'valid'});
  final Uint8List bytes;
  final String scenario;
  final remainder = Completer<void>();
  final tailRequested = Completer<void>();
  final headDelivered = Completer<void>();
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancellation,
  ) async {
    requests.add(options);
    final start = bytes.length - AnimationPreroll.tailLimit;
    final end = bytes.length - 1;
    if (options.headers['range'] != null) {
      tailRequested.complete();
      if (scenario == 'ignores-range') {
        return ResponseBody.fromBytes(bytes, 200);
      }
      return ResponseBody.fromBytes(
        Uint8List.sublistView(bytes, start),
        206,
        headers: {
          'etag': [scenario == 'changed-object' ? '"other"' : '"same"'],
          'content-range': [
            'bytes $start-$end/${bytes.length + (scenario == 'bad-size' ? 1 : 0)}',
          ],
          'content-length': ['${AnimationPreroll.tailLimit}'],
        },
      );
    }

    Stream<Uint8List> download() async* {
      final prefix = Uint8List.fromList(bytes.sublist(0, 4096));
      final header = ByteData.sublistView(prefix);
      if (scenario == 'invalid-frame' || scenario == 'local-crc') {
        final content =
            30 +
            header.getUint16(26, Endian.little) +
            header.getUint16(28, Endian.little);
        prefix[content] ^= 255;
      }
      if (scenario == 'local-descriptor' || scenario == 'local-encrypted') {
        header.setUint16(
          6,
          scenario == 'local-descriptor' ? 8 : 1,
          Endian.little,
        );
      }
      yield prefix;
      if (!headDelivered.isCompleted) headDelivered.complete();
      await remainder.future;
      yield Uint8List.sublistView(
        bytes,
        4096,
        scenario == 'truncated-body' ? bytes.length - 1 : bytes.length,
      );
    }

    return ResponseBody(
      download(),
      200,
      headers: {
        if (scenario != 'missing-tag' && !scenario.startsWith('local-'))
          'etag': [scenario == 'weak-tag' ? 'W/"same"' : '"same"'],
        if (scenario != 'unknown-length')
          'content-length': [
            '${scenario == 'oversize-playback' ? 90 * 1024 * 1024 : bytes.length}',
          ],
      },
    );
  }

  @override
  void close({bool force = false}) {
    if (!remainder.isCompleted) remainder.complete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ref = AssetRef(
    WorkRef('one', 'work'),
    'animation',
    quality: 'animation',
  );

  const hint = {
    'kind': 'http',
    'locator': 'https://example.test/archive.zip',
    'mimeType': 'application/zip',
  };

  Future<ImageRegistry> registry(_ArchiveTransport adapter) async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp(
      'animation-preroll-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );
    await store.save(
      const SourceInstance(id: 'one', pluginId: 'fixture', name: 'One'),
    );
    final package = SourcePackage(
      PluginManifest.fromJson({
        'id': 'fixture',
        'name': 'Fixture',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': ['http'],
        'domains': ['example.test'],
      }),
      'Future<dynamic> sourcePlugin(Map r) async => {};',
    );
    final platform = PlatformSourceBridge(store);
    final http = Dio()..httpClientAdapter = adapter;
    final registry = ImageRegistry(
      store,
      PluginPackages(
        directory,
        store.preferences,
        validate: (_) async {},
        bundled: {'fixture': package},
      ),
      SourceHostBridge(store, http: http, platformCall: platform.call),
      platform,
      HostCacheManager(directory),
    );
    addTearDown(() async {
      http.close(force: true);
      await registry.closePlayback();
      await registry.disposeCache();
    });
    return registry;
  }

  for (final scenario in ['missing-tag', 'weak-tag', 'unknown-length']) {
    test(
      'unambiguous local frames need only the original GET ($scenario)',
      () async {
        final adapter = _ArchiveTransport(
          _archive(stored: true),
          scenario: scenario,
        );
        final source = await registry(adapter);
        final started = Completer<List<Uint8List>>();
        final preroll = AnimationPreroll(
          ['0.png', '1.png'],
          onFrames: started.complete,
          trace: VideoPlaybackTrace('test_animation'),
        );
        addTearDown(preroll.close);
        var complete = false;
        final download = source
            .readAnimationArchive(
              ref,
              hint: hint,
              cancellation: CancelToken(),
              preroll: preroll,
            )
            .whenComplete(() => complete = true);
        try {
          final frames = await started.future.timeout(
            const Duration(seconds: 4),
          );
          expect(complete, isFalse);
          expect(frames, hasLength(2));
          expect(img.decodePng(frames[0])!.getPixel(0, 0).b, greaterThan(200));
          expect(img.decodePng(frames[1])!.getPixel(0, 0).r, greaterThan(200));
          expect(adapter.requests, hasLength(1));
          expect(adapter.requests.single.headers['range'], isNull);
        } finally {
          adapter.close();
          final cached = await download;
          expect(await cached.readAsBytes(), adapter.bytes);
        }
      },
    );
  }

  test(
    'verified startup frames arrive before the single full transfer ends',
    () async {
      final adapter = _ArchiveTransport(_archive());
      final source = await registry(adapter);
      final started = Completer<List<Uint8List>>();
      final preroll = AnimationPreroll(
        ['1.png', '0.png'],
        onFrames: started.complete,
        trace: VideoPlaybackTrace('test_animation'),
      );
      addTearDown(preroll.close);
      var complete = false;
      final download = source
          .readAnimationArchive(
            ref,
            hint: hint,
            cancellation: CancelToken(),
            preroll: preroll,
          )
          .whenComplete(() => complete = true);
      try {
        final frames = await started.future.timeout(const Duration(seconds: 4));
        expect(complete, isFalse);
        expect(frames, hasLength(2));
        expect(img.decodePng(frames[0])!.getPixel(0, 0).r, greaterThan(200));
        expect(img.decodePng(frames[1])!.getPixel(0, 0).b, greaterThan(200));
        expect(adapter.requests, hasLength(2));
        expect(adapter.requests.last.headers['if-range'], '"same"');
      } finally {
        adapter.close();
        final cached = await download;
        expect(await cached.readAsBytes(), adapter.bytes);
        expect((await source.media(ref, hint: hint)).path, cached.path);
        expect(adapter.requests, hasLength(2));
      }
    },
  );

  for (final scenario in [
    'changed-object',
    'bad-size',
    'ignores-range',
    'invalid-frame',
    'local-crc',
    'local-descriptor',
    'local-encrypted',
    'local-order',
  ]) {
    test(
      'an ambiguous ZIP prefix never publishes startup frames ($scenario)',
      () async {
        final local = scenario.startsWith('local-');
        final adapter = _ArchiveTransport(_archive(), scenario: scenario);
        final source = await registry(adapter);
        final preroll = AnimationPreroll(
          local && scenario != 'local-order'
              ? ['0.png', '1.png']
              : ['1.png', '0.png'],
          onFrames: (_) => fail('Unverified startup frames were published'),
          trace: VideoPlaybackTrace('test_animation'),
        );
        addTearDown(preroll.close);
        final result = source.readAnimationArchive(
          ref,
          hint: hint,
          cancellation: CancelToken(),
          preroll: preroll,
        );
        try {
          if (local) {
            await adapter.headDelivered.future.timeout(
              const Duration(seconds: 4),
            );
            await Future<void>.delayed(const Duration(milliseconds: 100));
          } else {
            await adapter.tailRequested.future.timeout(
              const Duration(seconds: 4),
            );
            if (scenario == 'invalid-frame') {
              // Leave the full read blocked while the worker sees the bad CRC.
              await Future<void>.delayed(const Duration(milliseconds: 100));
            }
          }
        } finally {
          adapter.close();
          expect(await (await result).length(), adapter.bytes.length);
        }
        expect(adapter.requests, hasLength(local ? 1 : 2));
      },
    );
  }

  test(
    'a short full transfer is rejected even after its startup frames',
    () async {
      final adapter = _ArchiveTransport(_archive(), scenario: 'truncated-body');
      final source = await registry(adapter);
      final started = Completer<void>();
      final preroll = AnimationPreroll(
        ['1.png', '0.png'],
        onFrames: (_) => started.complete(),
        trace: VideoPlaybackTrace('test_animation'),
      );
      addTearDown(preroll.close);
      final download = source.readAnimationArchive(
        ref,
        hint: hint,
        cancellation: CancelToken(),
        preroll: preroll,
      );
      final failed = expectLater(
        download,
        throwsA(isA<PluginExecutionException>()),
      );
      try {
        await started.future.timeout(const Duration(seconds: 4));
      } finally {
        adapter.close();
        await failed;
      }
    },
  );

  test(
    'animation playback enforces its smaller cap without changing raw ZIP reads',
    () async {
      final adapter = _ArchiveTransport(
        _archive(),
        scenario: 'oversize-playback',
      );
      final source = await registry(adapter);
      final preroll = AnimationPreroll(
        ['0.png', '1.png'],
        onFrames: (_) => fail('The playback transfer exceeds its limit'),
        trace: VideoPlaybackTrace('test_animation'),
      );
      addTearDown(preroll.close);
      await expectLater(
        source.readAnimationArchive(
          ref,
          hint: hint,
          cancellation: CancelToken(),
          preroll: preroll,
        ),
        throwsA(isA<PluginExecutionException>()),
      );
      adapter.close();
      expect(
        await (await source.media(ref, hint: hint)).readAsBytes(),
        adapter.bytes,
      );
      expect(adapter.requests, hasLength(2));
    },
  );

  test(
    'cancel after the first pair prevents the queued frames from publishing',
    () async {
      final adapter = _ArchiveTransport(
        _archive(stored: true, frameCount: 4),
        scenario: 'missing-tag',
      );
      final source = await registry(adapter);
      final started = Completer<void>();
      final cancellation = CancelToken();
      var delivered = 0;
      final preroll = AnimationPreroll(
        ['0.png', '1.png', '2.png', '3.png'],
        onFrames: (frames) {
          delivered += frames.length;
          if (!started.isCompleted) {
            cancellation.cancel();
            started.complete();
          }
        },
        trace: VideoPlaybackTrace('test_animation'),
      );
      addTearDown(preroll.close);
      final download = source.readAnimationArchive(
        ref,
        hint: hint,
        cancellation: cancellation,
        preroll: preroll,
      );
      final failed = expectLater(
        download,
        throwsA(
          anyOf(
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'cancelled',
            ),
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.cancel,
            ),
          ),
        ),
      );
      try {
        await started.future.timeout(const Duration(seconds: 4));
      } finally {
        adapter.close();
        await failed;
      }
      expect(delivered, 2);
    },
  );
}
