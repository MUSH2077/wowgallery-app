import '../../core/haptics.dart';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'wallpaper_queue_state.dart';

/// Safe-area visual guide overlaid on top of the wallpaper preview frame.
enum WallpaperGuideMode { none, lockScreen, homeScreen }

/// Interactive phone-aspect-ratio wallpaper framing canvas.
///
/// Mirrors Android's `WallpaperFramingRenderer` transform math 1:1:
/// - Single-finger drag pans [WallpaperClip.offsetX] / [WallpaperClip.offsetY]
///   (normalized to frame width/height) with gentle magnetic snap to center.
/// - Two-finger pinch scales [WallpaperClip.scale] (`0.5..6.0`).
/// - Double-tap resets framing to fill-center (`scale: 1, offset: 0`).
class WallpaperFramingPreview extends StatefulWidget {
  const WallpaperFramingPreview({
    super.key,
    required this.clip,
    this.videoController,
    this.videoReady = false,
    this.failed = false,
    this.enabled = true,
    this.guide = WallpaperGuideMode.none,
    this.cornerRadius = 24,
    this.onFramingStart,
    this.onFramingChanged,
    this.onFramingCommit,
  });

  final WallpaperClip clip;
  final VideoPlayerController? videoController;
  final bool videoReady;
  final bool failed;
  final bool enabled;
  final WallpaperGuideMode guide;
  final double cornerRadius;
  final VoidCallback? onFramingStart;
  final ValueChanged<({double scale, double offsetX, double offsetY})>?
  onFramingChanged;
  final ValueChanged<({double scale, double offsetX, double offsetY})>?
  onFramingCommit;

  @override
  State<WallpaperFramingPreview> createState() =>
      _WallpaperFramingPreviewState();
}

class _WallpaperFramingPreviewState extends State<WallpaperFramingPreview> {
  double? _liveScale;
  double? _liveOffsetX;
  double? _liveOffsetY;
  double _startScale = 1.0;
  double _startOffsetX = 0.0;
  double _startOffsetY = 0.0;
  Offset _startFocal = Offset.zero;
  bool _snappedX = false;
  bool _snappedY = false;
  bool _interacting = false;

  double get _scale => _liveScale ?? widget.clip.scale;
  double get _offsetX => _liveOffsetX ?? widget.clip.offsetX;
  double get _offsetY => _liveOffsetY ?? widget.clip.offsetY;

