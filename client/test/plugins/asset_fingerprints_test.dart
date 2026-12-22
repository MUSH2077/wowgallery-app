import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wowgallery/plugins/asset_fingerprints.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

List<int> _chunk(String kind, List<int> data) {
  final type = ascii.encode(kind);
  final size = ByteData(4)..setUint32(0, data.length);
  final crc = ByteData(4)..setUint32(0, getCrc32([...type, ...data]));
  return [
    ...size.buffer.asUint8List(),
    ...type,
    ...data,
    ...crc.buffer.asUint8List(),
  ];
}

List<int> _png(
  List<int> expanded, {
  bool animated = false,
  List<int> metadata = const [],
}) {
  final header = ByteData(13)
    ..setUint32(0, 1)
    ..setUint32(4, 1)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  final frame = ByteData(26)
    ..setUint32(4, 1)
    ..setUint32(8, 1)
    ..setUint16(20, 1)
    ..setUint16(22, 10);
  return [
    137,
    80,
    78,
    71,
    13,
    10,
    26,
    10,
    ..._chunk('IHDR', header.buffer.asUint8List()),
    ...metadata,
    if (animated) ...[
      ..._chunk('acTL', [0, 0, 0, 1, 0, 0, 0, 0]),
      ..._chunk('fcTL', frame.buffer.asUint8List()),
    ],
    ..._chunk('IDAT', ZLibEncoder().convert(expanded)),
    ..._chunk('IEND', []),
  ];
}

Uint8List _exif({bool cycle = false, bool overlap = false}) {
  final data =
      ByteData(
          cycle
              ? 20
              : overlap
              ? 50 + 32768
              : 52,
        )
        ..setUint16(0, 0x4d4d)
        ..setUint16(2, 42)
        ..setUint32(4, 8);
  if (cycle) {
    data
      ..setUint32(10, 14)
      ..setUint32(16, 8);
  } else if (overlap) {
    data.setUint16(8, 3);
    for (var index = 0; index < 3; index++) {
      final item = 10 + index * 12;
      data
        ..setUint16(item, 0x3000 + index)
        ..setUint16(item + 2, 3)
        ..setUint32(item + 4, 16384)
        ..setUint32(item + 8, 50);
    }
  } else {
    // Orientation 6 plus a normal Exif subdirectory containing a version tag.
    data
      ..setUint16(8, 2)
      ..setUint16(10, 0x0112)
      ..setUint16(12, 3)
      ..setUint32(14, 1)
      ..setUint16(18, 6)
      ..setUint16(22, 0x8769)
      ..setUint16(24, 4)
      ..setUint32(26, 1)
      ..setUint32(30, 38)
      ..setUint16(38, 1)
      ..setUint16(40, 0x9000)
      ..setUint16(42, 7)
      ..setUint32(44, 4)
      ..setUint32(48, 0x30323331);
  }
  return data.buffer.asUint8List();
}

List<int> _jpegWithExif(
  List<int> jpeg,
  Uint8List exif, {
  bool afterScan = false,
}) {
  final payload = [69, 120, 105, 102, 0, 0, ...exif];
  final length = ByteData(2)..setUint16(0, payload.length + 2);
  final offset = afterScan ? jpeg.length - 2 : 2;
  return [
    ...jpeg.take(offset),
    0xff,
    0xe1,
    ...length.buffer.asUint8List(),
    ...payload,
    ...jpeg.skip(offset),
  ];
}

List<int> _webpWithExif(Uint8List exif) {
  List<int> chunk(String name, List<int> value) {
    final length = ByteData(4)..setUint32(0, value.length, Endian.little);
    return [
      ...ascii.encode(name),
      ...length.buffer.asUint8List(),
      ...value,
      if (value.length.isOdd) 0,
    ];
  }

  final still = base64Decode(
    'UklGRiIAAABXRUJQVlA4TBYAAAAvB0ABAAdQraKUtv8BgCD8b5uI6H8I',
  );
  final payload = [
    ...ascii.encode('WEBP'),
    ...chunk('VP8X', [8, 0, 0, 0, 7, 0, 0, 5, 0, 0]),
    ...still.skip(12),
    ...chunk('EXIF', exif),
  ];
  final length = ByteData(4)..setUint32(0, payload.length, Endian.little);
  return [...ascii.encode('RIFF'), ...length.buffer.asUint8List(), ...payload];
}

