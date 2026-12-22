import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wowgallery/shared/images/source_icon_tint.dart';

void main() {
  final pixels = [
    [255, 214, 181, 255], // skin
    [246, 248, 250, 255], // white hair
    [18, 18, 22, 255], // linework
    [240, 45, 80, 255], // non-blue detail
    [5, 8, 25, 255], // protected dark blue
    [30, 80, 230, 255], // fully masked blue
    [50, 110, 220, 95], // semi-transparent accent
    [30, 80, 230, 0], // invisible pixel
  ];
  Uint8List fixture() {
    final image = img.Image(width: pixels.length, height: 1, numChannels: 4);
    for (var x = 0; x < pixels.length; x++) {
      final c = pixels[x];
      image.setPixelRgba(x, 0, c[0], c[1], c[2], c[3]);
    }
    return img.encodePng(image);
  }

  test(
    'blue accents remap hue/saturation while non-blue pixels, lightness and alpha remain intact',
    () {
      final original = fixture();
      final result = img.decodePng(
        recolorSourceIcon((png: original, color: 0xffb45309, size: 8)),
      )!;
      for (var x = 0; x < 5; x++) {
        expect(result.getPixel(x, 0).toList(), pixels[x]);
      }
      expect(result.getPixel(7, 0).toList(), pixels[7]);
      for (final x in [5, 6]) {
        final changed = result.getPixel(x, 0);
        final hsl = img.rgbToHsl(changed.r, changed.g, changed.b);
        final source = img.rgbToHsl(pixels[x][0], pixels[x][1], pixels[x][2]);
        final target = img.rgbToHsl(180, 83, 9);
        expect(hsl[0], closeTo(target[0], .01));
        expect(hsl[1], closeTo(source[1] * target[1], .015));
        expect(hsl[2], closeTo(source[2], 1 / 255));
        expect(changed.a, pixels[x][3]);
      }
      expect(original, fixture());
    },
  );

  test(
    'neutral branding follows seed darkness while preserving unmasked artwork',
    () {
      for (final color in [0xff000000, 0xff9ca3af]) {
        final result = img.decodePng(
          recolorSourceIcon((png: fixture(), color: color, size: 8)),
        )!;
        for (final x in [5, 6]) {
          final p = result.getPixel(x, 0);
          expect(p.r, p.g);
          expect(p.g, p.b);
          final scale = color == 0xff000000 ? .18 : 1.0;
          expect(p.r, closeTo((pixels[x][0] + pixels[x][2]) / 2 * scale, 1));
          expect(p.a, pixels[x][3]);
        }
        expect(result.getPixel(0, 0).toList(), pixels[0]);
      }
    },
  );

  test(
    'mask feathers both hue edges and protects desaturated highlights/dark lines',
    () {
      double mask(double hue, {double saturation = 1, double value = 1}) {
        final rgb = <num>[0, 0, 0];
        img.hsvToRgb(hue, saturation, value, rgb);
        return sourceIconAccentMask(rgb[0] * 255, rgb[1] * 255, rgb[2] * 255);
      }

      expect(mask(170), 0);
      expect(mask(177.5), closeTo(.5, .001));
      expect(mask(185), 1);
      expect(mask(265), 1);
      expect(mask(272.5), closeTo(.5, .001));
      expect(mask(280), 0);
      expect(mask(225, saturation: .1), 0);
      expect(mask(225, value: .09), 0);
      expect(mask(225, saturation: .2), inExclusiveRange(0, 1));
    },
  );

  test(
    'real asset is resized first; every unmasked pixel of that reference is unchanged',
    () {
      final original = File('assets/icon/wowgallery.png').readAsBytesSync();
      final decoded = img.decodePng(original)!;
      final resized = img.copyResize(
        decoded,
        width: 80,
        interpolation: img.Interpolation.average,
      );
      final tinted = img.decodePng(
        recolorSourceIcon((png: original, color: 0xffb45309, size: 80)),
      )!;
      expect(tinted.width, 80);
      expect(tinted.height, 80);
      var untouched = 0, recolored = 0;
      for (final pixel in resized) {
        final changed = tinted.getPixel(pixel.x, pixel.y);
        if (sourceIconAccentMask(pixel.r, pixel.g, pixel.b) == 0) {
          expect(changed.toList(), pixel.toList());
          untouched++;
        } else if (changed.r != pixel.r ||
            changed.g != pixel.g ||
            changed.b != pixel.b) {
          recolored++;
        }
        expect(changed.a, pixel.a);
      }
      expect(untouched, greaterThan(4000));
      expect(recolored, greaterThan(300));
      expect(File('assets/icon/wowgallery.png').readAsBytesSync(), original);
    },
  );

  test(
    'cache deduplicates in-flight/results across equal colors/sizes and uses new keys for palette changes',
    () async {
      var loads = 0, computations = 0;
      final pending = Completer<Uint8List>();
      final cache = SourceIconCache(
        load: () async {
          loads++;
          return fixture();
        },
        process: (request) {
          computations++;
          return computations == 1
              ? pending.future
              : Future.value(
                  Uint8List.fromList([request.color & 255, request.size]),
                );
        },
      );
      final a = cache.image(0xff0066ff, 80);
      final b = cache.image(0x0066ff, 80);
      expect(identical(a, b), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(loads, 1);
      expect(computations, 1);
      pending.complete(Uint8List.fromList([1, 2]));
      expect(await a, await b);
      expect(identical(cache.image(0xff0066ff, 80), a), isTrue);
      await cache.image(0xffb45309, 80);
      await cache.image(0xffb45309, 120);
      expect(loads, 1);
      expect(computations, 3);
    },
  );

  test(
    'pending computations stay deduplicated even when completed-cache capacity is exceeded',
    () async {
      final pending = <int, Completer<Uint8List>>{};
      var computations = 0;
      final cache = SourceIconCache(
        capacity: 2,
        load: () async => fixture(),
        process: (request) {
          computations++;
          return (pending[request.color] = Completer<Uint8List>()).future;
        },
      );
      final a = cache.image(1, 40);
      final b = cache.image(2, 40);
      final c = cache.image(3, 40);
      await Future<void>.delayed(Duration.zero);
      expect(identical(cache.image(1, 40), a), isTrue);
      expect(computations, 3);
      for (final entry in pending.entries) {
        entry.value.complete(Uint8List.fromList([entry.key]));
      }
      await Future.wait([a, b, c]);
      expect(identical(cache.image(3, 40), c), isTrue);
      expect(computations, 3);
    },
  );

  test(
    'bad asset or processing returns original-fallback signal and is not retried on rebuild',
    () async {
      var computations = 0;
      final broken = SourceIconCache(
        load: () async => Uint8List(0),
        process: (request) async {
          computations++;
          return recolorSourceIcon(request);
        },
      );
      expect(await broken.image(0xff0066ff, 40), isNull);
      expect(await broken.image(0xff0066ff, 40), isNull);
      expect(computations, 1);
      final unavailable = SourceIconCache(
        load: () async => throw StateError('missing asset'),
      );
      expect(await unavailable.image(0xff0066ff, 40), isNull);
    },
  );
}