  @override
  void didUpdateWidget(covariant WallpaperFramingPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clip.id != widget.clip.id) {
      _clearLive();
    } else if (!_interacting) {
      // Clear local override once parent reflects the persisted values.
      if (_liveScale != null &&
          (_liveScale! - widget.clip.scale).abs() < 0.002 &&
          (_liveOffsetX! - widget.clip.offsetX).abs() < 0.002 &&
          (_liveOffsetY! - widget.clip.offsetY).abs() < 0.002) {
        _clearLive();
      }
    }
  }

  void _clearLive() {
    _liveScale = null;
    _liveOffsetX = null;
    _liveOffsetY = null;
    _interacting = false;
    _snappedX = false;
    _snappedY = false;
  }

  void _handleScaleStart(ScaleStartDetails details) {
    if (!widget.enabled) return;
    widget.onFramingStart?.call();
    _interacting = true;
    _startScale = _scale;
    _startOffsetX = _offsetX;
    _startOffsetY = _offsetY;
    _startFocal = details.localFocalPoint;
    _snappedX = _startOffsetX.abs() < 0.015;
    _snappedY = _startOffsetY.abs() < 0.015;
    setState(() {});
  }

  void _handleScaleUpdate(ScaleUpdateDetails details, Size viewport) {
    if (!widget.enabled || !_interacting) return;
    if (viewport.width <= 0 || viewport.height <= 0) return;
    final nextScale = (_startScale * details.scale).clamp(0.5, 6.0);
    final delta = details.localFocalPoint - _startFocal;
    var nextX = (_startOffsetX + delta.dx / viewport.width).clamp(-1.5, 1.5);
    var nextY = (_startOffsetY + delta.dy / viewport.height).clamp(-1.5, 1.5);

    const snapThreshold = 0.022;
    if (nextX.abs() < snapThreshold) {
      if (!_snappedX) WowHaptics.selectionClick();
      _snappedX = true;
      nextX = 0.0;
    } else {
      _snappedX = false;
    }
    if (nextY.abs() < snapThreshold) {
      if (!_snappedY) WowHaptics.selectionClick();
      _snappedY = true;
      nextY = 0.0;
    } else {
      _snappedY = false;
    }

    setState(() {
      _liveScale = nextScale;
      _liveOffsetX = nextX;
      _liveOffsetY = nextY;
    });
    widget.onFramingChanged?.call((
      scale: nextScale,
      offsetX: nextX,
      offsetY: nextY,
    ));
  }

  void _handleScaleEnd(ScaleEndDetails _) {
    if (!_interacting) return;
    final commit = (scale: _scale, offsetX: _offsetX, offsetY: _offsetY);
    setState(() => _interacting = false);
    widget.onFramingCommit?.call(commit);
  }

  void _handleDoubleTap() {
    if (!widget.enabled) return;
    WowHaptics.lightImpact();
    const reset = (scale: 1.0, offsetX: 0.0, offsetY: 0.0);
    setState(() {
      _liveScale = 1.0;
      _liveOffsetX = 0.0;
      _liveOffsetY = 0.0;
      _interacting = false;
    });
    widget.onFramingChanged?.call(reset);
    widget.onFramingCommit?.call(reset);
  }

  @override
  Widget build(BuildContext context) {
    final clip = widget.clip;
    final tokens = WowDesignTokens.of(context);
    final radius = BorderRadius.circular(widget.cornerRadius);
    final aspect = phoneWallpaperAspectRatio(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final scale = _scale;
    final offsetX = _offsetX;
    final offsetY = _offsetY;
    final needsBackdrop =
        clip.blurBackdrop &&
        (clip.fitMode == 'contain' ||
            scale < 1.0 ||
            offsetX.abs() > 0.001 ||
            offsetY.abs() > 0.001 ||
            clip.rotationDeg % 90 != 0);

    return AspectRatio(
      aspectRatio: aspect,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.34),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: radius,
            border: Border.all(
              color: _interacting
                  ? tokens.accent.withValues(alpha: 0.85)
                  : tokens.border.withValues(alpha: 0.8),
              width: _interacting ? 1.8 : 1.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final viewport = Size(
                constraints.maxWidth,
                constraints.maxHeight,
              );
              return GestureDetector(
                key: ValueKey('wallpaper-framing-canvas-${clip.id}'),
                behavior: HitTestBehavior.opaque,
                onScaleStart: _handleScaleStart,
                onScaleUpdate: (d) => _handleScaleUpdate(d, viewport),
                onScaleEnd: _handleScaleEnd,
                onDoubleTap: _handleDoubleTap,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (needsBackdrop && !clip.video && clip.path != null)
                      _buildBlurredBackdrop(clip.path!, reduceMotion),
                    Transform.translate(
                      offset: Offset(
                        offsetX * viewport.width,
                        offsetY * viewport.height,
                      ),
                      child: Transform.scale(
                        scaleX: clip.flipHorizontal ? -scale : scale,
                        scaleY: scale,
                        child: Transform.rotate(
                          angle: clip.rotationDeg * math.pi / 180.0,
                          child: _applyVisualEffects(
                            clip,
                            _buildForeground(context, clip, viewport),
                          ),
                        ),
                      ),
                    ),
                    if (clip.vignette > 0.005)
                      IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              radius: 0.92,
                              stops: const [0.35, 1.0],
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: clip.vignette),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (clip.dim > 0.005)
                      IgnorePointer(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: clip.dim),
                        ),
                      ),
                    if (widget.guide != WallpaperGuideMode.none)
                      IgnorePointer(
                        child: _WallpaperSafeGuideOverlay(mode: widget.guide),
                      ),
                    if (_interacting)
                      IgnorePointer(
                        child: _FramingCrosshairOverlay(
                          snapX: _snappedX,
                          snapY: _snappedY,
                          scale: scale,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _applyVisualEffects(WallpaperClip clip, Widget child) {
    Widget result = child;
    if (_needsColorMatrix(clip)) {
      result = ColorFiltered(
        colorFilter: ColorFilter.matrix(_buildColorMatrix(clip)),
        child: result,
      );
    }
    if (clip.blur > 0.05) {
      result = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: clip.blur, sigmaY: clip.blur),
        child: result,
      );
    }
    return result;
  }

  bool _needsColorMatrix(WallpaperClip clip) =>
      clip.exposure.abs() > 0.005 ||
      (clip.contrast - 1.0).abs() > 0.005 ||
      (clip.saturation - 1.0).abs() > 0.005 ||
      clip.warmth.abs() > 0.005 ||
      clip.tint.abs() > 0.005 ||
      clip.hue.abs() > 0.1 ||
      clip.invertColors;

  List<double> _buildColorMatrix(WallpaperClip clip) {
    var m = <double>[
      1, 0, 0, 0, 0, //
      0, 1, 0, 0, 0, //
      0, 0, 1, 0, 0, //
      0, 0, 0, 1, 0, //
    ];

    List<double> mul(List<double> a, List<double> b) {
      final out = List<double>.filled(20, 0);
      for (var r = 0; r < 4; r++) {
        for (var c = 0; c < 4; c++) {
          out[r * 5 + c] =
              a[r * 5 + 0] * b[0 * 5 + c] +
              a[r * 5 + 1] * b[1 * 5 + c] +
              a[r * 5 + 2] * b[2 * 5 + c] +
              a[r * 5 + 3] * b[3 * 5 + c];
        }
        out[r * 5 + 4] =
            a[r * 5 + 0] * b[4] +
            a[r * 5 + 1] * b[9] +
            a[r * 5 + 2] * b[14] +
            a[r * 5 + 3] * b[19] +
            a[r * 5 + 4];
      }
      return out;
    }

    final exp = math.pow(2.0, clip.exposure.clamp(-1.0, 1.0)).toDouble();
    if ((exp - 1.0).abs() > 0.001) {
      m = mul([
        exp, 0, 0, 0, 0, //
        0, exp, 0, 0, 0, //
        0, 0, exp, 0, 0, //
        0, 0, 0, 1, 0, //
      ], m);
    }

    final con = clip.contrast.clamp(0.6, 1.8);
    if ((con - 1.0).abs() > 0.001) {
      final t = (1.0 - con) * 127.5;
      m = mul([
        con, 0, 0, 0, t, //
        0, con, 0, 0, t, //
        0, 0, con, 0, t, //
        0, 0, 0, 1, 0, //
      ], m);
    }

    final sat = clip.saturation.clamp(0.0, 2.0);
    if ((sat - 1.0).abs() > 0.001) {
      const rw = 0.2126, gw = 0.7152, bw = 0.0722;
      final sr = (1 - sat) * rw, sg = (1 - sat) * gw, sb = (1 - sat) * bw;
      m = mul([
        sr + sat, sg, sb, 0, 0, //
        sr, sg + sat, sb, 0, 0, //
        sr, sg, sb + sat, 0, 0, //
        0, 0, 0, 1, 0, //
      ], m);
    }

    final hueRad = clip.hue.clamp(-45.0, 45.0) * math.pi / 180.0;
    if (hueRad.abs() > 0.001) {
      final c = math.cos(hueRad), s = math.sin(hueRad);
      const r = 0.213, g = 0.715, b = 0.072;
      m = mul([
        r + c * (1 - r) + s * (-r),
        g + c * (-g) + s * (-g),
        b + c * (-b) + s * (1 - b),
        0,
        0, //
        r + c * (-r) + s * 0.143,
        g + c * (1 - g) + s * 0.140,
        b + c * (-b) + s * -0.283,
        0,
        0, //
        r + c * (-r) + s * -(1 - r),
        g + c * (-g) + s * g,
        b + c * (1 - b) + s * b,
        0,
        0, //
        0, 0, 0, 1, 0, //
      ], m);
    }

    final w = clip.warmth.clamp(-1.0, 1.0);
    final ti = clip.tint.clamp(-1.0, 1.0);
    final rs = (1.0 + 0.22 * w + 0.10 * ti).clamp(0.55, 1.65);
    final gs = (1.0 - 0.16 * ti).clamp(0.55, 1.65);
    final bs = (1.0 - 0.24 * w + 0.05 * ti).clamp(0.55, 1.65);
    if ((rs - 1.0).abs() > 0.001 ||
        (gs - 1.0).abs() > 0.001 ||
        (bs - 1.0).abs() > 0.001) {
      m = mul([
        rs, 0, 0, 0, 0, //
        0, gs, 0, 0, 0, //
        0, 0, bs, 0, 0, //
        0, 0, 0, 1, 0, //
      ], m);
    }

    if (clip.invertColors) {
      m = mul([
        -1, 0, 0, 0, 255, //
        0, -1, 0, 0, 255, //
        0, 0, -1, 0, 255, //
        0, 0, 0, 1, 0, //
      ], m);
    }
    return m;
  }

  Widget _buildBlurredBackdrop(String path, bool reduceMotion) {
    final image = Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: 160,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        if (reduceMotion)
          Opacity(opacity: 0.45, child: image)
        else
          ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Transform.scale(scale: 1.12, child: image),
          ),
        const ColoredBox(color: Color(0x55000000)),
      ],
    );
  }

  Widget _buildForeground(
    BuildContext context,
    WallpaperClip clip,
    Size viewport,
  ) {
    final path = clip.path;
    if (path == null || widget.failed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(WowDesignTokens.space12),
          child: Text(
            ht('hWallpaperUnavailable'),
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: Colors.white70),
          ),
        ),
      );
    }
    final fit = clip.fitMode == 'contain' ? BoxFit.contain : BoxFit.cover;
    if (clip.video) {
      final player = widget.videoController;
      if (!widget.videoReady || player == null) {
        return const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      }
      final videoSize = player.value.size;
      if (videoSize.width > 0 && videoSize.height > 0) {
        return SizedBox(
          width: viewport.width,
          height: viewport.height,
          child: FittedBox(
            fit: fit,
            clipBehavior: Clip.none,
            child: SizedBox(
              width: videoSize.width,
              height: videoSize.height,
              child: VideoPlayer(player),
            ),
          ),
        );
      }
      return Center(
        child: AspectRatio(
          aspectRatio: player.value.aspectRatio > 0
              ? player.value.aspectRatio
              : 9 / 16,
          child: VideoPlayer(player),
        ),
      );
    }
    // Use unclipped FittedBox over the full original image so panning/zooming
    // reveals the complete uncropped source pixels (matching Android's
    // WallpaperFramingRenderer.buildMatrix 1:1 instead of truncating to the box).
    return SizedBox(
      width: viewport.width,
      height: viewport.height,
      child: FittedBox(
        fit: fit,
        clipBehavior: Clip.none,
        child: Image.file(
          File(path),
          key: ValueKey('wallpaper-preview-img-${clip.asset}'),
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          semanticLabel: clip.title,
          errorBuilder: (_, _, _) => Center(
            child: Text(
              ht('hWallpaperUnavailable'),
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: Colors.white70),
            ),
          ),
        ),
      ),
    );
  }
}