void main() {
  late Directory folder;
  late AssetFingerprintWorker worker;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('asset-fingerprint-');
    worker = AssetFingerprintWorker();
  });
  tearDown(() async {
    worker.dispose();
    await folder.delete(recursive: true);
  });

  Future<File> write(String name, List<int> bytes) =>
      File('${folder.path}/$name').writeAsBytes(bytes);

  Future<FingerprintResult> compute(
    File file, {
    required PluginCancellation cancellation,
  }) => worker.compute(file, cancellation: cancellation, isCurrent: () => true);

  test(
    'a cached static input produces a bounded immutable versioned feature',
    () async {
      final picture = img.Image(width: 64, height: 48);
      for (final pixel in picture) {
        pixel.setRgb(pixel.x * 3, pixel.y * 4, (pixel.x + pixel.y) * 2);
      }
      final bytes = img.encodePng(picture);
      final file = await write('static.png', bytes);
      final result = await compute(file, cancellation: PluginCancellation());
      expect(result.status, FingerprintStatus.ready);
      final feature = result.feature!;
      expect(feature.byteDigest, sha256.convert(bytes).toString());
      expect(feature.algorithm, AssetFingerprint.algorithmVersion);
      expect((feature.width, feature.height), (64, 48));
      expect(feature.rgbGrid, hasLength(16 * 16 * 3));
      expect(() => feature.rgbGrid.clear(), throwsUnsupportedError);
      expect(
        AssetFingerprint.fromJson(feature.toJson()).toJson(),
        feature.toJson(),
      );
      expect(result.inputStamp, isNotEmpty);
      expect(result.elapsed, greaterThanOrEqualTo(Duration.zero));
      final repeated = await compute(file, cancellation: PluginCancellation());
      expect(repeated.feature!.toJson(), feature.toJson());
    },
  );

  test(
    'invalid, animated and oversized inputs do not become features',
    () async {
      final invalid = await write('invalid.png', [1, 2, 3, 4]);
      expect(
        (await compute(invalid, cancellation: PluginCancellation())).status,
        FingerprintStatus.unsupported,
      );
      final animation = img.Image(width: 8, height: 8);
      animation.addFrame(
        img.fill(
          img.Image(width: 8, height: 8),
          color: img.ColorRgb8(255, 0, 0),
        ),
      );
      final animated = await write('animated.gif', img.encodeGif(animation));
      expect(
        (await compute(animated, cancellation: PluginCancellation())).status,
        FingerprintStatus.unsupported,
      );
      final oversized = await write(
        'large.bin',
        List.filled(512 * 1024 + 1, 0),
      );
      expect(
        (await compute(oversized, cancellation: PluginCancellation())).status,
        FingerprintStatus.budgetExceeded,
      );
      final pixels = await write(
        'many-pixels.png',
        img.encodePng(img.Image(width: 2049, height: 1025)),
      );
      expect(
        (await compute(pixels, cancellation: PluginCancellation())).status,
        FingerprintStatus.budgetExceeded,
      );
    },
  );

  test(
    'active cancellation and disposal terminate work; no backlog is retained',
    () async {
      final absent = File('${folder.path}/not-a-cache-file');
      final cancellation = PluginCancellation();
      final active = compute(absent, cancellation: cancellation);
      expect(worker.isBusy, true);
      expect(
        (await compute(absent, cancellation: PluginCancellation())).status,
        FingerprintStatus.busy,
      );
      cancellation.cancel();
      expect((await active).status, FingerprintStatus.cancelled);
      expect(worker.isBusy, false);
      worker.dispose();
      expect(
        (await compute(absent, cancellation: PluginCancellation())).status,
        FingerprintStatus.cancelled,
      );
    },
  );

  test(
    'missing cache bytes report a cache miss rather than requesting content',
    () async {
      final result = await compute(
        File('${folder.path}/absent'),
        cancellation: PluginCancellation(),
      );
      expect(result.status, FingerprintStatus.cacheUnavailable);
      expect(result.feature, null);
    },
  );

  test(
    'small PNG dimensions do not permit oversized expanded image data',
    () async {
      final bytes = _png(List.filled(2 * 1024 * 1024, 0));
      expect(bytes.length, lessThan(AssetFingerprintWorker.maxBytes));
      final file = await write('expanded.png', bytes);
      final result = await compute(file, cancellation: PluginCancellation());
      expect(result.status, FingerprintStatus.budgetExceeded);
      expect(result.feature, null);
    },
  );

  test('PNG compressed metadata has an independent expansion budget', () async {
    final bytes = _png(
      [0, 40, 90, 180],
      metadata: _chunk('iCCP', [
        80,
        0,
        0,
        ...ZLibEncoder().convert(List.filled(64 * 1024 + 1, 0)),
      ]),
    );
    final result = await compute(
      await write('profile.png', bytes),
      cancellation: PluginCancellation(),
    );
    expect(result.status, FingerprintStatus.budgetExceeded);
    expect(result.feature, null);
  });

  test('malformed PNG chunk boundaries never reach eager decode', () async {
    final valid = _png([0, 40, 90, 180]);
    final oversizedChunk = Uint8List.fromList(valid);
    ByteData.sublistView(oversizedChunk).setUint32(33, 0xffffffff);
    final fixtures = <List<int>>[
      oversizedChunk,
      valid.sublist(0, valid.length - 5),
      [...valid, 0],
      _png([0, 40, 90, 180], metadata: _chunk('pHYs', [0])),
      _png([0, 40, 90, 180], metadata: _chunk('bKGD', [0])),
      _png([0, 40, 90, 180], metadata: _chunk('iCCP', [80, 0, 0])),
      _png([
        0,
        40,
        90,
        180,
      ], metadata: _chunk('acTL', [0, 0, 0, 1, 0, 0, 0, 0])),
    ];
    for (var index = 0; index < fixtures.length; index++) {
      final result = await compute(
        await write('malformed-$index.png', fixtures[index]),
        cancellation: PluginCancellation(),
      );
      expect(result.status, FingerprintStatus.unsupported, reason: '$index');
      expect(result.feature, null);
    }
  });

  test('ordinary JPEG, GIF and split-IDAT PNG inputs remain usable', () async {
    final image = img.Image(width: 8, height: 6);
    img.fill(image, color: img.ColorRgb8(40, 90, 180));
    for (final entry in {
      'jpeg': img.encodeJpg(image),
      'gif': img.encodeGif(image),
    }.entries) {
      final result = await compute(
        await write('static.${entry.key}', entry.value),
        cancellation: PluginCancellation(),
      );
      expect(result.status, FingerprintStatus.ready, reason: entry.key);
      expect((result.feature!.width, result.feature!.height), (8, 6));
    }
    final compressed = ZLibEncoder().convert([0, 40, 90, 180]);
    final split = [
      ..._png([0, 40, 90, 180]).take(33),
      ..._chunk('IDAT', compressed.sublist(0, 6)),
      ..._chunk('IDAT', compressed.sublist(6)),
      ..._chunk('IEND', []),
    ];
    final result = await compute(
      await write('split.png', split),
      cancellation: PluginCancellation(),
    );
    expect(result.status, FingerprintStatus.ready);
    expect((result.feature!.width, result.feature!.height), (1, 1));
  });

  test(
    'JPEG frame budgets are checked before codec frame preparation',
    () async {
      final encoded = img.encodeJpg(img.Image(width: 8, height: 6));
      final frame = encoded.indexOf(0xc0) - 1;
      expect(frame, greaterThan(1));
      expect(encoded.sublist(frame, frame + 5), [0xff, 0xc0, 0, 17, 8]);
      final tooTall = Uint8List.fromList(encoded);
      // A safe 5000x1 fixture: exercises the limit without risking huge memory
      // if this regression ever fails. No extreme allocation fixture is decoded.
      ByteData.sublistView(tooTall)
        ..setUint16(frame + 5, 5000)
        ..setUint16(frame + 7, 1);
      expect(
        (await compute(
          await write('tall.jpg', tooTall),
          cancellation: PluginCancellation(),
        )).status,
        FingerprintStatus.budgetExceeded,
      );
      final malformed = <Uint8List>[
        Uint8List.fromList(encoded)..[frame + 4] = 12,
        Uint8List.fromList(encoded)..[frame + 9] = 5,
        Uint8List.fromList(encoded)..[frame + 11] = 0,
        Uint8List.fromList(encoded)..[frame + 11] = 0xff,
        Uint8List.fromList(encoded)..[frame + 12] = 4,
        Uint8List.fromList(encoded)..[frame + 13] = encoded[frame + 10],
      ];
      for (var index = 0; index < malformed.length; index++) {
        expect(
          (await compute(
            await write('malformed-$index.jpg', malformed[index]),
            cancellation: PluginCancellation(),
          )).status,
          FingerprintStatus.unsupported,
          reason: '$index',
        );
      }
      final fakeFrame = tooTall.sublist(frame, frame + 19);
      final appLength = ByteData(2)..setUint16(0, fakeFrame.length + 2);
      final withApplicationMarker = [
        ...encoded.take(2),
        0xff,
        0xe3,
        ...appLength.buffer.asUint8List(),
        ...fakeFrame,
        ...encoded.skip(2),
      ];
      expect(
        (await compute(
          await write('application.jpg', withApplicationMarker),
          cancellation: PluginCancellation(),
        )).status,
        FingerprintStatus.ready,
      );
    },
  );

  test(
    'EXIF traversal and repeated value copies have bounded budgets',
    () async {
      worker.dispose();
      worker = AssetFingerprintWorker(
        timeout: const Duration(milliseconds: 500),
      );
      final jpeg = img.encodeJpg(img.Image(width: 8, height: 6));
      for (final cycle in [true, false]) {
        final exif = _exif(cycle: cycle, overlap: !cycle);
        final fixtures = [
          _jpegWithExif(jpeg, exif),
          _jpegWithExif(jpeg, exif, afterScan: true),
          _webpWithExif(exif),
        ];
        for (var index = 0; index < fixtures.length; index++) {
          final result = await compute(
            await write('exif-$cycle-$index', fixtures[index]),
            cancellation: PluginCancellation(),
          );
          expect(
            result.status,
            cycle
                ? FingerprintStatus.unsupported
                : FingerprintStatus.budgetExceeded,
            reason: '$cycle/$index',
          );
          expect(result.feature, null);
        }
      }
    },
  );

  test(
    'bounded EXIF keeps orientation and normal subdirectories usable',
    () async {
      final exif = _exif();
      final fixtures = [
        _jpegWithExif(img.encodeJpg(img.Image(width: 8, height: 6)), exif),
        _webpWithExif(exif),
      ];
      for (var index = 0; index < fixtures.length; index++) {
        final result = await compute(
          await write('oriented-$index', fixtures[index]),
          cancellation: PluginCancellation(),
        );
        expect(result.status, FingerprintStatus.ready, reason: '$index');
        expect((result.feature!.width, result.feature!.height), (6, 8));
      }
    },
  );

  test(
    'multiple JPEG Exif blocks cannot reuse old directory pointers',
    () async {
      final jpeg = img.encodeJpg(img.Image(width: 8, height: 6));
      final first = _exif(), second = _exif(overlap: true);
      ByteData.sublistView(second).setUint32(4, 0);
      final fixtures = [
        _jpegWithExif(_jpegWithExif(jpeg, second), first),
        _jpegWithExif(_jpegWithExif(jpeg, first), second, afterScan: true),
        [...jpeg.take(2), 0xff, 0xe1, 0, 6, 69, 120, 105, 102, ...jpeg.skip(2)],
      ];
      for (var index = 0; index < fixtures.length; index++) {
        expect(
          (await compute(
            await write('repeated-$index.jpg', fixtures[index]),
            cancellation: PluginCancellation(),
          )).status,
          FingerprintStatus.unsupported,
        );
      }
      final oneExif = _jpegWithExif(jpeg, first);
      final xmp = ascii.encode('http://ns.adobe.com/xap/1.0/');
      final length = ByteData(2)..setUint16(0, xmp.length + 2);
      final withXmp = [
        ...oneExif.take(2),
        0xff,
        0xe1,
        ...length.buffer.asUint8List(),
        ...xmp,
        ...oneExif.skip(2),
      ];
      expect(
        (await compute(
          await write('exif-and-xmp.jpg', withXmp),
          cancellation: PluginCancellation(),
        )).status,
        FingerprintStatus.ready,
      );
    },
  );

  test(
    'explicit single-frame APNG is not treated as a static thumbnail',
    () async {
      final bytes = _png([0, 40, 90, 180], animated: true);
      final info =
          img.PngDecoder().startDecode(Uint8List.fromList(bytes))!
              as img.PngInfo;
      expect(info.numFrames, 1);
      expect(info.isAnimated, true);
      final result = await compute(
        await write('animated.png', bytes),
        cancellation: PluginCancellation(),
      );
      expect(result.status, FingerprintStatus.unsupported);
    },
  );

  test(
    'static WebP is accepted but a single animation frame is rejected',
    () async {
      // Synthetic 8x6 RGB sample made with Pillow's lossless WebP encoder; the
      // second container wraps the same pixels in one ANMF animation frame.
      final still = base64Decode(
        'UklGRiIAAABXRUJQVlA4TBYAAAAvB0ABAAdQraKUtv8BgCD8b5uI6H8I',
      );
      final animated = base64Decode(
        'UklGRloAAABXRUJQVlA4WAoAAAACAAAABwAABQAAQU5JTQYAAAAAAAAAAABBTk1GLgAAAAAAAAAAAAcAAAUAAGQAAABWUDhMFgAAAC8HQAEAB1CtopS2/wGAIPxvm4jofwg=',
      );
      final info = img.WebPDecoder().startDecode(still)!;
      expect(info.hasAnimation, false);
      expect(info.numFrames, 0);
      final result = await compute(
        await write('static.webp', still),
        cancellation: PluginCancellation(),
      );
      expect(result.status, FingerprintStatus.ready);
      expect((result.feature!.width, result.feature!.height), (8, 6));
      expect(img.WebPDecoder().startDecode(animated)!.hasAnimation, true);
      expect(
        (await compute(
          await write('animated.webp', animated),
          cancellation: PluginCancellation(),
        )).status,
        FingerprintStatus.unsupported,
      );
    },
  );

  test('cancellation before submission never starts a worker', () async {
    final cancellation = PluginCancellation()..cancel();
    final result = await compute(
      File('${folder.path}/absent'),
      cancellation: cancellation,
    );
    expect(result.status, FingerprintStatus.cancelled);
    expect(worker.isBusy, false);
  });

  test(
    'cache features with unknown preprocessing or malformed payload are rejected',
    () {
      expect(
        () => AssetFingerprint.fromJson({'algorithm': 'future'}),
        throwsFormatException,
      );
      expect(
        () => AssetFingerprint.fromJson({
          'algorithm': AssetFingerprint.algorithmVersion,
          'digest': '0' * 64,
          'hash': '0' * 16,
          'width': 1,
          'height': 1,
          'rgb': 'invalid',
        }),
        throwsFormatException,
      );
    },
  );
}
