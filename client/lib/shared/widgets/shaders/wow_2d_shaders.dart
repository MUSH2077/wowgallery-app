import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/design_tokens.dart';
import '../../../core/visual_quality_tier.dart';

/// Lazy cache of compiled 2D GLSL FragmentPrograms (T-12, zero 3D).
class WowShaderRegistry {
  WowShaderRegistry._();

  static const String glassSurfaceAsset = 'shaders/glass_surface.frag';
  static const String scrollEdgeT1Asset = 'shaders/scroll_edge_blur_t1.frag';
  static const String scrollEdgeT2Asset = 'shaders/scroll_edge_blur_t2.frag';
  static const String ambientGlowAsset = 'shaders/ambient_mesh_glow.frag';
  static const String revealTransitionAsset = 'shaders/reveal_transition.frag';

  static final Map<String, Future<ui.FragmentProgram?>> _cache =
      <String, Future<ui.FragmentProgram?>>{};

  static Future<ui.FragmentProgram?> load(String assetPath) {
    return _cache.putIfAbsent(assetPath, () async {
      try {
        return await ui.FragmentProgram.fromAsset(assetPath);
      } catch (_) {
        return null;
      }
    });
  }

  static Future<void> warmupAll() async {
    await Future.wait([
      load(glassSurfaceAsset),
      load(scrollEdgeT1Asset),
      load(scrollEdgeT2Asset),
      load(ambientGlowAsset),
      load(revealTransitionAsset),
    ]);
  }
}

// Keep the content at a stable element path. Swapping DecoratedBox for
// CustomPaint remounted the source picker and restarted its directory reads.
Widget _shaderBackground({
  required VisualQualityTier tier,
  required String asset,
  required BoxDecoration Function() fallback,
  required CustomPainter Function(ui.FragmentProgram) painter,
  required Widget? child,
  BorderRadius? clip,
}) {
  final lite = tier == VisualQualityTier.tier0Lite;
  return FutureBuilder<ui.FragmentProgram?>(
    future: lite ? null : WowShaderRegistry.load(asset),
    builder: (context, snapshot) {
      // FutureBuilder can retain the previous data after removing its future.
      final program = lite ? null : snapshot.data;
      return DecoratedBox(
        decoration: program == null ? fallback() : const BoxDecoration(),
        child: CustomPaint(
          painter: program == null ? null : painter(program),
          child: clip == null
              ? child
              : ClipRRect(
                  borderRadius: clip,
                  clipBehavior: program == null ? Clip.none : Clip.antiAlias,
                  child: child,
                ),
        ),
      );
    },
  );
}

/// 2D optical frosted glass surface with automatic Tier 0 fallback (T-12).
class WowGlassSurface extends StatelessWidget {
  const WowGlassSurface({
    super.key,
    required this.child,
    this.tier = VisualQualityTier.tier2High,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(WowDesignTokens.cardRadius),
    ),
    this.padding,
    this.tintColor,
    this.rimColor,
  });

  final Widget child;
  final VisualQualityTier tier;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? tintColor;
  final Color? rimColor;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final fill = tintColor ?? tokens.glassFill;
    final rim = rimColor ?? tokens.glassBorder;
    final radius = borderRadius.topLeft.x;

    return _shaderBackground(
      tier: tier,
      asset: WowShaderRegistry.glassSurfaceAsset,
      clip: borderRadius,
      fallback: () => BoxDecoration(
        color: fill,
        borderRadius: borderRadius,
        border: Border.all(color: rim, width: 0.75),
      ),
      painter: (program) => _GlassSurfacePainter(
        program: program,
        tint: fill,
        rim: rim,
        cornerRadius: radius,
        intensity: tier == VisualQualityTier.tier2High ? 1.0 : 0.6,
      ),
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
  }
}

class _GlassSurfacePainter extends CustomPainter {
  const _GlassSurfacePainter({
    required this.program,
    required this.tint,
    required this.rim,
    required this.cornerRadius,
    required this.intensity,
  });

