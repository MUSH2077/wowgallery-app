import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wowgallery/features/source_host/gallery_animation.dart';
import 'package:wowgallery/plugins/animation_export.dart';
import 'package:wowgallery/plugins/animation_frames.dart';

void main() {
  List<int> fixture() {
    final archive = Archive();
    for (var i = 0; i < 2; i++) {
      final image = img.Image(width: 8, height: 8);
      img.fill(
        image,
        color: img.ColorRgb8(i == 0 ? 255 : 0, 0, i == 0 ? 0 : 255),
      );
      final bytes = img.encodePng(image);
      archive.addFile(ArchiveFile('$i.png', bytes.length, bytes));
    }
    return ZipEncoder().encode(archive);
  }

  final frames = [
    {'file': '0.png', 'delayMs': 100},
    {'file': '1.png', 'delayMs': 130},
  ];
  test('GIF retains frame order and individual delays', () {
    final result = img.decodeGif(encodeAnimationGif(fixture(), frames))!;
    expect(result.numFrames, 2);
    expect(result.frames.map((frame) => frame.frameDuration), [100, 130]);
    expect(result.frames.first.getPixel(0, 0).r, greaterThan(200));
    expect(result.frames.last.getPixel(0, 0).b, greaterThan(200));
  });
  for (final corruptTail in [false, true]) {
    test(
      'animation worker sends the first frame from the manifest before completion (corrupt tail: $corruptTail)',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'wg-animation-',
        );
        final zip = await File(
          '${directory.path}/frames.zip',
        ).writeAsBytes(fixture());
        final port = ReceivePort();
        addTearDown(() async {
          port.close();
          await zip.delete();
          await directory.delete();
        });
        final firstFrame = port.first;
        final loading = compute(decodeSourceAnimation, (
          path: zip.path,
          names: ['1.png', corruptTail ? 'missing.png' : '0.png'],
          firstFrame: port.sendPort,
        ));
        final finished = corruptTail
            ? expectLater(loading, throwsFormatException)
            : expectLater(loading, completion(hasLength(2)));
        final first =
            (await firstFrame.timeout(const Duration(seconds: 3)))
                as TransferableTypedData;
        final image = img.decodePng(first.materialize().asUint8List())!;
        expect(image.getPixel(0, 0).b, greaterThan(200));
        await finished;
      },
    );
  }
  test('forged small ZIP size cannot bypass actual output budget', () {
    final bytes = Uint8List.fromList(fixture());
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i + 46 < bytes.length; i++) {
      final signature = data.getUint32(i, Endian.little);
      if (signature == 0x04034b50) data.setUint32(i + 22, 1, Endian.little);
      if (signature == 0x02014b50) data.setUint32(i + 24, 1, Endian.little);
    }
    expect(
      () => readAnimationFrames(bytes, ['0.png'], maxBytes: 10).toList(),
      throwsFormatException,
    );
  });
  test('ZIP comments cannot redirect parsing to a second end directory', () {
    final original = fixture();
    final bytes = Uint8List.fromList([
      ...original,
      0x50,
      0x4b,
      0x05,
      0x06,
      ...List.filled(18, 0),
    ]);
    ByteData.sublistView(
      bytes,
    ).setUint16(original.length - 2, 22, Endian.little);
    expect(
      () => readAnimationFrames(bytes, ['0.png']).toList(),
      throwsFormatException,
    );
  });
  test('invalid and oversized frame manifests fail before encoding', () {
    expect(
      () => encodeAnimationGif(fixture(), [
        {'file': 'missing', 'delayMs': 100},
      ]),
      throwsFormatException,
    );
    expect(
      () => encodeAnimationGif(fixture(), List.filled(2001, frames.first)),
      throwsFormatException,
    );
  });
  test('encoding can be cancelled after its isolate starts', () async {
    final dir = await Directory.systemTemp.createTemp('wowgallery-cancel-test');
    try {
      final image = img.Image(width: 1024, height: 1024);
      img.fill(image, color: img.ColorRgb8(255, 0, 0));
      final png = img.encodePng(image);
      final archive = Archive()
        ..addFile(ArchiveFile('frame.png', png.length, png));
      final zip = await File(
        '${dir.path}/frames.zip',
      ).writeAsBytes(ZipEncoder().encode(archive));
      final output = File('${dir.path}/result.gif');
      final token = CancelToken();
      final encoding = exportAnimationGif(
        zip,
        List.generate(100, (_) => {'file': 'frame.png', 'delayMs': 100}),
        output,
        token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      token.cancel();
      await expectLater(
        encoding.timeout(const Duration(seconds: 3)),
        throwsA(isA<DioException>()),
      );
      expect(await output.exists(), false);
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test(
    'isolated encoding writes GIF and cancellation creates no output',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'wowgallery-export-test',
      );
      try {
        final zip = await File(
          '${dir.path}/frames.zip',
        ).writeAsBytes(fixture());
        final out = File('${dir.path}/result.gif');
        await exportAnimationGif(zip, frames, out, CancelToken());
        expect(img.decodeGif(await out.readAsBytes())!.numFrames, 2);
        final cancelled = File('${dir.path}/cancelled.gif');
        final token = CancelToken()..cancel();
        await expectLater(
          exportAnimationGif(zip, frames, cancelled, token),
          throwsA(isA<DioException>()),
        );
        expect(await cancelled.exists(), isFalse);
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
}
