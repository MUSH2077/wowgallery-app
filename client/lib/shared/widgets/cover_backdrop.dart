import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/visual_quality_tier.dart';
import 'shaders/wow_2d_shaders.dart';

const _neutral = [Color(0xff16191e), Color(0xff0e1014), Color(0xff07090a)];

/// Three tonal clusters, weighted towards saturated pixels. A white input
/// still produces at most 30% sRGB, keeping the white controls legible.
List<Color> coverTones(Uint8List pixels) {
  final sums = List.generate(3, (_) => List.filled(4, 0));
  for (var i = 0; i + 3 < pixels.length; i += 4) {
    if (pixels[i + 3] < 128) continue;
    final r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
    final light = (r * 3 + g * 6 + b) ~/ 10;
    final weight = 32 + (r - g).abs() + (g - b).abs() + (b - r).abs();
    final group =
        sums[light < 80
            ? 2
            : light < 165
            ? 1
            : 0];
    for (var channel = 0; channel < 3; channel++) {
      group[channel] += pixels[i + channel] * weight;
    }
    group[3] += weight;
  }
  return List.generate(3, (index) {
    final group = sums[index][3] > 0
        ? sums[index]
        : sums.firstWhere((g) => g[3] > 0, orElse: () => sums[index]);
    if (group[3] == 0) return _neutral[index];
    int component(int i) =>
        (group[i] / group[3] * (.30 - index * .085)).round();
    return Color.fromARGB(255, component(0), component(1), component(2));
  });
}

/// Lives inside one authorized viewer session. No URL, global file cache or
/// extra source resolution. Only a 32px decode of the retained file is read.
class CoverBackdrop extends StatefulWidget {
  const CoverBackdrop({super.key, required this.file, required this.tier});
  final File? file;
  final VisualQualityTier tier;
  @override
  State<CoverBackdrop> createState() => _CoverBackdropState();
}

class _CoverBackdropState extends State<CoverBackdrop>
    with SingleTickerProviderStateMixin {
  final _cache = <String, List<Color>>{};
  late final _motion = AnimationController(
    vsync: this,
    value: 1,
    duration: WowDesignTokens.imageMotion,
  );
  List<Color> _start = _neutral, _end = _neutral;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    _sample();
  }

  @override
  void didUpdateWidget(CoverBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file?.path != widget.file?.path) _sample();
  }

  List<Color> _colors(double t) =>
      List.generate(3, (i) => Color.lerp(_start[i], _end[i], t)!);
  Future<void> _sample() async {
    final id = ++_generation;
    final path = widget.file?.path;
    if (path == null) return;
    // Schedule after the current frame, including local cache hits.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || id != _generation) return;
    var palette = _cache.remove(path);
    if (palette == null) {
      ui.Codec? codec;
      ui.Image? image;
      try {
        final buffer = await ui.ImmutableBuffer.fromFilePath(path);
        codec = await ui.instantiateImageCodecFromBuffer(
          buffer,
          targetWidth: 32,
          targetHeight: 32,
          allowUpscaling: false,
        );
        if (!mounted || id != _generation) return;
        image = (await codec.getNextFrame()).image;
        final data = await image.toByteData();
        if (data == null || !mounted || id != _generation) return;
        palette = coverTones(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      } on Exception {
        // Deleted or unsupported media remains on the viewer's neutral surface.
        palette = _neutral;
      } finally {
        image?.dispose();
        codec?.dispose();
      }
    }
    if (!mounted || id != _generation) return;
    if (_cache.length >= 50) _cache.remove(_cache.keys.first);
    _cache[path] = palette;
    _start = _colors(_motion.value);
    _end = palette;
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.value = 1;
    } else {
      _motion.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _motion,
    builder: (context, _) {
      final progress = MediaQuery.disableAnimationsOf(context)
          ? 1.0
          : _motion.value;
      final colors = _colors(progress);
      return WowAmbientBackdrop(
        tier: widget.tier,
        phase: progress * 6.28,
        colorA: colors[0],
        colorB: colors[1],
        colorC: colors[2],
      );
    },
  );
}
