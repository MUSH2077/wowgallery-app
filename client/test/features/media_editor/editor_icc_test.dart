import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:wowgallery/features/media_editor/editor_image_codec.dart';
import 'package:wowgallery/features/media_editor/editor_image_policy.dart';
import 'package:wowgallery/features/media_editor/editor_srgb_profile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final root = Directory('test/fixtures/icc');
  final reference =
      jsonDecode(File('${root.path}/reference.json').readAsStringSync())
          as Map<String, dynamic>;
  for (final entry in reference['cases'] as List) {
    final name = entry['file'] as String;
    test('$name converts ICC samples to independent sRGB reference', () async {
      final input = File('${root.path}/$name').readAsBytesSync();
      final before = Uint8List.fromList(input);
      final prepared = await EditorImageCodec.prepare(input);
      final png = image.decodePng(prepared.bytes)!;
      expect((prepared.width, prepared.height), (192, 32));
      expect(png.iccProfile?.decompressed(), EditorSrgbProfile.bytes);
      for (var i = 0; i < 6; i++) {
        final pixel = png.getPixel(i * 32 + 16, 16);
        final expected = entry['rgb'][i] as List;
        expectReference(
          [pixel.r, pixel.g, pixel.b],
          expected,
          lut: name.startsWith('test'),
          reason: '$name patch $i',
        );
      }
      expect(input, before);
      // Perform a real pixel edit, then run both export codecs. Converted
      // samples survive; the new pixel proves this is an editable working image.
      image.fillRect(
        png,
        x1: 0,
        y1: 0,
        x2: 7,
        y2: 7,
        color: image.ColorRgb8(240, 20, 10),
      );
      for (final format in EditorOutputFormat.values) {
        final output = await EditorImageCodec.finish(
          Uint8List.fromList(image.encodePng(png)),
          format,
        );
        final decoded = image.decodeImage(output.bytes)!;
        final edited = decoded.getPixel(3, 3);
        expect(
          edited.r,
          closeTo(240, format == EditorOutputFormat.png ? 0 : 8),
        );
        expect(edited.g, closeTo(20, format == EditorOutputFormat.png ? 0 : 8));
        expect(
          decoded.iccProfile?.decompressed().sublist(
            format == EditorOutputFormat.jpeg ? 2 : 0,
          ),
          EditorSrgbProfile.bytes,
        );
        for (var i = 0; i < 6; i++) {
          final untouched = decoded.getPixel(i * 32 + 16, 16);
          expectReference(
            [untouched.r, untouched.g, untouched.b],
            entry['rgb'][i] as List,
            lut: name.startsWith('test'),
            jpeg: format == EditorOutputFormat.jpeg,
            reason: '$name ${format.name} patch $i',
          );
        }
        final reopened = await EditorImageCodec.prepare(output.bytes);
        final again = image.decodePng(reopened.bytes)!;
        final pixel = again.getPixel(48, 16), prior = decoded.getPixel(48, 16);
        for (final pair in [pixel.r, pixel.g, pixel.b].indexed) {
          expect(pair.$2, closeTo([prior.r, prior.g, prior.b][pair.$1], 1));
        }
      }
    });
  }
}

void expectReference(
  List<num> actual,
  List expected, {
  required bool lut,
  bool jpeg = false,
  required String reason,
}) {
  if (lut) {
    // LCMS and skcms use different multidimensional LUT interpolation/curve
    // approximations. Compare perceptual error, not bit identity, for LUTs.
    final a = image.rgbToLab(actual[0], actual[1], actual[2]);
    final b = image.rgbToLab(
      expected[0] as num,
      expected[1] as num,
      expected[2] as num,
    );
    final delta = math.sqrt(
      List.generate(3, (i) => math.pow(a[i] - b[i], 2)).reduce((a, b) => a + b),
    );
    expect(delta, lessThanOrEqualTo(jpeg ? 3.5 : 3.0), reason: '$reason CIE76');
  } else {
    for (final channel in actual.indexed) {
      expect(
        channel.$2,
        closeTo(expected[channel.$1] as num, jpeg ? 5 : 3),
        reason: reason,
      );
    }
  }
}
