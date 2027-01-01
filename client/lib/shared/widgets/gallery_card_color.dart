import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';

/// Harmonized surface colors derived from an artwork's dominant color so card
/// text and badges always keep comfortable contrast in both light and dark mode.
typedef HarmonizedCardColors = ({
  Color surface,
  Color border,
  Color badgeAccent,
});

HarmonizedCardColors harmonizeCardSurface(
  Color seed,
  Brightness brightness,
  WowDesignTokens tokens,
) {
  final hsl = HSLColor.fromColor(seed);
  final dark = brightness == Brightness.dark;
  final surface = HSLColor.fromAHSL(
    1.0,
    hsl.hue,
    (hsl.saturation * (dark ? 0.56 : 0.52)).clamp(
      dark ? 0.18 : 0.16,
      dark ? 0.46 : 0.40,
    ),
    dark ? 0.19 : 0.90,
  ).toColor();
  final border = HSLColor.fromAHSL(
    dark ? 0.50 : 0.40,
    hsl.hue,
    (hsl.saturation * (dark ? 0.65 : 0.62)).clamp(
      dark ? 0.22 : 0.20,
      dark ? 0.56 : 0.52,
    ),
    dark ? 0.48 : 0.68,
  ).toColor();
  final badgeAccent = HSLColor.fromAHSL(
    1.0,
    hsl.hue,
    (hsl.saturation * 0.78).clamp(0.32, 0.78),
    dark ? 0.70 : 0.42,
  ).toColor();
  return (surface: surface, border: border, badgeAccent: badgeAccent);
}

/// Deterministic vibrant seed colors used for live settings previews.
Color sampleCardSeedColor(int index) {
  const palette = <Color>[
    Color(0xFF3B82F6), // sky blue
    Color(0xFFEC4899), // sakura pink
    Color(0xFF10B981), // emerald
    Color(0xFFF59E0B), // amber
    Color(0xFF8B5CF6), // violet
    Color(0xFFEF4444), // crimson
    Color(0xFF06B6D4), // cyan
    Color(0xFF6366F1), // indigo
  ];
  return palette[index.abs() % palette.length];
}

/// Pure saturation-weighted dominant color sampler over raw RGBA pixels.
/// Favors saturated mid-tones over white/black paper margins.
Color? sampleDominantColorFromRgba(Uint8List pixels) {
  if (pixels.lengthInBytes < 4) return null;
  double rSum = 0;
  double gSum = 0;
  double bSum = 0;
  double weightSum = 0;
  for (var i = 0; i + 3 < pixels.lengthInBytes; i += 4) {
    final a = pixels[i + 3];
    if (a < 128) continue;
    final r = pixels[i];
    final g = pixels[i + 1];
    final b = pixels[i + 2];
    final maxC = r > g ? (r > b ? r : b) : (g > b ? g : b);
    final minC = r < g ? (r < b ? r : b) : (g < b ? g : b);
    final sat = maxC == 0 ? 0.0 : (maxC - minC) / maxC;
    final w = 0.25 + sat * 2.2;
    rSum += r * w;
    gSum += g * w;
    bSum += b * w;
    weightSum += w;
  }
  if (weightSum <= 0) return null;
  return Color.fromARGB(
    255,
    (rSum / weightSum).round().clamp(0, 255),
    (gSum / weightSum).round().clamp(0, 255),
    (bSum / weightSum).round().clamp(0, 255),
  );
}

/// Pure-Flutter LRU dominant color cache for `dynamicColor` gallery cards.
/// Decodes only a tiny 16x16 bitmap and immediately disposes native handles.
class GalleryCardColorCache {
  GalleryCardColorCache._();
  static final GalleryCardColorCache instance = GalleryCardColorCache._();

  static const int maxEntries = 256;
  final LinkedHashMap<String, Color> _cache = LinkedHashMap<String, Color>();
  final Map<String, Future<Color?>> _inFlight = {};

  Color? peek(String key) {
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit;
    }
    return hit;
  }

  void put(String key, Color color) {
    _cache.remove(key);
    _cache[key] = color;
    while (_cache.length > maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  Future<Color?> extractFromBytes(String key, Uint8List bytes) {
    final cached = peek(key);
    if (cached != null) return Future<Color?>.value(cached);
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final future = _decodeAndSample(bytes)
        .then((color) {
          if (color != null) put(key, color);
          return color;
        })
        .whenComplete(() {
          _inFlight.remove(key);
        });
    _inFlight[key] = future;
    return future;
  }

  Future<Color?> _decodeAndSample(Uint8List bytes) async {
    ui.Codec? codec;
    ui.Image? decoded;
    ui.Picture? picture;
    ui.Image? sampled;
    try {
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 16,
        targetHeight: 16,
      );
      final frame = await codec.getNextFrame();
      decoded = frame.image;
      final ui.Image target;
      if (decoded.width > 16 || decoded.height > 16) {
        final sampleW = decoded.width > 16 ? 16 : decoded.width;
        final sampleH = decoded.height > 16 ? 16 : decoded.height;
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawImageRect(
          decoded,
          Rect.fromLTWH(
            0,
            0,
            decoded.width.toDouble(),
            decoded.height.toDouble(),
          ),
          Rect.fromLTWH(0, 0, sampleW.toDouble(), sampleH.toDouble()),
          ui.Paint()..filterQuality = ui.FilterQuality.low,
        );
        picture = recorder.endRecording();
        sampled = await picture.toImage(sampleW, sampleH);
        target = sampled;
      } else {
        target = decoded;
      }
      final data = await target.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null || data.lengthInBytes < 4) return null;
      return sampleDominantColorFromRgba(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } catch (_) {
      return null;
    } finally {
      sampled?.dispose();
      picture?.dispose();
      decoded?.dispose();
      codec?.dispose();
    }
  }
}
