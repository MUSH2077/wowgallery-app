import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:wowgallery/features/media_editor/editor_icc_profile.dart';
import 'package:wowgallery/features/media_editor/editor_image_codec.dart';
import 'package:wowgallery/features/media_editor/editor_image_policy.dart';

Uint8List profile(String name) =>
    File('test/fixtures/icc/$name.icc').readAsBytesSync();
Uint8List png(Uint8List profile, {int width = 4, int height = 2}) {
  final pixels = image.Image(width: width, height: height, numChannels: 4);
  image.fill(pixels, color: image.ColorRgba8(128, 128, 128, 128));
  pixels.iccProfile = image.IccProfile(
    'fixture',
    image.IccProfileCompression.none,
    profile,
  );
  return Uint8List.fromList(image.encodePng(pixels));
}

int tag(Uint8List bytes, String name) {
  final data = ByteData.sublistView(bytes);
  for (var i = 0; i < data.getUint32(128); i++) {
    final at = 132 + 12 * i;
    if (ascii.decode(bytes.sublist(at, at + 4)) == name) {
      return data.getUint32(at + 4);
    }
  }
  throw StateError('Missing fixture tag $name');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'JPEG keeps JFIF APP0 first and writes standard ICC APP2 after it',
    () async {
      final result = EditorImagePolicy.encodeRgba(
        Uint8List.fromList([128, 128, 128, 255]),
        1,
        1,
        format: EditorOutputFormat.jpeg,
      );
      expect(result.bytes.sublist(0, 4), [0xff, 0xd8, 0xff, 0xe0]);
      final app2 = 4 + ByteData.sublistView(result.bytes).getUint16(4);
      expect(result.bytes.sublist(app2, app2 + 2), [0xff, 0xe2]);
      expect(result.bytes.sublist(app2 + 4, app2 + 18), [
        ...ascii.encode('ICC_PROFILE\x00'),
        1,
        1,
      ]);
    },
  );
  for (final mutation in <String, void Function(Uint8List, int)>{
    'negative a': (b, at) => ByteData.sublistView(b).setInt32(at + 16, -65536),
    'negative c': (b, at) => ByteData.sublistView(b).setInt32(at + 24, -65536),
    'negative d': (b, at) => ByteData.sublistView(b).setInt32(at + 28, -65536),
    'negative power base': (b, at) =>
        ByteData.sublistView(b).setInt32(at + 20, -65536),
    'negative derived breakpoint': (b, at) =>
        ByteData.sublistView(b).setUint16(at + 8, 1),
  }.entries) {
    test('reject curve ${mutation.key} before native profile fallback', () {
      final bytes = profile('DisplayP3-v4');
      mutation.value(bytes, tag(bytes, 'rTRC'));
      expect(
        () => EditorIccProfile.validate(bytes, {'RGB '}),
        throwsFormatException,
      );
    });
  }
  test('reject Gray B2A output unsupported by bundled CMM', () {
    final base = profile('sGrey-v4');
    final count = ByteData.sublistView(base).getUint32(128),
        end = 132 + count * 12;
    final lut = Uint8List(48 + 3 * 256 + 8 + 256);
    lut.setRange(0, 4, ascii.encode('mft1'));
    lut[8] = 3;
    lut[9] = 1;
    lut[10] = 2;
    final bytes = Uint8List.fromList([
      ...base.sublist(0, end),
      ...Uint8List(12),
      ...base.sublist(end),
      ...lut,
    ]);
    final data = ByteData.sublistView(bytes);
    data.setUint32(0, bytes.length);
    data.setUint32(128, count + 1);
    for (var i = 0; i < count; i++) {
      final at = 136 + i * 12;
      data.setUint32(at, data.getUint32(at) + 12);
    }
    bytes.setRange(end, end + 4, ascii.encode('B2A0'));
    data.setUint32(end + 4, base.length + 12);
    data.setUint32(end + 8, lut.length);
    expect(
      () => EditorIccProfile.validate(bytes, {'GRAY'}),
      throwsFormatException,
    );
  });
  test(
    'ICC conversion clips out of sRGB gamut on the normalized surface',
    () async {
      final pixels = image.Image(width: 3, height: 1);
      pixels.setPixelRgb(0, 0, 255, 0, 0);
      pixels.setPixelRgb(1, 0, 0, 255, 0);
      pixels.setPixelRgb(2, 0, 0, 0, 255);
      pixels.iccProfile = image.IccProfile(
        'P3',
        image.IccProfileCompression.none,
        profile('DisplayP3-v4'),
      );
      final output = await EditorImageCodec.prepare(
        Uint8List.fromList(image.encodePng(pixels)),
      );
      final decoded = image.decodePng(output.bytes)!;
      for (var i = 0; i < 3; i++) {
        final p = decoded.getPixel(i, 0);
        for (final c in [p.r, p.g, p.b].indexed) {
          expect(c.$2, closeTo(c.$1 == i ? 255 : 0, 1));
        }
      }
    },
  );
  test(
    'ICC and EXIF rotate once while source description is stripped',
    () async {
      final original = File(
        'test/fixtures/icc/oriented-p3.jpg',
      ).readAsBytesSync();
      final result = await EditorImageCodec.prepare(original);
      expect((result.width, result.height), (32, 192));
      final pixels = image.decodePng(result.bytes)!;
      final converted = pixels.getPixel(16, 48);
      expect(converted.r, closeTo(170, 3));
      expect(converted.g, closeTo(96, 3));
      expect(converted.b, closeTo(75, 3));
      expect(pixels.exif.isEmpty, isTrue);
      expect(
        ascii.decode(result.bytes, allowInvalid: true),
        isNot(contains('synthetic-private-description')),
      );
    },
  );
  final rejected = throwsA(
    isA<EditorImageException>().having(
      (error) => error.problem,
      'problem',
      EditorImageProblem.colorProfile,
    ),
  );
  for (final mutation in <String, void Function(Uint8List)>{
    'wrong signature': (b) => b[36] = 0,
    'non-D50 illuminant': (b) => ByteData.sublistView(b).setUint32(68, 0),
    'tag outside profile': (b) =>
        ByteData.sublistView(b).setUint32(136, b.length + 8),
    'invalid curve function': (b) =>
        ByteData.sublistView(b).setUint16(tag(b, 'rTRC') + 8, 5),
    'zero parametric divisor': (b) {
      final data = ByteData.sublistView(b), at = tag(b, 'rTRC');
      data.setUint16(at + 8, 1);
      data.setInt32(at + 16, 0);
    },
  }.entries) {
    test('reject ${mutation.key} without dropping ICC', () {
      final bytes = profile('DisplayP3-v4');
      mutation.value(bytes);
      expect(() => EditorImagePolicy.inspect(png(bytes)), rejected);
    });
  }
  for (final mutation in <String, void Function(Uint8List)>{
    'LUT direction': (b) =>
        b.setRange(tag(b, 'B2A0'), tag(b, 'B2A0') + 4, ascii.encode('mAB ')),
    'unpaired matrix': (b) =>
        ByteData.sublistView(b).setUint32(tag(b, 'A2B0') + 20, 0),
    'unpaired CLUT': (b) =>
        ByteData.sublistView(b).setUint32(tag(b, 'A2B0') + 28, 0),
    'CLUT outside tag': (b) =>
        ByteData.sublistView(b).setUint32(tag(b, 'A2B0') + 24, b.length - 4),
  }.entries) {
    test('reject malformed ${mutation.key}', () {
      final bytes = profile('test4');
      mutation.value(bytes);
      expect(() => EditorImagePolicy.inspect(png(bytes)), rejected);
    });
  }
  test('reject oversized mft2 tables even with enough containing bytes', () {
    final bytes = profile('test1');
    ByteData.sublistView(bytes).setUint16(tag(bytes, 'A2B0') + 48, 4097);
    expect(
      () => EditorIccProfile.validate(bytes, {'CMYK'}),
      throwsFormatException,
    );
  });
  test('bound compressed profile inflation before raster allocation', () {
    final bomb = Uint8List(EditorIccProfile.maxBytes + 1);
    expect(() => EditorImagePolicy.inspect(png(bomb)), rejected);
    expect(
      () => EditorIccProfile.inflate(Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
  });
  test(
    'reject PNG profile CRC, color-model mismatch and duplicate profile',
    () {
      final bytes = png(profile('DisplayP3-v4'));
      final type = ascii.decode(bytes, allowInvalid: true).indexOf('iCCP');
      final length = ByteData.sublistView(bytes).getUint32(type - 4) + 12;
      final corrupt = Uint8List.fromList(bytes)..[type + length - 8] ^= 1;
      expect(() => EditorImagePolicy.inspect(corrupt), rejected);
      final duplicate = Uint8List.fromList([
        ...bytes.sublist(0, type - 4),
        ...bytes.sublist(type - 4, type - 4 + length),
        ...bytes.sublist(type - 4),
      ]);
      expect(() => EditorImagePolicy.inspect(duplicate), rejected);
      expect(
        () => EditorImagePolicy.inspect(png(profile('sGrey-v4'))),
        rejected,
      );
    },
  );
  test(
    'ICC resize retains alpha and performs linear to sRGB conversion',
    () async {
      final prepared = await EditorImageCodec.prepare(
        png(profile('scRGB-v2'), width: 8, height: 4),
        longestEdge: 4,
      );
      final pixel = image.decodePng(prepared.bytes)!.getPixel(1, 1);
      expect((prepared.width, prepared.height), (4, 2));
      expect(pixel.a, 128);
      expect(pixel.r, closeTo(188, 2));
    },
  );
  test('fragmented CMYK JPEG requires all unique consistent APP2 parts', () {
    final bytes = File('test/fixtures/icc/test1.jpg').readAsBytesSync();
    final start =
        ascii.decode(bytes, allowInvalid: true).indexOf('ICC_PROFILE') - 4;
    final length = ByteData.sublistView(bytes).getUint16(start + 2) + 2;
    expect(EditorImagePolicy.inspect(bytes).width, 192);
    final missing = Uint8List.fromList([
      ...bytes.sublist(0, start),
      ...bytes.sublist(start + length),
    ]);
    expect(() => EditorImagePolicy.inspect(missing), rejected);
    final duplicate = Uint8List.fromList([
      ...bytes.sublist(0, start),
      ...bytes.sublist(start, start + length),
      ...bytes.sublist(start),
    ]);
    expect(() => EditorImagePolicy.inspect(duplicate), rejected);
    final mismatch = Uint8List.fromList(bytes)..[start + 17] = 1;
    expect(() => EditorImagePolicy.inspect(mismatch), rejected);
  });
}