class _FramingCrosshairOverlay extends StatelessWidget {
  const _FramingCrosshairOverlay({
    required this.snapX,
    required this.snapY,
    required this.scale,
  });

  final bool snapX;
  final bool snapY;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Stack(
      children: [
        // Rule-of-thirds subtle grid while dragging.
        CustomPaint(
          painter: _ThirdsGridPainter(
            lineColor: Colors.white.withValues(alpha: 0.22),
            snapX: snapX,
            snapY: snapY,
            snapColor: accent,
          ),
          size: Size.infinite,
        ),
        Positioned(
          top: 10,
          left: 0,
          right: 0,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xB3000000),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${(scale * 100).round()}%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ThirdsGridPainter extends CustomPainter {
  const _ThirdsGridPainter({
    required this.lineColor,
    required this.snapX,
    required this.snapY,
    required this.snapColor,
  });

  final Color lineColor;
  final bool snapX;
  final bool snapY;
  final Color snapColor;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = lineColor
      ..strokeWidth = 0.7;
    for (var i = 1; i <= 2; i++) {
      final dx = size.width * i / 3;
      final dy = size.height * i / 3;
      canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), grid);
      canvas.drawLine(Offset(0, dy), Offset(size.width, dy), grid);
    }
    final snap = Paint()
      ..color = snapColor.withValues(alpha: 0.9)
      ..strokeWidth = 1.4;
    if (snapX) {
      canvas.drawLine(
        Offset(size.width / 2, 0),
        Offset(size.width / 2, size.height),
        snap,
      );
    }
    if (snapY) {
      canvas.drawLine(
        Offset(0, size.height / 2),
        Offset(size.width, size.height / 2),
        snap,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ThirdsGridPainter oldDelegate) =>
      snapX != oldDelegate.snapX ||
      snapY != oldDelegate.snapY ||
      snapColor != oldDelegate.snapColor;
}

class _WallpaperSafeGuideOverlay extends StatelessWidget {
  const _WallpaperSafeGuideOverlay({required this.mode});

  final WallpaperGuideMode mode;

  @override
  Widget build(BuildContext context) {
    if (mode == WallpaperGuideMode.lockScreen) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Text(
              '12:30',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.88),
                fontSize: 38,
                fontWeight: FontWeight.w300,
                height: 1.0,
                letterSpacing: -1.0,
                shadows: const [
                  Shadow(color: Color(0x66000000), blurRadius: 8),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Container(
              width: 68,
              height: 6,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const Spacer(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [_lockBadge(), _lockBadge()],
            ),
            const SizedBox(height: 8),
            Container(
              width: 48,
              height: 3,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ],
        ),
      );
    }
    // Home screen icon grid & dock safe area preview.
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 22, 12, 12),
      child: Column(
        children: [
          for (var row = 0; row < 2; row++) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [for (var col = 0; col < 4; col++) _homeIconStub()],
            ),
            const SizedBox(height: 10),
          ],
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [for (var col = 0; col < 4; col++) _homeIconStub()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _lockBadge() => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.32),
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
    ),
  );

  Widget _homeIconStub() => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.32),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(
        color: Colors.white.withValues(alpha: 0.4),
        width: 0.6,
      ),
    ),
  );
}