  final ui.FragmentProgram program;
  final Color tint;
  final Color rim;
  final double cornerRadius;
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shader = program.fragmentShader();
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, tint.r)
      ..setFloat(3, tint.g)
      ..setFloat(4, tint.b)
      ..setFloat(5, tint.a)
      ..setFloat(6, rim.r)
      ..setFloat(7, rim.g)
      ..setFloat(8, rim.b)
      ..setFloat(9, rim.a)
      ..setFloat(10, cornerRadius)
      ..setFloat(11, intensity);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _GlassSurfacePainter oldDelegate) =>
      oldDelegate.tint != tint ||
      oldDelegate.rim != rim ||
      oldDelegate.cornerRadius != cornerRadius ||
      oldDelegate.intensity != intensity;
}

/// Progressive scroll-edge optical fade (Tier 2 quintic / Tier 1 smoothstep /
/// Tier 0 pure LinearGradient) without blocking touch events.
class WowScrollEdgeBlur extends StatelessWidget {
  const WowScrollEdgeBlur({
    super.key,
    required this.edge,
    this.height = 36,
    this.tier = VisualQualityTier.tier2High,
    this.color,
    this.strength = 0.92,
  });

  final VerticalDirection edge;
  final double height;
  final VisualQualityTier tier;
  final Color? color;
  final double strength;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final edgeColor = color ?? tokens.canvas;
    final isTop = edge == VerticalDirection.up;

    Widget fallback = IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: isTop ? Alignment.topCenter : Alignment.bottomCenter,
              end: isTop ? Alignment.bottomCenter : Alignment.topCenter,
              colors: [
                edgeColor.withValues(alpha: strength),
                edgeColor.withValues(alpha: 0),
              ],
            ),
          ),
        ),
      ),
    );

    if (tier == VisualQualityTier.tier0Lite) return fallback;

    final asset = tier == VisualQualityTier.tier2High
        ? WowShaderRegistry.scrollEdgeT2Asset
        : WowShaderRegistry.scrollEdgeT1Asset;

    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: FutureBuilder<ui.FragmentProgram?>(
          future: WowShaderRegistry.load(asset),
          builder: (context, snapshot) {
            final program = snapshot.data;
            if (program == null) return fallback;
            return CustomPaint(
              painter: _ScrollEdgePainter(
                program: program,
                color: edgeColor,
                direction: isTop ? 0.0 : 1.0,
                strength: strength,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ScrollEdgePainter extends CustomPainter {
  const _ScrollEdgePainter({
    required this.program,
    required this.color,
    required this.direction,
    required this.strength,
  });

  final ui.FragmentProgram program;
  final Color color;
  final double direction;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shader = program.fragmentShader();
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, color.r)
      ..setFloat(3, color.g)
      ..setFloat(4, color.b)
      ..setFloat(5, color.a)
      ..setFloat(6, direction)
      ..setFloat(7, strength);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _ScrollEdgePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.direction != direction ||
      oldDelegate.strength != strength;
}

/// Low-frequency 2D cover-color ambient mesh backdrop (T-12).
class WowAmbientBackdrop extends StatelessWidget {
  const WowAmbientBackdrop({
    super.key,
    required this.colorA,
    required this.colorB,
    required this.colorC,
    this.phase = 0.0,
    this.tier = VisualQualityTier.tier2High,
    this.child,
  });

  final Color colorA;
  final Color colorB;
  final Color colorC;
  final double phase;
  final VisualQualityTier tier;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return _shaderBackground(
      tier: tier,
      asset: WowShaderRegistry.ambientGlowAsset,
      fallback: () => BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colorA, colorB, colorC],
        ),
      ),
      painter: (program) => _AmbientMeshPainter(
        program: program,
        colorA: colorA,
        colorB: colorB,
        colorC: colorC,
        phase: tier == VisualQualityTier.tier2High ? phase : 0.0,
      ),
      child: child,
    );
  }
}

class _AmbientMeshPainter extends CustomPainter {
  const _AmbientMeshPainter({
    required this.program,
    required this.colorA,
    required this.colorB,
    required this.colorC,
    required this.phase,
  });

  final ui.FragmentProgram program;
  final Color colorA;
  final Color colorB;
  final Color colorC;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shader = program.fragmentShader();
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, colorA.r)
      ..setFloat(3, colorA.g)
      ..setFloat(4, colorA.b)
      ..setFloat(5, colorA.a)
      ..setFloat(6, colorB.r)
      ..setFloat(7, colorB.g)
      ..setFloat(8, colorB.b)
      ..setFloat(9, colorB.a)
      ..setFloat(10, colorC.r)
      ..setFloat(11, colorC.g)
      ..setFloat(12, colorC.b)
      ..setFloat(13, colorC.a)
      ..setFloat(14, phase);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _AmbientMeshPainter oldDelegate) =>
      oldDelegate.colorA != colorA ||
      oldDelegate.colorB != colorB ||
      oldDelegate.colorC != colorC ||
      oldDelegate.phase != phase;
}

/// Pure 2D 45-degree halftone reveal overlay (T-12, zero 3D, zero offscreen toImage).
class WowRevealTransition extends StatelessWidget {
  const WowRevealTransition({
    super.key,
    required this.progress,
    required this.child,
    this.tier = VisualQualityTier.tier2High,
    this.overlayColor,
    this.cellSize = 14.0,
  });

  /// `0.0` = covered, `1.0` = completely revealed.
  final double progress;
  final Widget child;
  final VisualQualityTier tier;
  final Color? overlayColor;
  final double cellSize;

  @override
  Widget build(BuildContext context) {
    final clamped = progress.clamp(0.0, 1.0);
    if (clamped >= 0.999) return child;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final maskColor = overlayColor ?? WowDesignTokens.of(context).canvas;

    if (disableAnimations || tier == VisualQualityTier.tier0Lite) return child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: FutureBuilder<ui.FragmentProgram?>(
              future: WowShaderRegistry.load(
                WowShaderRegistry.revealTransitionAsset,
              ),
              builder: (context, snapshot) {
                final program = snapshot.data;
                if (program == null) {
                  return ColoredBox(
                    color: maskColor.withValues(alpha: 1.0 - clamped),
                  );
                }
                return CustomPaint(
                  painter: _RevealPainter(
                    program: program,
                    color: maskColor,
                    progress: clamped,
                    cellSize: cellSize,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _RevealPainter extends CustomPainter {
  const _RevealPainter({
    required this.program,
    required this.color,
    required this.progress,
    required this.cellSize,
  });

  final ui.FragmentProgram program;
  final Color color;
  final double progress;
  final double cellSize;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shader = program.fragmentShader();
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, color.r)
      ..setFloat(3, color.g)
      ..setFloat(4, color.b)
      ..setFloat(5, color.a)
      ..setFloat(6, progress)
      // FlutterFragCoord() is local to this canvas, like uSize. The canvas
      // transform already accounts for device pixel ratio.
      ..setFloat(7, cellSize);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _RevealPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.cellSize != cellSize;
}

/// Only the overlay animates. The live navigator never moves or gets remounted.
class WowThemeReveal extends StatefulWidget {
  const WowThemeReveal({
    super.key,
    required this.revision,
    required this.tier,
    required this.child,
  });
  final Object revision;
  final VisualQualityTier tier;
  final Widget child;
  @override
  State<WowThemeReveal> createState() => _WowThemeRevealState();
}

class _WowThemeRevealState extends State<WowThemeReveal>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: WowDesignTokens.revealMotion,
    value: 1,
  );
  @override
  void didUpdateWidget(WowThemeReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision != oldWidget.revision &&
        widget.tier != VisualQualityTier.tier0Lite &&
        !MediaQuery.disableAnimationsOf(context)) {
      _motion.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (widget.tier != VisualQualityTier.tier0Lite &&
          !MediaQuery.disableAnimationsOf(context))
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _motion,
              builder: (context, _) => _motion.isCompleted
                  ? const SizedBox.shrink()
                  : WowRevealTransition(
                      tier: widget.tier,
                      cellSize: 32,
                      progress: WowDesignTokens.standardEasing.transform(
                        _motion.value,
                      ),
                      child: const SizedBox.expand(),
                    ),
            ),
          ),
        ),
    ],
  );
}

class WowGalleryEdges extends StatelessWidget {
  const WowGalleryEdges({super.key, required this.tier});
  final VisualQualityTier tier;
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      children: [
        for (final edge in VerticalDirection.values)
          Align(
            alignment: edge == VerticalDirection.up
                ? Alignment.topCenter
                : Alignment.bottomCenter,
            child: WowScrollEdgeBlur(
              edge: edge,
              height: edge == VerticalDirection.up ? 12 : 22,
              strength: .65,
              tier: tier,
            ),
          ),
      ],
    ),
  );
}
